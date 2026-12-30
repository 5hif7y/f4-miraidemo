package f4_port

import "core:encoding/endian"
import "core:math/linalg"
import "core:strings"

// Fallout 4 NIF (20.2.0.7, user_version=12, stream=130) static geometry parser.

VF_VERTEX         :: u16(0x0001)
VF_UVS            :: u16(0x0002)
VF_UVS2           :: u16(0x0004)
VF_NORMALS        :: u16(0x0008)
VF_TANGENTS       :: u16(0x0010)
VF_VERTEX_COLORS  :: u16(0x0020)
VF_SKINNED        :: u16(0x0040)
VF_LAND_DATA      :: u16(0x0080)
VF_EYE_DATA       :: u16(0x0100)
VF_INSTANCE       :: u16(0x0200)
VF_FULL_PRECISION :: u16(0x0400)

NIF_Transform :: struct {
	translation: [3]f32,
	rotation:    matrix[3, 3]f32,
	scale:       f32,
}

NIF_Shape :: struct {
	name:          string,
	material_path: string, // .bgsm / .bgem if present on shader property
	diffuse_tex:   string, // fallback from BSShaderTextureSet
	normal_tex:    string,
	smooth_tex:    string,
	glow_tex:      string,
	alpha_test:    bool,
	alpha_blend:   bool,
	alpha_ref:     u8,
	two_sided:     bool,
	positions:     [][3]f32,
	normals:       [][3]f32,
	uvs:           [][2]f32,
	indices:       []u32,
}

NIF_Model :: struct {
	version:        u32,
	user_version:   u32,
	user_version_2: u32,
	shapes:         [dynamic]NIF_Shape,
}

nif_destroy :: proc(m: ^NIF_Model, allocator := context.allocator) {
	for &s in m.shapes {
		delete(s.name, allocator)
		delete(s.material_path, allocator)
		delete(s.diffuse_tex, allocator)
		delete(s.normal_tex, allocator)
		delete(s.smooth_tex, allocator)
		delete(s.glow_tex, allocator)
		delete(s.positions, allocator)
		delete(s.normals, allocator)
		delete(s.uvs, allocator)
		delete(s.indices, allocator)
	}
	delete(m.shapes)
	m^ = {}
}

@(private="file")
nif_reader :: struct {
	data: []u8,
	pos:  int,
}

@(private="file")
nr_u8 :: proc(r: ^nif_reader) -> (u8, bool) {
	if r.pos + 1 > len(r.data) {return 0, false}
	v := r.data[r.pos]
	r.pos += 1
	return v, true
}

@(private="file")
nr_u16 :: proc(r: ^nif_reader) -> (u16, bool) {
	if r.pos + 2 > len(r.data) {return 0, false}
	v, _ := endian.get_u16(r.data[r.pos:r.pos+2], .Little)
	r.pos += 2
	return v, true
}

@(private="file")
nr_i32 :: proc(r: ^nif_reader) -> (i32, bool) {
	if r.pos + 4 > len(r.data) {return 0, false}
	v, _ := endian.get_i32(r.data[r.pos:r.pos+4], .Little)
	r.pos += 4
	return v, true
}

@(private="file")
nr_u32 :: proc(r: ^nif_reader) -> (u32, bool) {
	if r.pos + 4 > len(r.data) {return 0, false}
	v, _ := endian.get_u32(r.data[r.pos:r.pos+4], .Little)
	r.pos += 4
	return v, true
}

@(private="file")
nr_u64 :: proc(r: ^nif_reader) -> (u64, bool) {
	if r.pos + 8 > len(r.data) {return 0, false}
	v, _ := endian.get_u64(r.data[r.pos:r.pos+8], .Little)
	r.pos += 8
	return v, true
}

@(private="file")
nr_f32 :: proc(r: ^nif_reader) -> (f32, bool) {
	v, ok := nr_u32(r)
	return transmute(f32)v, ok
}

@(private="file")
nr_short_str :: proc(r: ^nif_reader) -> (s: string, ok: bool) {
	n := int(nr_u8(r) or_return)
	if r.pos + n > len(r.data) {return "", false}
	s = string(r.data[r.pos : r.pos + n])
	r.pos += n
	return s, true
}

@(private="file")
nr_sized_str :: proc(r: ^nif_reader) -> (s: string, ok: bool) {
	n := int(nr_u32(r) or_return)
	if n < 0 || r.pos + n > len(r.data) {return "", false}
	s = string(r.data[r.pos : r.pos + n])
	r.pos += n
	return s, true
}

@(private="file")
half_to_f32 :: proc "contextless" (h: u16) -> f32 {
	sign := u32(h & 0x8000) << 16
	exp := u32(h & 0x7C00) >> 10
	mant := u32(h & 0x03FF)
	if exp == 0 {
		if mant == 0 {return transmute(f32)sign}
		for (mant & 0x0400) == 0 {
			mant <<= 1
			exp -= 1
		}
		exp += 1
		mant &= 0x03FF
		bits := sign | ((exp + 112) << 23) | (mant << 13)
		return transmute(f32)bits
	}
	if exp == 31 {
		bits := sign | 0x7F80_0000 | (mant << 13)
		return transmute(f32)bits
	}
	bits := sign | ((exp + 112) << 23) | (mant << 13)
	return transmute(f32)bits
}

@(private="file")
nif_transform_identity :: proc() -> NIF_Transform {
	return NIF_Transform{
		translation = {0, 0, 0},
		rotation    = linalg.MATRIX3F32_IDENTITY,
		scale       = 1.0,
	}
}

@(private="file")
nif_transform_mul :: proc(parent, child: NIF_Transform) -> NIF_Transform {
	out: NIF_Transform
	out.scale = parent.scale * child.scale
	out.rotation = parent.rotation * child.rotation
	out.translation = parent.translation + parent.scale * (parent.rotation * child.translation)
	return out
}

@(private="file")
nr_av_object :: proc(r: ^nif_reader) -> (name_idx: i32, flags: u32, xform: NIF_Transform, ok: bool) {
	name_idx = nr_i32(r) or_return
	num_extra := nr_u32(r) or_return
	if int(num_extra) > 4096 {return 0, 0, {}, false}
	for _ in 0 ..< num_extra {
		_ = nr_i32(r) or_return
	}
	_ = nr_i32(r) or_return // controller
	flags = nr_u32(r) or_return
	tx := nr_f32(r) or_return
	ty := nr_f32(r) or_return
	tz := nr_f32(r) or_return
	// Row-major 3x3 in NIF; Odin matrix[3,3]f32 literal is row-major.
	m00 := nr_f32(r) or_return
	m01 := nr_f32(r) or_return
	m02 := nr_f32(r) or_return
	m10 := nr_f32(r) or_return
	m11 := nr_f32(r) or_return
	m12 := nr_f32(r) or_return
	m20 := nr_f32(r) or_return
	m21 := nr_f32(r) or_return
	m22 := nr_f32(r) or_return
	sc := nr_f32(r) or_return
	_ = nr_i32(r) or_return // collision_object

	xform = NIF_Transform{
		translation = {tx, ty, tz},
		rotation    = matrix[3, 3]f32{
			m00, m01, m02,
			m10, m11, m12,
			m20, m21, m22,
		},
		scale = sc,
	}
	return name_idx, flags, xform, true
}

@(private="file")
NIF_Parsed_Header :: struct {
	version:        u32,
	user_version:   u32,
	user_version_2: u32,
	block_types:    []string,
	block_type_idx: []u16,
	block_offsets:  []int,
	block_sizes:    []int,
	strings_table:  []string,
}

@(private="file")
is_node_type :: proc(t: string) -> bool {
	return t == "NiNode" ||
		t == "BSFadeNode" ||
		t == "BSMultiBoundNode" ||
		t == "BSLeafAnimNode" ||
		t == "BSOrderedNode" ||
		t == "BSValueNode" ||
		t == "BSTreeNode" ||
		t == "NiBillboardNode" ||
		t == "NiSwitchNode"
}

@(private="file")
is_trishape_type :: proc(t: string) -> bool {
	return t == "BSTriShape" ||
		t == "BSMeshLODTriShape" ||
		t == "BSSubIndexTriShape" ||
		t == "BSDynamicTriShape"
}

@(private="file")
parse_header :: proc(data: []u8, allocator := context.temp_allocator) -> (h: NIF_Parsed_Header, ok: bool) {
	nl := strings.index_byte(string(data[:min(len(data), 128)]), '\n')
	if nl < 0 {return {}, false}
	r := nif_reader{data = data, pos = nl + 1}

	h.version = nr_u32(&r) or_return
	_ = nr_u8(&r) or_return // endian (1 = LE)
	h.user_version = nr_u32(&r) or_return
	num_blocks := int(nr_u32(&r) or_return)
	if num_blocks <= 0 || num_blocks > 65536 {return {}, false}
	h.user_version_2 = nr_u32(&r) or_return

	// Export info short strings: 3 standard + Max Filepath when user_version_2 == 130 (FO4).
	_ = nr_short_str(&r) or_return
	_ = nr_short_str(&r) or_return
	_ = nr_short_str(&r) or_return
	if h.user_version_2 == 130 {
		_ = nr_short_str(&r) or_return
	}

	num_types := int(nr_u16(&r) or_return)
	if num_types <= 0 || num_types > 4096 {return {}, false}
	h.block_types = make([]string, num_types, allocator)
	for i in 0 ..< num_types {
		h.block_types[i] = nr_sized_str(&r) or_return
	}

	h.block_type_idx = make([]u16, num_blocks, allocator)
	for i in 0 ..< num_blocks {
		ti := nr_u16(&r) or_return
		if int(ti) >= num_types {return {}, false}
		h.block_type_idx[i] = ti
	}

	h.block_sizes = make([]int, num_blocks, allocator)
	for i in 0 ..< num_blocks {
		h.block_sizes[i] = int(nr_u32(&r) or_return)
	}

	num_strings := int(nr_u32(&r) or_return)
	_ = nr_u32(&r) or_return // max_string_len
	if num_strings < 0 || num_strings > 65536 {return {}, false}
	h.strings_table = make([]string, num_strings, allocator)
	for i in 0 ..< num_strings {
		h.strings_table[i] = nr_sized_str(&r) or_return
	}

	num_groups := int(nr_u32(&r) or_return)
	if num_groups < 0 || num_groups > 4096 {return {}, false}
	for _ in 0 ..< num_groups {
		_ = nr_u32(&r) or_return
	}

	h.block_offsets = make([]int, num_blocks, allocator)
	off := r.pos
	for i in 0 ..< num_blocks {
		if off + h.block_sizes[i] > len(data) {return {}, false}
		h.block_offsets[i] = off
		off += h.block_sizes[i]
	}
	return h, true
}

@(private="file")
get_nif_string :: proc(h: ^NIF_Parsed_Header, idx: i32) -> string {
	if idx < 0 || int(idx) >= len(h.strings_table) {return ""}
	return h.strings_table[idx]
}

@(private="file")
parse_shader_info :: proc(
	data: []u8,
	h: ^NIF_Parsed_Header,
	shader_idx: i32,
	alpha_idx: i32,
	shape: ^NIF_Shape,
	allocator := context.allocator,
) {
	if alpha_idx >= 0 && int(alpha_idx) < len(h.block_offsets) {
		ar := nif_reader{data = data[h.block_offsets[alpha_idx] : h.block_offsets[alpha_idx] + h.block_sizes[alpha_idx]]}
		if _, ok1 := nr_i32(&ar); ok1 { // name
			if n_ex, ok2 := nr_u32(&ar); ok2 && n_ex < 256 {
				for _ in 0 ..< n_ex {_, _ = nr_i32(&ar)}
				_, _ = nr_i32(&ar) // controller
				if flags, ok3 := nr_u16(&ar); ok3 {
					shape.alpha_blend = (flags & 0x0001) != 0
					shape.alpha_test = (flags & 0x0200) != 0
				}
				if thr, ok4 := nr_u8(&ar); ok4 {shape.alpha_ref = thr}
			}
		}
	}

	if shader_idx < 0 || int(shader_idx) >= len(h.block_offsets) {return}
	t := h.block_types[h.block_type_idx[shader_idx]]
	if t != "BSLightingShaderProperty" && t != "BSEffectShaderProperty" {return}

	sr := nif_reader{data = data[h.block_offsets[shader_idx] : h.block_offsets[shader_idx] + h.block_sizes[shader_idx]]}
	// BSLightingShaderProperty / BSEffectShaderProperty start with shader_type (u32) ONLY in older?
	// In FO4 (bs_version == 130):
	// BSLightingShaderProperty: shader_type (u32) is ONLY present if bs_version < 130? Wait:
	// In FO4 NIFs, BSLightingShaderProperty starts with:
	//   NiObjectNET: name (i32), num_extra_data (u32), extra_data[], controller (i32)
	//   Wait: BSLightingShaderProperty in nif.xml has shader_type BEFORE NiObjectNET only in Skyrim?
	//   Actually in nif.xml: BSLightingShaderProperty has `Shader Type` (u32) as a *block-type suffix* in the header? No, it's a field at offset 0 of BSLightingShaderProperty!
	//   Let's check: in FO4, if `name_idx` at offset 0 is a valid string ending in .bgsm/.bgem, then there is no shader_type before name; otherwise shader_type is at offset 0 and name_idx is at offset 4.
	if t == "BSLightingShaderProperty" {
		first, ok0 := nr_i32(&sr)
		if !ok0 {return}
		name_idx := first
		if h.user_version_2 >= 130 {
			// In FO4 (user_version_2 == 130), shader_type (u32) precedes name_idx (i32).
			if second, ok1 := nr_i32(&sr); ok1 {
				name_idx = second
			}
		} else {
			s0 := get_nif_string(h, first)
			if !(ascii_has_suffix(s0, ".bgsm") || ascii_has_suffix(s0, ".bgem")) && first >= 0 && first <= 22 {
				if second, ok1 := nr_i32(&sr); ok1 {
					name_idx = second
				}
			}
		}
		mat_name := get_nif_string(h, name_idx)
		if mat_name != "" {
			if ascii_has_suffix(mat_name, ".bgsm") || ascii_has_suffix(mat_name, ".bgem") {
				shape.material_path = normalize_material_path(mat_name, allocator)
			}
		}
		// Skip extra_data + controller to read shader flags + texture_set
		if n_ex, ok2 := nr_u32(&sr); ok2 && n_ex < 256 {
			for _ in 0 ..< n_ex {_, _ = nr_i32(&sr)}
			_, _ = nr_i32(&sr) // controller
			sf1, ok_sf1 := nr_u32(&sr)
			sf2, ok_sf2 := nr_u32(&sr)
			if ok_sf1 && ok_sf2 {
				_ = sf1
				shape.two_sided = (sf2 & 0x0000_0010) != 0 // SLSF2_Double_Sided
				_, _ = nr_f32(&sr) // uv_offset.x
				_, _ = nr_f32(&sr) // uv_offset.y
				_, _ = nr_f32(&sr) // uv_scale.x
				_, _ = nr_f32(&sr) // uv_scale.y
				if tex_set_idx, ok_ts := nr_i32(&sr); ok_ts && tex_set_idx >= 0 && int(tex_set_idx) < len(h.block_offsets) {
					if h.block_types[h.block_type_idx[tex_set_idx]] == "BSShaderTextureSet" {
						tr := nif_reader{data = data[h.block_offsets[tex_set_idx] : h.block_offsets[tex_set_idx] + h.block_sizes[tex_set_idx]]}
						if n_tex, ok_nt := nr_u32(&tr); ok_nt && n_tex <= 16 {
							for ti in 0 ..< n_tex {
								ts, ok_s := nr_sized_str(&tr)
								if !ok_s {break}
								if ts == "" {continue}
								switch ti {
								case 0: shape.diffuse_tex = normalize_texture_path(ts, allocator)
								case 1: shape.normal_tex = normalize_texture_path(ts, allocator)
								case 2: shape.glow_tex = normalize_texture_path(ts, allocator)
								case 7: shape.smooth_tex = normalize_texture_path(ts, allocator)
								}
							}
						}
					}
				}
			}
		}
	} else {
		// BSEffectShaderProperty: name_idx is at offset 0
		name_idx, ok0 := nr_i32(&sr)
		if !ok0 {return}
		mat_name := get_nif_string(h, name_idx)
		if mat_name != "" {
			if ascii_has_suffix(mat_name, ".bgsm") || ascii_has_suffix(mat_name, ".bgem") {
				shape.material_path = normalize_material_path(mat_name, allocator)
			}
		}
	}
}

@(private="file")
parse_trishape :: proc(
	data: []u8,
	h: ^NIF_Parsed_Header,
	block_idx: int,
	parent_xform: NIF_Transform,
	out: ^[dynamic]NIF_Shape,
	allocator := context.allocator,
) {
	t := h.block_types[h.block_type_idx[block_idx]]
	r := nif_reader{data = data[h.block_offsets[block_idx] : h.block_offsets[block_idx] + h.block_sizes[block_idx]]}

	name_idx, flags, local_xform, ok_av := nr_av_object(&r)
	if !ok_av {return}
	if (flags & 0x0001) != 0 {return} // hidden node
	sname := get_nif_string(h, name_idx)
	if strings.contains(ascii_to_lower(sname, context.temp_allocator), "editormarker") {return}

	world_xform := nif_transform_mul(parent_xform, local_xform)

	// Bounding sphere (center + radius)
	for _ in 0 ..< 4 {_, _ = nr_f32(&r)}

	// Skin, ShaderProperty, AlphaProperty
	if _, ok := nr_i32(&r); !ok {return} // skin
	shader_idx, ok_sh := nr_i32(&r); if !ok_sh {return}
	alpha_idx, ok_al := nr_i32(&r); if !ok_al {return}

	vdesc, ok_vd := nr_u64(&r); if !ok_vd {return}
	num_tris_u, ok_nt := nr_u32(&r); if !ok_nt {return}
	num_verts_u, ok_nv := nr_u16(&r); if !ok_nv {return}
	data_size_u, ok_ds := nr_u32(&r); if !ok_ds {return}
	num_tris := int(num_tris_u)
	num_verts := int(num_verts_u)
	_ = data_size_u

	if num_verts == 0 || num_tris == 0 {return}

	vsize := int(vdesc & 0xF) * 4
	vflags := u16((vdesc >> 44) & 0xFFFF)

	is_dynamic := t == "BSDynamicTriShape"
	dyn_positions: [][3]f32
	if is_dynamic {
		dyn_size_u, ok_dyn := nr_u32(&r); if !ok_dyn {return}
		dyn_size := int(dyn_size_u)
		if r.pos + dyn_size > len(r.data) {return}
		if dyn_size >= num_verts * 16 {
			dyn_positions = make([][3]f32, num_verts, context.temp_allocator)
			for i in 0 ..< num_verts {
				base := r.pos + i * 16
				x, _ := endian.get_u32(r.data[base+0:base+4], .Little)
				y, _ := endian.get_u32(r.data[base+4:base+8], .Little)
				z, _ := endian.get_u32(r.data[base+8:base+12], .Little)
				dyn_positions[i] = {transmute(f32)x, transmute(f32)y, transmute(f32)z}
			}
		}
		r.pos += dyn_size
	}

	if vsize <= 0 || r.pos + num_verts * vsize > len(r.data) {return}
	vbuf := r.data[r.pos : r.pos + num_verts * vsize]
	r.pos += num_verts * vsize

	if r.pos + num_tris * 6 > len(r.data) {return}
	if num_tris > 2_000_000 || r.pos + num_tris * 6 > len(r.data) {return}
	ibuf := r.data[r.pos : r.pos + num_tris * 6]

	positions := make([][3]f32, num_verts, allocator)
	normals := make([][3]f32, num_verts, allocator)
	uvs := make([][2]f32, num_verts, allocator)

	has_pos := (vflags & VF_VERTEX) != 0
	has_uv := (vflags & VF_UVS) != 0
	has_nrm := (vflags & VF_NORMALS) != 0
	full_prec := (vflags & VF_FULL_PRECISION) != 0 || is_dynamic

	// Attribute byte offsets encoded in vdesc nibbles (4-byte units).
	off_pos := int((vdesc >> 4) & 0xF) * 4
	off_uv := int((vdesc >> 8) & 0xF) * 4
	off_nrm := int((vdesc >> 16) & 0xF) * 4

	for i in 0 ..< num_verts {
		vo := i * vsize
		cur := vo
		p: [3]f32
		if has_pos {
			po := vo + off_pos
			if full_prec {
				if po + 16 <= vo + vsize {
					x, _ := endian.get_u32(vbuf[po+0:po+4], .Little)
					y, _ := endian.get_u32(vbuf[po+4:po+8], .Little)
					z, _ := endian.get_u32(vbuf[po+8:po+12], .Little)
					p = {transmute(f32)x, transmute(f32)y, transmute(f32)z}
					cur = po + 16
				}
			} else {
				if po + 8 <= vo + vsize {
					hx, _ := endian.get_u16(vbuf[po+0:po+2], .Little)
					hy, _ := endian.get_u16(vbuf[po+2:po+4], .Little)
					hz, _ := endian.get_u16(vbuf[po+4:po+6], .Little)
					p = {half_to_f32(hx), half_to_f32(hy), half_to_f32(hz)}
					cur = po + 8
				}
			}
		}
		if len(dyn_positions) == num_verts {
			p = dyn_positions[i]
		}
		positions[i] = world_xform.translation + world_xform.scale * (world_xform.rotation * p)

		if has_uv {
			uo := off_uv > 0 ? vo + off_uv : cur
			if uo + 4 <= vo + vsize {
				hu, _ := endian.get_u16(vbuf[uo+0:uo+2], .Little)
				hv, _ := endian.get_u16(vbuf[uo+2:uo+4], .Little)
				uvs[i] = {half_to_f32(hu), half_to_f32(hv)}
				cur = uo + 4
			}
		}

		n := [3]f32{0, 0, 1}
		if has_nrm {
			no := off_nrm > 0 ? vo + off_nrm : cur
			if no + 4 <= vo + vsize {
				nx := f32(vbuf[no+0]) / 255.0 * 2.0 - 1.0
				ny := f32(vbuf[no+1]) / 255.0 * 2.0 - 1.0
				nz := f32(vbuf[no+2]) / 255.0 * 2.0 - 1.0
				n = world_xform.rotation * [3]f32{nx, ny, nz}
				if l := linalg.length(n); l > 1e-5 {n /= l} else {n = {0, 0, 1}}
			}
		}
		normals[i] = n
	}

	indices := make([]u32, num_tris * 3, allocator)
	valid_tris := 0
	for ti in 0 ..< num_tris {
		o := ti * 6
		i0, _ := endian.get_u16(ibuf[o+0:o+2], .Little)
		i1, _ := endian.get_u16(ibuf[o+2:o+4], .Little)
		i2, _ := endian.get_u16(ibuf[o+4:o+6], .Little)
		if int(i0) < num_verts && int(i1) < num_verts && int(i2) < num_verts {
			indices[valid_tris*3+0] = u32(i0)
			indices[valid_tris*3+1] = u32(i1)
			indices[valid_tris*3+2] = u32(i2)
			valid_tris += 1
		}
	}
	if valid_tris == 0 {
		delete(positions, allocator)
		delete(normals, allocator)
		delete(uvs, allocator)
		delete(indices, allocator)
		return
	}
	if valid_tris < num_tris {
		shrunk := make([]u32, valid_tris * 3, allocator)
		copy(shrunk, indices[:valid_tris * 3])
		delete(indices, allocator)
		indices = shrunk
	}

	shape := NIF_Shape{
		name      = strings.clone(get_nif_string(h, name_idx), allocator),
		positions = positions,
		normals   = normals,
		uvs       = uvs,
		indices   = indices,
	}
	parse_shader_info(data, h, shader_idx, alpha_idx, &shape, allocator)
	append(out, shape)
}

@(private="file")
walk_nif_block :: proc(
	data: []u8,
	h: ^NIF_Parsed_Header,
	block_idx: int,
	parent_xform: NIF_Transform,
	is_root: bool,
	visited: []bool,
	out: ^[dynamic]NIF_Shape,
	allocator := context.allocator,
) {
	if block_idx < 0 || block_idx >= len(h.block_offsets) {return}
	if visited[block_idx] {return}
	visited[block_idx] = true

	t := h.block_types[h.block_type_idx[block_idx]]
	if is_trishape_type(t) {
		parse_trishape(data, h, block_idx, parent_xform, out, allocator)
		return
	}
	if !is_node_type(t) {return}

	r := nif_reader{data = data[h.block_offsets[block_idx] : h.block_offsets[block_idx] + h.block_sizes[block_idx]]}
	name_idx, flags, local_xform, ok_av := nr_av_object(&r)
	if !ok_av {return}
	if (flags & 0x0001) != 0 {return} // hidden branch
	nname := get_nif_string(h, name_idx)
	if strings.contains(ascii_to_lower(nname, context.temp_allocator), "editormarker") {return}

	// In Creation Engine, the world REFR transform replaces the root NiNode's local transform
	// (discarding any residual 3ds Max export rotation/offset on block 0).
	world_xform := is_root ? parent_xform : nif_transform_mul(parent_xform, local_xform)
	num_children, ok_nc := nr_u32(&r)
	if !ok_nc || num_children > 4096 {return}
	for _ in 0 ..< num_children {
		child_idx, ok_c := nr_i32(&r)
		if !ok_c {break}
		if child_idx >= 0 {
			walk_nif_block(data, h, int(child_idx), world_xform, false, visited, out, allocator)
		}
	}
}

// Parses a Fallout 4 NIF binary into flattened world-space shapes (in NIF/FO4 Z-up units).
nif_parse :: proc(data: []u8, allocator := context.allocator) -> (model: NIF_Model, ok: bool) {
	h := parse_header(data, context.temp_allocator) or_return
	model.version = h.version
	model.user_version = h.user_version
	model.user_version_2 = h.user_version_2
	model.shapes = make([dynamic]NIF_Shape, allocator)

	visited := make([]bool, len(h.block_offsets), context.temp_allocator)
	// Walk from root block 0
	walk_nif_block(data, &h, 0, nif_transform_identity(), true, visited, &model.shapes, allocator)

	// If root wasn't a standard node or missed unattached trishapes, parse any unvisited trishape
	if len(model.shapes) == 0 {
		for i in 0 ..< len(h.block_offsets) {
			if visited[i] {continue}
			if is_trishape_type(h.block_types[h.block_type_idx[i]]) {
				parse_trishape(data, &h, i, nif_transform_identity(), &model.shapes, allocator)
			}
		}
	}
	return model, len(model.shapes) > 0
}
