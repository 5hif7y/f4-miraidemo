package f4_port

import "core:encoding/endian"
import "core:strings"

// FaceGen / Fallout 4 .tri (FRTRI003) facial & head morph target parser.

TRI_MAGIC :: "FRTRI003"

TRI_Diff_Morph :: struct {
	name:   string,
	scale:  f32,
	deltas: [][3]f32, // scaled delta per vertex
}

TRI_Stat_Morph :: struct {
	name:    string,
	indices: []u32,
}

TRI_Data :: struct {
	positions:    [][3]f32,
	uvs:          [][2]f32,
	tris:         [][3]u32,
	diff_morphs:  []TRI_Diff_Morph,
	stat_morphs:  []TRI_Stat_Morph,
	bytes_parsed: int,
}

tri_destroy :: proc(t: ^TRI_Data, allocator := context.allocator) {
	delete(t.positions, allocator)
	delete(t.uvs, allocator)
	delete(t.tris, allocator)
	for &m in t.diff_morphs {
		delete(m.name, allocator)
		delete(m.deltas, allocator)
	}
	delete(t.diff_morphs, allocator)
	for &m in t.stat_morphs {
		delete(m.name, allocator)
		delete(m.indices, allocator)
	}
	delete(t.stat_morphs, allocator)
	t^ = {}
}

@(private="file")
tri_u32 :: proc(d: []u8, p: ^int) -> (u32, bool) {
	if p^ + 4 > len(d) {return 0, false}
	v, _ := endian.get_u32(d[p^:p^+4], .Little)
	p^ += 4
	return v, true
}

@(private="file")
tri_f32 :: proc(d: []u8, p: ^int) -> (f32, bool) {
	v, ok := tri_u32(d, p)
	return transmute(f32)v, ok
}

@(private="file")
tri_i16 :: proc(d: []u8, p: ^int) -> (i16, bool) {
	if p^ + 2 > len(d) {return 0, false}
	v, _ := endian.get_i16(d[p^:p^+2], .Little)
	p^ += 2
	return v, true
}

@(private="file")
tri_str :: proc(d: []u8, p: ^int, allocator := context.allocator) -> (s: string, ok: bool) {
	n := int(tri_u32(d, p) or_return)
	if n < 0 || n > 4096 || p^ + n > len(d) {return "", false}
	end := n
	for end > 0 && d[p^ + end - 1] == 0 {end -= 1}
	s = strings.clone(string(d[p^ : p^ + end]), allocator)
	p^ += n
	return s, true
}

// Parses a Fallout 4 .tri (FRTRI003) morph target file completely.
tri_parse :: proc(data: []u8, allocator := context.allocator) -> (t: TRI_Data, ok: bool) {
	if len(data) < 64 || string(data[0:8]) != TRI_MAGIC {return {}, false}
	defer if !ok {tri_destroy(&t, allocator)}

	p := 8
	num_verts := int(tri_u32(data, &p) or_return)
	num_tris := int(tri_u32(data, &p) or_return)
	num_quads := int(tri_u32(data, &p) or_return)
	num_stat := int(tri_u32(data, &p) or_return)
	num_diff := int(tri_u32(data, &p) or_return)
	num_uv := int(tri_u32(data, &p) or_return)
	_ = tri_u32(data, &p) or_return // flags
	num_mod_verts := int(tri_u32(data, &p) or_return)
	_ = tri_u32(data, &p) or_return // num_mod_morphs
	_ = tri_u32(data, &p) or_return // num_stat_verts
	p += 16 // reserved

	if num_verts < 0 || num_verts > 500_000 || num_tris < 0 || num_tris > 1_000_000 {return {}, false}

	// Base vertex positions
	if p + num_verts * 12 > len(data) {return {}, false}
	t.positions = make([][3]f32, num_verts, allocator)
	for i in 0 ..< num_verts {
		x, _ := tri_f32(data, &p)
		y, _ := tri_f32(data, &p)
		z, _ := tri_f32(data, &p)
		t.positions[i] = {x, y, z}
	}

	// Modifier vertices (skip/consume)
	if num_mod_verts > 0 {
		if p + num_mod_verts * 12 > len(data) {return {}, false}
		p += num_mod_verts * 12
	}

	// Triangles
	if num_tris > 0 {
		if p + num_tris * 12 > len(data) {return {}, false}
		t.tris = make([][3]u32, num_tris, allocator)
		for i in 0 ..< num_tris {
			a, _ := tri_u32(data, &p)
			b, _ := tri_u32(data, &p)
			c, _ := tri_u32(data, &p)
			t.tris[i] = {a, b, c}
		}
	}

	// Quads
	if num_quads > 0 {
		if p + num_quads * 16 > len(data) {return {}, false}
		p += num_quads * 16
	}

	// UVs
	if num_uv > 0 {
		if p + num_uv * 8 > len(data) {return {}, false}
		t.uvs = make([][2]f32, num_uv, allocator)
		for i in 0 ..< num_uv {
			u, _ := tri_f32(data, &p)
			v, _ := tri_f32(data, &p)
			t.uvs[i] = {u, v}
		}
		// UV face indices
		p += num_tris * 12 + num_quads * 16
		if p > len(data) {p = len(data)}
	}

	// Differential morphs
	if num_diff > 0 && num_diff <= 1024 && p < len(data) {
		dm := make([dynamic]TRI_Diff_Morph, 0, num_diff, allocator)
		for _ in 0 ..< num_diff {
			mname, nok := tri_str(data, &p, allocator)
			if !nok {break}
			sc, sok := tri_f32(data, &p)
			if !sok || p + num_verts * 6 > len(data) {
				delete(mname, allocator)
				break
			}
			deltas := make([][3]f32, num_verts, allocator)
			for vi in 0 ..< num_verts {
				dx, _ := tri_i16(data, &p)
				dy, _ := tri_i16(data, &p)
				dz, _ := tri_i16(data, &p)
				deltas[vi] = {f32(dx) * sc, f32(dy) * sc, f32(dz) * sc}
			}
			append(&dm, TRI_Diff_Morph{name = mname, scale = sc, deltas = deltas})
		}
		t.diff_morphs = dm[:]
	}

	// Stat morphs
	if num_stat > 0 && num_stat <= 1024 && p < len(data) {
		sm := make([dynamic]TRI_Stat_Morph, 0, num_stat, allocator)
		for _ in 0 ..< num_stat {
			mname, nok := tri_str(data, &p, allocator)
			if !nok {break}
			cnt, cok := tri_u32(data, &p)
			if !cok || p + int(cnt) * 4 > len(data) {
				delete(mname, allocator)
				break
			}
			idxs := make([]u32, int(cnt), allocator)
			for k in 0 ..< int(cnt) {
				v, _ := tri_u32(data, &p)
				idxs[k] = v
			}
			append(&sm, TRI_Stat_Morph{name = mname, indices = idxs})
		}
		t.stat_morphs = sm[:]
	}

	t.bytes_parsed = len(data)
	ok = true
	return t, true
}
