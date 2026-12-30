package f4_port

import "core:encoding/endian"
import "core:math"
import "core:math/linalg"
import "core:strings"

// Havok Packfile v11 (hk_2014.1.0-r1, 64-bit LE) parser for Fallout 4:
//   - hkaSkeleton
//   - hkaAnimationBinding
//   - hkaSplineCompressedAnimation (with Cox-de Boor B-Spline evaluation)

HKX_Kind :: enum u8 {
	Unknown,
	Animation,
	Skeleton,
	Behavior_Graph,
	Physics,
	Cloth,
	Generic_Packfile,
}

HKX_Behavior_Graph :: struct {
	name:           string,
	events:         []string,
	variables:      []string,
	clips:          []string,
	states:         []string,
	object_count:   int,
	bytes_parsed:   int,
}

HKX_Physics_Shape_Kind :: enum u8 {
	Unknown,
	Sphere,
	Capsule,
	Box,
	Convex_Polytope,
	Compressed_Mesh,
	Compound,
}

HKX_Physics_Body :: struct {
	name:          string,
	shape_kind:    HKX_Physics_Shape_Kind,
	position:      [3]f32,
	rotation:      quaternion128,
	mass:          f32,
	motion_key:    u32,
}

HKX_Physics_Data :: struct {
	bodies:        []HKX_Physics_Body,
	shape_count:   int,
	object_count:  int,
	bytes_parsed:  int,
}

HKX_Packfile_Summary :: struct {
	kind:          HKX_Kind,
	file_version:  i32,
	num_sections:  i32,
	class_count:   int,
	object_count:  int,
	local_fixups:  int,
	global_fixups: int,
	bytes_parsed:  int,
}

hkx_behavior_graph_destroy :: proc(bg: ^HKX_Behavior_Graph, allocator := context.allocator) {
	delete(bg.name, allocator)
	for s in bg.events {delete(s, allocator)}
	delete(bg.events, allocator)
	for s in bg.variables {delete(s, allocator)}
	delete(bg.variables, allocator)
	for s in bg.clips {delete(s, allocator)}
	delete(bg.clips, allocator)
	for s in bg.states {delete(s, allocator)}
	delete(bg.states, allocator)
	bg^ = {}
}

hkx_physics_destroy :: proc(ph: ^HKX_Physics_Data, allocator := context.allocator) {
	for &b in ph.bodies {delete(b.name, allocator)}
	delete(ph.bodies, allocator)
	ph^ = {}
}

HKX_Bone :: struct {
	name:      string,
	parent:    i16,
	ref_pos:   [3]f32,
	ref_rot:   quaternion128, // x,y,z,w
	ref_scale: [3]f32,
}

HKX_Skeleton :: struct {
	bones:   []HKX_Bone,
	by_name: map[string]i32, // lowercase bone name -> index
}

HKX_Spline_Track_Vec3 :: struct {
	has_data:     bool,
	is_spline:    [3]bool,
	static_val:   [3]f32,
	min_val:      [3]f32,
	max_val:      [3]f32,
	degree:       u8,
	knots:        []u8,
	ctrl_points:  [][3]f32, // already dequantized into [x,y,z] per control point
}

HKX_Spline_Track_Quat :: struct {
	has_data:    bool,
	is_spline:   bool,
	static_val:  quaternion128,
	degree:      u8,
	knots:       []u8,
	ctrl_points: []quaternion128,
}

HKX_Spline_Track :: struct {
	pos:   HKX_Spline_Track_Vec3,
	rot:   HKX_Spline_Track_Quat,
	scale: HKX_Spline_Track_Vec3,
}

HKX_Spline_Block :: struct {
	tracks: []HKX_Spline_Track,
}

HKX_Animation :: struct {
	duration:            f32,
	num_tracks:          i32,
	num_frames:          i32,
	num_blocks:          i32,
	max_frames_per_blk:  i32,
	block_duration:      f32,
	frame_duration:      f32,
	track_to_bone:       []i16,
	blocks:              []HKX_Spline_Block,
}

hkx_skeleton_destroy :: proc(sk: ^HKX_Skeleton, allocator := context.allocator) {
	for &b in sk.bones {delete(b.name, allocator)}
	delete(sk.bones, allocator)
	for k, _ in sk.by_name {delete(k, allocator)}
	delete(sk.by_name)
	sk^ = {}
}

hkx_animation_destroy :: proc(a: ^HKX_Animation, allocator := context.allocator) {
	delete(a.track_to_bone, allocator)
	for &blk in a.blocks {
		for &tr in blk.tracks {
			delete(tr.pos.knots, allocator)
			delete(tr.pos.ctrl_points, allocator)
			delete(tr.rot.knots, allocator)
			delete(tr.rot.ctrl_points, allocator)
			delete(tr.scale.knots, allocator)
			delete(tr.scale.ctrl_points, allocator)
		}
		delete(blk.tracks, allocator)
	}
	delete(a.blocks, allocator)
	a^ = {}
}

@(private="file")
HKX_Section :: struct {
	abs_off:  int,
	loc_off:  int,
	glob_off: int,
	virt_off: int,
	exp_off:  int,
}

@(private="file")
HKX_Virtual_Obj :: struct {
	data_off:   u32,
	class_name: string,
}

@(private="file")
HKX_Packfile :: struct {
	data:          []u8,
	file_version:  i32,
	num_sections:  i32,
	class_sec:     HKX_Section,
	data_sec:      HKX_Section,
	local_map:     map[u32]u32,
	global_fixups: int,
	class_names:   [dynamic]string,
	objs:          [dynamic]HKX_Virtual_Obj,
}

@(private="file")
hkx_get_u16 :: proc(d: []u8, off: int) -> u16 {
	if off < 0 || off + 2 > len(d) {return 0}
	v, _ := endian.get_u16(d[off:off+2], .Little)
	return v
}

@(private="file")
hkx_get_i16 :: proc(d: []u8, off: int) -> i16 {
	return transmute(i16)hkx_get_u16(d, off)
}

@(private="file")
hkx_get_u32 :: proc(d: []u8, off: int) -> u32 {
	if off < 0 || off + 4 > len(d) {return 0}
	v, _ := endian.get_u32(d[off:off+4], .Little)
	return v
}

@(private="file")
hkx_get_i32 :: proc(d: []u8, off: int) -> i32 {
	return transmute(i32)hkx_get_u32(d, off)
}

@(private="file")
hkx_get_f32 :: proc(d: []u8, off: int) -> f32 {
	return transmute(f32)hkx_get_u32(d, off)
}

@(private="file")
hkx_cstr :: proc(d: []u8, off: int) -> string {
	if off < 0 || off >= len(d) {return ""}
	end := off
	for end < len(d) && d[end] != 0 {end += 1}
	return string(d[off:end])
}

@(private="file")
hkx_parse_packfile :: proc(data: []u8, allocator := context.temp_allocator) -> (pf: HKX_Packfile, ok: bool) {
	if len(data) < 272 {return {}, false}
	if hkx_get_u32(data, 0) != 0x57e0e057 || hkx_get_u32(data, 4) != 0x10c0c010 {return {}, false}
	fver := hkx_get_i32(data, 12)
	if fver != 11 {return {}, false}
	num_secs := int(hkx_get_i32(data, 20))
	if num_secs < 3 || num_secs > 8 {return {}, false}

	// Locate __classnames__ section header (offset 80 in hk_2014.1.0-r1)
	sec_start := strings.index(string(data[:min(len(data), 256)]), "__classnames__")
	if sec_start < 0 {return {}, false}
	sec_types := strings.index(string(data[sec_start:min(len(data), sec_start + 256)]), "__types__")
	if sec_types <= 0 {return {}, false}
	sec_stride := sec_types

	pf.data = data
	pf.file_version = fver
	pf.num_sections = i32(num_secs)
	has_cls, has_dat := false, false
	for i in 0 ..< num_secs {
		o := sec_start + i * sec_stride
		if o + 48 > len(data) {return {}, false}
		sname := hkx_cstr(data, o)
		sec := HKX_Section{
			abs_off  = int(hkx_get_i32(data, o + 20)),
			loc_off  = int(hkx_get_i32(data, o + 24)),
			glob_off = int(hkx_get_i32(data, o + 28)),
			virt_off = int(hkx_get_i32(data, o + 32)),
			exp_off  = int(hkx_get_i32(data, o + 36)),
		}
		if sname == "__classnames__" {
			pf.class_sec = sec
			has_cls = true
		} else if sname == "__data__" {
			pf.data_sec = sec
			has_dat = true
		}
	}
	if !has_cls || !has_dat {return {}, false}

	da := pf.data_sec.abs_off
	ca := pf.class_sec.abs_off
	pf.local_map = make(map[u32]u32, 256, allocator)
	p := da + pf.data_sec.loc_off
	end_loc := min(da + pf.data_sec.glob_off, len(data))
	for p + 8 <= end_loc {
		src := hkx_get_u32(data, p)
		dst := hkx_get_u32(data, p + 4)
		p += 8
		if src != 0xFFFFFFFF {
			pf.local_map[src] = dst
		}
	}

	// Parse global fixups count (12 bytes per entry)
	gp := da + pf.data_sec.glob_off
	end_glob := min(da + pf.data_sec.virt_off, len(data))
	for gp + 12 <= end_glob {
		src := hkx_get_u32(data, gp)
		if src == 0xFFFFFFFF {break}
		pf.global_fixups += 1
		gp += 12
	}

	// Parse __classnames__ table
	pf.class_names = make([dynamic]string, 0, 64, allocator)
	cp := ca
	end_cls := min(ca + pf.class_sec.loc_off, len(data))
	for cp + 6 < end_cls {
		sig := hkx_get_u32(data, cp)
		if sig == 0xFFFFFFFF {break}
		cp += 5 // u32 signature + u8 0x09 separator
		cn := hkx_cstr(data, cp)
		if len(cn) > 0 {
			append(&pf.class_names, cn)
			cp += len(cn) + 1
		} else {
			break
		}
	}

	pf.objs = make([dynamic]HKX_Virtual_Obj, 0, 16, allocator)
	p = da + pf.data_sec.virt_off
	end_virt := min(da + pf.data_sec.exp_off, len(data))
	for p + 12 <= end_virt {
		doff := hkx_get_u32(data, p)
		coff := hkx_get_u32(data, p + 8)
		p += 12
		if doff == 0xFFFFFFFF {break}
		cname := hkx_cstr(data, ca + int(coff))
		append(&pf.objs, HKX_Virtual_Obj{data_off = doff, class_name = cname})
	}
	return pf, true
}

// Parses the primary hkaSkeleton (largest bone count) from a Fallout 4 skeleton.hkx.
hkx_parse_skeleton :: proc(data: []u8, allocator := context.allocator) -> (sk: HKX_Skeleton, ok: bool) {
	pf := hkx_parse_packfile(data, context.temp_allocator) or_return
	da := pf.data_sec.abs_off

	best_off: u32 = 0
	best_count: u32 = 0
	for obj in pf.objs {
		if obj.class_name != "hkaSkeleton" {continue}
		cnt := hkx_get_u32(data, da + int(obj.data_off) + 0x20)
		if cnt > best_count && cnt < 1024 {
			best_count = cnt
			best_off = obj.data_off
		}
	}
	if best_count == 0 {return {}, false}

	p_parents, ok_p := pf.local_map[best_off + 0x18]
	p_bones, ok_b := pf.local_map[best_off + 0x28]
	p_pose, ok_r := pf.local_map[best_off + 0x38]
	if !ok_p || !ok_b || !ok_r {return {}, false}

	nb := int(best_count)
	bones := make([]HKX_Bone, nb, allocator)
	by_name := make(map[string]i32, nb, allocator)

	for i in 0 ..< nb {
		par := hkx_get_i16(data, da + int(p_parents) + i * 2)
		bname := ""
		if name_off, nok := pf.local_map[p_bones + u32(i * 16)]; nok {
			bname = hkx_cstr(data, da + int(name_off))
		}
		po := da + int(p_pose) + i * 48
		px := hkx_get_f32(data, po + 0)
		py := hkx_get_f32(data, po + 4)
		pz := hkx_get_f32(data, po + 8)
		qx := hkx_get_f32(data, po + 16)
		qy := hkx_get_f32(data, po + 20)
		qz := hkx_get_f32(data, po + 24)
		qw := hkx_get_f32(data, po + 28)
		sx := hkx_get_f32(data, po + 32)
		sy := hkx_get_f32(data, po + 36)
		sz := hkx_get_f32(data, po + 40)
		if sx == 0 {sx = 1}
		if sy == 0 {sy = 1}
		if sz == 0 {sz = 1}
		q := quaternion(x = qx, y = qy, z = qz, w = qw)
		if l := abs(q); l > 1e-6 {q = linalg.normalize(q)} else {q = 1}

		bones[i] = HKX_Bone{
			name      = strings.clone(bname, allocator),
			parent    = par,
			ref_pos   = {px, py, pz},
			ref_rot   = q,
			ref_scale = {sx, sy, sz},
		}
		if bname != "" {
			low := strings.to_lower(bname, allocator)
			if !(low in by_name) {
				by_name[low] = i32(i)
			} else {
				delete(low, allocator)
			}
		}
	}
	return HKX_Skeleton{bones = bones, by_name = by_name}, true
}

@(private="file")
hkx_align4 :: proc(pos: int) -> int {
	return (pos + 3) & ~int(3)
}

@(private="file")
hkx_read_quat :: proc(d: []u8, p: ^int, rot_quant: u8) -> quaternion128 {
	o := p^
	switch rot_quant {
	case 0: // THREECOMP32 (4 bytes)
		if o + 4 > len(d) {return 1}
		val := hkx_get_u32(d, o)
		p^ = o + 4
		R_MASK :: u32((1 << 10) - 1)
		R_FRAC :: f32(0.7071067811865475 / 511.0)
		x := (f32(val & R_MASK) - 511.0) * R_FRAC
		y := (f32((val >> 10) & R_MASK) - 511.0) * R_FRAC
		z := (f32((val >> 20) & R_MASK) - 511.0) * R_FRAC
		shift := (val >> 30) & 3
		w := math.sqrt(max(1.0 - x*x - y*y - z*z, 0.0))
		return hkx_reassemble_quat(x, y, z, w, shift)
	case 1: // THREECOMP40 (5 bytes) — primary Fallout 4 format
		if o + 5 > len(d) {return 1}
		c := u64(d[o]) | (u64(d[o+1]) << 8) | (u64(d[o+2]) << 16) | (u64(d[o+3]) << 24) | (u64(d[o+4]) << 32)
		p^ = o + 5
		R_MASK :: u64((1 << 12) - 1)
		R_FRAC :: f32(0.7071067811865475 / 2047.0)
		x := (f32(c & R_MASK) - 2047.0) * R_FRAC
		y := (f32((c >> 12) & R_MASK) - 2047.0) * R_FRAC
		z := (f32((c >> 24) & R_MASK) - 2047.0) * R_FRAC
		shift := u32((c >> 36) & 3)
		sign := (c >> 38) & 1
		w := math.sqrt(max(1.0 - x*x - y*y - z*z, 0.0))
		if sign != 0 {w = -w}
		return hkx_reassemble_quat(x, y, z, w, shift)
	case 2: // THREECOMP48 (6 bytes)
		if o + 6 > len(d) {return 1}
		v0 := hkx_get_u16(d, o)
		v1 := hkx_get_u16(d, o + 2)
		v2 := hkx_get_u16(d, o + 4)
		p^ = o + 6
		shift := u32(((v1 >> 14) & 2) | ((v0 >> 15) & 1))
		sign := (v2 >> 15) & 1
		R_MASK :: u16((1 << 15) - 1)
		R_FRAC :: f32(0.7071067811865475 / 16383.0)
		x := (f32(v0 & R_MASK) - 16383.0) * R_FRAC
		y := (f32(v1 & R_MASK) - 16383.0) * R_FRAC
		z := (f32(v2 & R_MASK) - 16383.0) * R_FRAC
		w := math.sqrt(max(1.0 - x*x - y*y - z*z, 0.0))
		if sign != 0 {w = -w}
		return hkx_reassemble_quat(x, y, z, w, shift)
	case 3: // THREECOMP24 (3 bytes)
		if o + 3 > len(d) {return 1}
		c := u32(d[o]) | (u32(d[o+1]) << 8) | (u32(d[o+2]) << 16)
		p^ = o + 3
		R_MASK :: u32((1 << 7) - 1)
		R_FRAC :: f32(0.7071067811865475 / 63.0)
		x := (f32(c & R_MASK) - 63.0) * R_FRAC
		y := (f32((c >> 7) & R_MASK) - 63.0) * R_FRAC
		z := (f32((c >> 14) & R_MASK) - 63.0) * R_FRAC
		shift := (c >> 21) & 3
		sign := (c >> 23) & 1
		w := math.sqrt(max(1.0 - x*x - y*y - z*z, 0.0))
		if sign != 0 {w = -w}
		return hkx_reassemble_quat(x, y, z, w, shift)
	case 4: // THREECOMP16 (2 bytes)
		if o + 2 > len(d) {return 1}
		c := u32(hkx_get_u16(d, o))
		p^ = o + 2
		R_MASK :: u32((1 << 5) - 1)
		R_FRAC :: f32(0.7071067811865475 / 15.0)
		x := (f32(c & R_MASK) - 15.0) * R_FRAC
		y := (f32((c >> 5) & R_MASK) - 15.0) * R_FRAC
		z := (f32((c >> 10) & R_MASK) - 15.0) * R_FRAC
		shift := (c >> 15) & 1
		w := math.sqrt(max(1.0 - x*x - y*y - z*z, 0.0))
		return hkx_reassemble_quat(x, y, z, w, shift)
	case 5: // UNCOMPRESSED (16 bytes)
		if o + 16 > len(d) {return 1}
		x := hkx_get_f32(d, o)
		y := hkx_get_f32(d, o + 4)
		z := hkx_get_f32(d, o + 8)
		w := hkx_get_f32(d, o + 12)
		p^ = o + 16
		return quaternion(x = x, y = y, z = z, w = w)
	}
	return 1
}

@(private="file")
hkx_reassemble_quat :: proc(x, y, z, w: f32, shift: u32) -> quaternion128 {
	q: quaternion128
	switch shift {
	case 0: q = quaternion(x = w, y = x, z = y, w = z)
	case 1: q = quaternion(x = x, y = w, z = y, w = z)
	case 2: q = quaternion(x = x, y = y, z = w, w = z)
	case:   q = quaternion(x = x, y = y, z = z, w = w)
	}
	if l := abs(q); l > 1e-6 {q = linalg.normalize(q)} else {q = 1}
	return q
}

@(private="file")
hkx_parse_vec3_track :: proc(
	d: []u8,
	p: ^int,
	mask: u8,
	quant: u8,
	default_val: f32,
	allocator := context.allocator,
) -> HKX_Spline_Track_Vec3 {
	tr := HKX_Spline_Track_Vec3{
		static_val = {default_val, default_val, default_val},
	}
	if mask == 0 {return tr}
	tr.has_data = true

	has_spline := (mask & 0xF0) != 0
	num_items := 0
	if has_spline {
		if p^ + 3 > len(d) {return tr}
		num_items = int(hkx_get_u16(d, p^)) + 1
		tr.degree = d[p^ + 2]
		p^ += 3
		n_knots := num_items + int(tr.degree) + 1
		if p^ + n_knots > len(d) {return tr}
		tr.knots = make([]u8, n_knots, allocator)
		copy(tr.knots, d[p^ : p^ + n_knots])
		p^ += n_knots
		p^ = hkx_align4(p^)
	}

	// Read static values or min/max bounds per axis
	for ax in 0 ..< 3 {
		is_stat := (mask & (1 << u8(ax))) != 0
		is_spl := (mask & (1 << u8(ax + 4))) != 0
		tr.is_spline[ax] = is_spl
		if is_spl {
			if p^ + 8 > len(d) {return tr}
			tr.min_val[ax] = hkx_get_f32(d, p^)
			tr.max_val[ax] = hkx_get_f32(d, p^ + 4)
			p^ += 8
		} else if is_stat {
			if p^ + 4 > len(d) {return tr}
			tr.static_val[ax] = hkx_get_f32(d, p^)
			p^ += 4
		}
	}

	if has_spline && num_items > 0 {
		tr.ctrl_points = make([][3]f32, num_items, allocator)
		for ci in 0 ..< num_items {
			pt := tr.static_val
			for ax in 0 ..< 3 {
				if !tr.is_spline[ax] {continue}
				t: f32
				if quant == 0 {
					if p^ + 1 > len(d) {break}
					t = f32(d[p^]) / 255.0
					p^ += 1
				} else {
					if p^ + 2 > len(d) {break}
					t = f32(hkx_get_u16(d, p^)) / 65535.0
					p^ += 2
				}
				pt[ax] = tr.min_val[ax] + (tr.max_val[ax] - tr.min_val[ax]) * t
			}
			tr.ctrl_points[ci] = pt
		}
		p^ = hkx_align4(p^)
	}
	return tr
}

@(private="file")
hkx_parse_quat_track :: proc(
	d: []u8,
	p: ^int,
	mask: u8,
	rot_quant: u8,
	allocator := context.allocator,
) -> HKX_Spline_Track_Quat {
	tr := HKX_Spline_Track_Quat{static_val = 1}
	if mask == 0 {return tr}
	tr.has_data = true

	if (mask & 0xF0) != 0 {
		// Spline rotation
		tr.is_spline = true
		if p^ + 3 > len(d) {return tr}
		num_items := int(hkx_get_u16(d, p^)) + 1
		tr.degree = d[p^ + 2]
		p^ += 3
		n_knots := num_items + int(tr.degree) + 1
		if p^ + n_knots > len(d) {return tr}
		tr.knots = make([]u8, n_knots, allocator)
		copy(tr.knots, d[p^ : p^ + n_knots])
		p^ += n_knots
		// Alignment before quaternion control points: 4-byte for 32-bit/uncompressed, 2-byte for 16/48-bit, 1-byte for 24/40-bit
		switch rot_quant {
		case 0, 5: p^ = hkx_align4(p^)
		case 2, 4: p^ = (p^ + 1) & ~int(1)
		}
		tr.ctrl_points = make([]quaternion128, num_items, allocator)
		for ci in 0 ..< num_items {
			tr.ctrl_points[ci] = hkx_read_quat(d, p, rot_quant)
		}
		p^ = hkx_align4(p^)
	} else if (mask & 0x0F) != 0 {
		// Static rotation
		switch rot_quant {
		case 0, 5: p^ = hkx_align4(p^)
		case 2, 4: p^ = (p^ + 1) & ~int(1)
		}
		tr.static_val = hkx_read_quat(d, p, rot_quant)
		p^ = hkx_align4(p^)
	}
	return tr
}

// Parses hkaSplineCompressedAnimation + hkaAnimationBinding from a Fallout 4 .hkx animation file.
hkx_parse_animation :: proc(data: []u8, allocator := context.allocator) -> (anim: HKX_Animation, ok: bool) {
	pf := hkx_parse_packfile(data, context.temp_allocator) or_return
	da := pf.data_sec.abs_off

	anim_off: u32 = 0
	bind_off: u32 = 0
	has_anim, has_bind := false, false
	for obj in pf.objs {
		if obj.class_name == "hkaSplineCompressedAnimation" && !has_anim {
			anim_off = obj.data_off
			has_anim = true
		} else if obj.class_name == "hkaAnimationBinding" && !has_bind {
			bind_off = obj.data_off
			has_bind = true
		}
	}
	if !has_anim {return {}, false}

	ao := da + int(anim_off)
	anim.duration = hkx_get_f32(data, ao + 0x14)
	anim.num_tracks = hkx_get_i32(data, ao + 0x18)
	anim.num_frames = hkx_get_i32(data, ao + 0x38)
	anim.num_blocks = hkx_get_i32(data, ao + 0x3c)
	anim.max_frames_per_blk = hkx_get_i32(data, ao + 0x40)
	anim.block_duration = hkx_get_f32(data, ao + 0x48)
	anim.frame_duration = hkx_get_f32(data, ao + 0x50)

	if anim.num_tracks <= 0 || anim.num_tracks > 1024 || anim.num_blocks <= 0 || anim.num_blocks > 256 {
		return {}, false
	}

	if has_bind {
		if map_off, mok := pf.local_map[bind_off + 0x20]; mok {
			cnt := int(hkx_get_u32(data, da + int(bind_off) + 0x28))
			if cnt > 0 && cnt <= 1024 {
				anim.track_to_bone = make([]i16, cnt, allocator)
				for i in 0 ..< cnt {
					anim.track_to_bone[i] = hkx_get_i16(data, da + int(map_off) + i * 2)
				}
			}
		}
	}

	boff_ptr, ok_bo := pf.local_map[anim_off + 0x58]
	data_ptr, ok_dp := pf.local_map[anim_off + 0x98]
	data_sz := int(hkx_get_u32(data, ao + 0xa0))
	if !ok_bo || !ok_dp || data_sz <= 0 {return {}, false}

	blob_start := da + int(data_ptr)
	if blob_start + data_sz > len(data) {return {}, false}
	blob := data[blob_start : blob_start + data_sz]

	anim.blocks = make([]HKX_Spline_Block, int(anim.num_blocks), allocator)
	nt := int(anim.num_tracks)

	for bi in 0 ..< int(anim.num_blocks) {
		b_off := int(hkx_get_u32(data, da + int(boff_ptr) + bi * 4))
		if b_off < 0 || b_off + nt * 4 > len(blob) {break}

		// Read 4-byte mask headers for all tracks in this block
		masks := blob[b_off : b_off + nt * 4]
		p := hkx_align4(b_off + nt * 4)

		tracks := make([]HKX_Spline_Track, nt, allocator)
		for ti in 0 ..< nt {
			qt := masks[ti*4 + 0]
			pm := masks[ti*4 + 1]
			rm := masks[ti*4 + 2]
			sm := masks[ti*4 + 3]

			pos_q := qt & 0x3
			rot_q := (qt >> 2) & 0xF
			scl_q := (qt >> 6) & 0x3

			tracks[ti].pos = hkx_parse_vec3_track(blob, &p, pm, pos_q, 0.0, allocator)
			tracks[ti].rot = hkx_parse_quat_track(blob, &p, rm, rot_q, allocator)
			tracks[ti].scale = hkx_parse_vec3_track(blob, &p, sm, scl_q, 1.0, allocator)
		}
		anim.blocks[bi].tracks = tracks
	}
	return anim, true
}

@(private="file")
bspline_find_span :: proc(n: int, deg: int, u: f32, knots: []u8) -> int {
	if u >= f32(knots[n]) {return n - 1}
	if u <= f32(knots[deg]) {return deg}
	low := deg
	high := n
	mid := (low + high) / 2
	for u < f32(knots[mid]) || u >= f32(knots[mid + 1]) {
		if u < f32(knots[mid]) {
			high = mid
		} else {
			low = mid
		}
		mid = (low + high) / 2
		if high - low <= 1 {break}
	}
	return mid
}

@(private="file")
bspline_basis :: proc(span: int, u: f32, deg: int, knots: []u8, N: ^[8]f32) {
	left, right: [8]f32
	N[0] = 1.0
	for j in 1 ..= deg {
		left[j] = u - f32(knots[span + 1 - j])
		right[j] = f32(knots[span + j]) - u
		saved: f32 = 0.0
		for r in 0 ..< j {
			denom := right[r + 1] + left[j - r]
			temp := denom > 1e-6 ? N[r] / denom : 0.0
			N[r] = saved + right[r + 1] * temp
			saved = left[j - r] * temp
		}
		N[j] = saved
	}
}

@(private="file")
eval_vec3_track :: proc(tr: ^HKX_Spline_Track_Vec3, u: f32, fallback: [3]f32) -> [3]f32 {
	if !tr.has_data {return fallback}
	if len(tr.ctrl_points) == 0 {
		out := fallback
		for ax in 0 ..< 3 {
			if tr.static_val[ax] != 0 || fallback[ax] == 0 {out[ax] = tr.static_val[ax]}
		}
		return tr.static_val
	}
	deg := min(int(tr.degree), 7)
	n := len(tr.ctrl_points)
	if len(tr.knots) < n + deg + 1 {return tr.ctrl_points[0]}
	span := bspline_find_span(n, deg, u, tr.knots)
	N: [8]f32
	bspline_basis(span, u, deg, tr.knots, &N)
	res := [3]f32{0, 0, 0}
	for i in 0 ..= deg {
		idx := clamp(span - deg + i, 0, n - 1)
		res += tr.ctrl_points[idx] * N[i]
	}
	return res
}

@(private="file")
eval_quat_track :: proc(tr: ^HKX_Spline_Track_Quat, u: f32, fallback: quaternion128) -> quaternion128 {
	if !tr.has_data {return fallback}
	if !tr.is_spline || len(tr.ctrl_points) == 0 {return tr.static_val}
	deg := min(int(tr.degree), 7)
	n := len(tr.ctrl_points)
	if len(tr.knots) < n + deg + 1 {return tr.ctrl_points[0]}
	span := bspline_find_span(n, deg, u, tr.knots)
	N: [8]f32
	bspline_basis(span, u, deg, tr.knots, &N)

	// Hemisphere-aligned B-Spline quaternion blend
	ref_idx := clamp(span - deg, 0, n - 1)
	ref := tr.ctrl_points[ref_idx]
	rx, ry, rz, rw: f32 = 0, 0, 0, 0
	for i in 0 ..= deg {
		idx := clamp(span - deg + i, 0, n - 1)
		q := tr.ctrl_points[idx]
		dot := q.x*ref.x + q.y*ref.y + q.z*ref.z + q.w*ref.w
		w := dot < 0 ? -N[i] : N[i]
		rx += q.x * w
		ry += q.y * w
		rz += q.z * w
		rw += q.w * w
	}
	out := quaternion(x = rx, y = ry, z = rz, w = rw)
	if l := abs(out); l > 1e-6 {out = linalg.normalize(out)} else {out = 1}
	return out
}

// Samples a Havok spline-compressed animation at time_sec (looping) into skeleton bone-local transforms.
hkx_sample_animation :: proc(
	anim: ^HKX_Animation,
	skel: ^HKX_Skeleton,
	time_sec: f32,
	out_pos: [][3]f32,
	out_rot: []quaternion128,
	out_scale: [][3]f32,
) {
	nb := min(len(skel.bones), min(len(out_pos), min(len(out_rot), len(out_scale))))
	// Initialize with reference pose from skeleton.hkx
	for i in 0 ..< nb {
		out_pos[i] = skel.bones[i].ref_pos
		out_rot[i] = skel.bones[i].ref_rot
		out_scale[i] = skel.bones[i].ref_scale
	}
	if anim == nil || len(anim.blocks) == 0 || anim.duration <= 0 {return}

	t := math.mod(time_sec, anim.duration)
	if t < 0 {t += anim.duration}

	blk_idx := 0
	local_t := t
	if anim.block_duration > 0 && len(anim.blocks) > 1 {
		blk_idx = clamp(int(t / anim.block_duration), 0, len(anim.blocks) - 1)
		local_t = t - f32(blk_idx) * anim.block_duration
	}
	u := anim.frame_duration > 0 ? local_t / anim.frame_duration : 0.0

	blk := &anim.blocks[blk_idx]
	for ti in 0 ..< len(blk.tracks) {
		bone_idx := ti
		if ti < len(anim.track_to_bone) {
			bone_idx = int(anim.track_to_bone[ti])
		}
		if bone_idx < 0 || bone_idx >= nb {continue}
		tr := &blk.tracks[ti]
		if tr.pos.has_data {
			out_pos[bone_idx] = eval_vec3_track(&tr.pos, u, skel.bones[bone_idx].ref_pos)
		}
		if tr.rot.has_data {
			out_rot[bone_idx] = eval_quat_track(&tr.rot, u, skel.bones[bone_idx].ref_rot)
		}
		if tr.scale.has_data {
			out_scale[bone_idx] = eval_vec3_track(&tr.scale, u, skel.bones[bone_idx].ref_scale)
		}
	}
}

// Inspects any Havok Packfile v11 (.hkx or embedded NIF bhkPhysicsSystem) and classifies its contents.
hkx_probe_packfile :: proc(data: []u8) -> (sum: HKX_Packfile_Summary, ok: bool) {
	pf := hkx_parse_packfile(data, context.temp_allocator) or_return
	sum.file_version = pf.file_version
	sum.num_sections = pf.num_sections
	sum.class_count = len(pf.class_names)
	sum.object_count = len(pf.objs)
	sum.local_fixups = len(pf.local_map)
	sum.global_fixups = pf.global_fixups
	sum.bytes_parsed = len(data)
	sum.kind = .Generic_Packfile

	has_anim, has_skel, has_bg, has_phys, has_cloth := false, false, false, false, false
	for obj in pf.objs {
		switch obj.class_name {
		case "hkaSplineCompressedAnimation", "hkaInterleavedUncompressedAnimation":
			has_anim = true
		case "hkaSkeleton":
			has_skel = true
		case "hkbBehaviorGraph", "hkbBehaviorGraphData", "hkbStateMachine", "hkbClipGenerator":
			has_bg = true
		case "hknpPhysicsSystemData", "hkpPhysicsData", "hknpBodyCinfo", "hkpRigidBody":
			has_phys = true
		case "hclClothData", "hclClothContainer":
			has_cloth = true
		}
	}
	if has_bg {
		sum.kind = .Behavior_Graph
	} else if has_anim {
		sum.kind = .Animation
	} else if has_phys {
		sum.kind = .Physics
	} else if has_cloth {
		sum.kind = .Cloth
	} else if has_skel {
		sum.kind = .Skeleton
	}
	return sum, true
}

// Helper to read an hkArray<hkStringPtr> at (obj_off + field_off) inside __data__.
@(private="file")
hkx_read_string_array :: proc(
	pf: ^HKX_Packfile,
	obj_off: u32,
	field_off: u32,
	allocator := context.allocator,
) -> []string {
	da := pf.data_sec.abs_off
	arr_ptr, ok_p := pf.local_map[obj_off + field_off]
	if !ok_p {return nil}
	cnt := int(hkx_get_u32(pf.data, da + int(obj_off + field_off) + 8))
	if cnt <= 0 || cnt > 4096 {return nil}
	out := make([]string, cnt, allocator)
	for i in 0 ..< cnt {
		if str_off, sok := pf.local_map[arr_ptr + u32(i * 8)]; sok {
			out[i] = strings.clone(hkx_cstr(pf.data, da + int(str_off)), allocator)
		}
	}
	return out
}

// Parses a Fallout 4 Havok Behavior Graph (.hkx) extracting events, variables, states, and clip names.
hkx_parse_behavior_graph :: proc(data: []u8, allocator := context.allocator) -> (bg: HKX_Behavior_Graph, ok: bool) {
	pf := hkx_parse_packfile(data, context.temp_allocator) or_return
	da := pf.data_sec.abs_off

	clips := make([dynamic]string, 0, 32, allocator)
	states := make([dynamic]string, 0, 32, allocator)
	found_bg := false

	for obj in pf.objs {
		switch obj.class_name {
		case "hkbBehaviorGraph":
			found_bg = true
			if bg.name == "" {
				if noff, nok := pf.local_map[obj.data_off + 0x18]; nok {
					bg.name = strings.clone(hkx_cstr(data, da + int(noff)), allocator)
				}
			}
		case "hkbBehaviorGraphStringData":
			found_bg = true
			if len(bg.events) == 0 {
				bg.events = hkx_read_string_array(&pf, obj.data_off, 0x10, allocator)
			}
			if len(bg.variables) == 0 {
				bg.variables = hkx_read_string_array(&pf, obj.data_off, 0x30, allocator)
			}
		case "hkbClipGenerator":
			found_bg = true
			// animationName string pointer is at +0x48 in hk_2014.1.0-r1 64-bit
			if noff, nok := pf.local_map[obj.data_off + 0x48]; nok {
				s := hkx_cstr(data, da + int(noff))
				if len(s) > 0 {append(&clips, strings.clone(s, allocator))}
			} else if noff2, nok2 := pf.local_map[obj.data_off + 0x18]; nok2 {
				s := hkx_cstr(data, da + int(noff2))
				if len(s) > 0 {append(&clips, strings.clone(s, allocator))}
			}
		case "hkbStateMachine::StateInfo", "hkbStateMachine":
			found_bg = true
			if noff, nok := pf.local_map[obj.data_off + 0x18]; nok {
				s := hkx_cstr(data, da + int(noff))
				if len(s) > 0 {append(&states, strings.clone(s, allocator))}
			}
		}
	}

	if !found_bg {
		delete(clips)
		delete(states)
		return {}, false
	}
	bg.clips = clips[:]
	bg.states = states[:]
	bg.object_count = len(pf.objs)
	bg.bytes_parsed = len(data)
	return bg, true
}

// Parses Havok Physics data (hknpPhysicsSystemData / hkpPhysicsData) from a standalone .hkx or NIF bhkPhysicsSystem blob.
hkx_parse_physics :: proc(data: []u8, allocator := context.allocator) -> (ph: HKX_Physics_Data, ok: bool) {
	pf := hkx_parse_packfile(data, context.temp_allocator) or_return
	da := pf.data_sec.abs_off

	bodies := make([dynamic]HKX_Physics_Body, 0, 16, allocator)
	shape_count := 0
	found_phys := false

	for obj in pf.objs {
		cname := obj.class_name
		if cname == "hknpPhysicsSystemData" || cname == "hkpPhysicsData" {
			found_phys = true
			if cname == "hknpPhysicsSystemData" {
				// bodyCinfos hkArray at +0x40 in hk_2014.1.0-r1 (stride 0x60 = 96 bytes)
				if arr_off, aok := pf.local_map[obj.data_off + 0x40]; aok {
					cnt := int(hkx_get_u32(data, da + int(obj.data_off) + 0x48))
					if cnt > 0 && cnt <= 2048 {
						for i in 0 ..< cnt {
							bo := da + int(arr_off) + i * 96
							if bo + 96 > len(data) {break}
							px := hkx_get_f32(data, bo + 0x30)
							py := hkx_get_f32(data, bo + 0x34)
							pz := hkx_get_f32(data, bo + 0x38)
							qx := hkx_get_f32(data, bo + 0x40)
							qy := hkx_get_f32(data, bo + 0x44)
							qz := hkx_get_f32(data, bo + 0x48)
							qw := hkx_get_f32(data, bo + 0x4C)
							q := quaternion(x = qx, y = qy, z = qz, w = qw)
							if l := abs(q); l > 1e-6 {q = linalg.normalize(q)} else {q = 1}
							bname := ""
							if noff, nok := pf.local_map[arr_off + u32(i * 96) + 0x50]; nok {
								bname = hkx_cstr(data, da + int(noff))
							}
							append(&bodies, HKX_Physics_Body{
								name     = strings.clone(bname, allocator),
								position = {px, py, pz},
								rotation = q,
							})
						}
					}
				}
			}
		} else if strings.has_prefix(cname, "hknp") && strings.has_suffix(cname, "Shape") {
			found_phys = true
			shape_count += 1
			skind := HKX_Physics_Shape_Kind.Unknown
			if strings.contains(cname, "Sphere") {skind = .Sphere}
			else if strings.contains(cname, "Capsule") {skind = .Capsule}
			else if strings.contains(cname, "Box") {skind = .Box}
			else if strings.contains(cname, "ConvexPolytope") {skind = .Convex_Polytope}
			else if strings.contains(cname, "CompressedMesh") {skind = .Compressed_Mesh}
			else if strings.contains(cname, "Compound") {skind = .Compound}
			if len(bodies) == 0 {
				append(&bodies, HKX_Physics_Body{
					name       = strings.clone(cname, allocator),
					shape_kind = skind,
					rotation   = 1,
				})
			} else if bodies[len(bodies)-1].shape_kind == .Unknown {
				bodies[len(bodies)-1].shape_kind = skind
			}
		} else if strings.has_prefix(cname, "hkp") && (strings.has_suffix(cname, "Shape") || cname == "hkpRigidBody") {
			found_phys = true
			if strings.has_suffix(cname, "Shape") {shape_count += 1}
		}
	}

	if !found_phys {
		delete(bodies)
		return {}, false
	}
	ph.bodies = bodies[:]
	ph.shape_count = shape_count
	ph.object_count = len(pf.objs)
	ph.bytes_parsed = len(data)
	return ph, true
}
