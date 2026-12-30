package f4_port

import "core:encoding/endian"
import "core:strings"

BGSM_MAGIC :: u32(0x4D53_4742) // "BGSM"
BGEM_MAGIC :: u32(0x4D45_4742) // "BGEM"

Material_Kind :: enum u8 {
	Unknown,
	BGSM,
	BGEM,
}

Material_Data :: struct {
	kind:            Material_Kind,
	version:         u32,
	uv_offset:       [2]f32,
	uv_scale:        [2]f32,
	alpha:           f32,
	alpha_blend:     bool,
	alpha_test:      bool,
	alpha_test_ref:  u8,
	two_sided:       bool,
	diffuse_tex:     string,
	normal_tex:      string,
	smooth_spec_tex: string,
	glow_tex:        string,
	smoothness:      f32,
	specular_color:  [3]f32,
	specular_mult:   f32,
	emissive:        bool,
	emissive_color:  [3]f32,
	emissive_mult:   f32,
	base_color:      [3]f32,
}

material_destroy :: proc(m: ^Material_Data, allocator := context.allocator) {
	delete(m.diffuse_tex, allocator)
	delete(m.normal_tex, allocator)
	delete(m.smooth_spec_tex, allocator)
	delete(m.glow_tex, allocator)
	m^ = {}
}

@(private="file")
mat_reader :: struct {
	data: []u8,
	pos:  int,
}

@(private="file")
mr_u8 :: proc(r: ^mat_reader) -> (u8, bool) {
	if r.pos + 1 > len(r.data) {return 0, false}
	v := r.data[r.pos]
	r.pos += 1
	return v, true
}

@(private="file")
mr_bool :: proc(r: ^mat_reader) -> (bool, bool) {
	v, ok := mr_u8(r)
	return v != 0, ok
}

@(private="file")
mr_u32 :: proc(r: ^mat_reader) -> (u32, bool) {
	if r.pos + 4 > len(r.data) {return 0, false}
	v, _ := endian.get_u32(r.data[r.pos:r.pos+4], .Little)
	r.pos += 4
	return v, true
}

@(private="file")
mr_f32 :: proc(r: ^mat_reader) -> (f32, bool) {
	v, ok := mr_u32(r)
	return transmute(f32)v, ok
}

@(private="file")
mr_vec3 :: proc(r: ^mat_reader) -> ([3]f32, bool) {
	x, ok1 := mr_f32(r)
	y, ok2 := mr_f32(r)
	z, ok3 := mr_f32(r)
	return {x, y, z}, ok1 && ok2 && ok3
}

@(private="file")
mr_string :: proc(r: ^mat_reader, allocator := context.allocator) -> (string, bool) {
	n, ok := mr_u32(r)
	if !ok || int(n) < 0 || r.pos + int(n) > len(r.data) {return "", false}
	raw := r.data[r.pos : r.pos + int(n)]
	r.pos += int(n)
	end := len(raw)
	for end > 0 && raw[end-1] == 0 {end -= 1}
	if end == 0 {return "", true}
	return normalize_texture_path(string(raw[:end]), allocator), true
}

normalize_texture_path :: proc(raw: string, allocator := context.allocator) -> string {
	norm := normalize_path(raw, context.temp_allocator)
	if len(norm) == 0 {return ""}
	if idx := strings.index(norm, "/textures/"); idx >= 0 {
		return strings.clone(norm[idx+1:], allocator)
	}
	if strings.has_prefix(norm, "data/textures/") {
		return strings.clone(norm[5:], allocator)
	}
	if !strings.has_prefix(norm, "textures/") {
		return strings.concatenate({"textures/", norm}, allocator)
	}
	return strings.clone(norm, allocator)
}

normalize_material_path :: proc(raw: string, allocator := context.allocator) -> string {
	norm := normalize_path(raw, context.temp_allocator)
	if len(norm) == 0 {return ""}
	if idx := strings.index(norm, "/materials/"); idx >= 0 {
		return strings.clone(norm[idx+1:], allocator)
	}
	if strings.has_prefix(norm, "data/materials/") {
		return strings.clone(norm[5:], allocator)
	}
	if !strings.has_prefix(norm, "materials/") {
		return strings.concatenate({"materials/", norm}, allocator)
	}
	return strings.clone(norm, allocator)
}

material_parse :: proc(data: []u8, allocator := context.allocator) -> (m: Material_Data, ok: bool) {
	r := mat_reader{data = data}
	magic := mr_u32(&r) or_return
	switch magic {
	case BGSM_MAGIC: m.kind = .BGSM
	case BGEM_MAGIC: m.kind = .BGEM
	case: return {}, false
	}

	m.version = mr_u32(&r) or_return
	_ = mr_u32(&r) or_return // tile_flags
	m.uv_offset.x = mr_f32(&r) or_return
	m.uv_offset.y = mr_f32(&r) or_return
	m.uv_scale.x = mr_f32(&r) or_return
	m.uv_scale.y = mr_f32(&r) or_return
	if m.uv_scale.x == 0 {m.uv_scale.x = 1}
	if m.uv_scale.y == 0 {m.uv_scale.y = 1}

	m.alpha = mr_f32(&r) or_return
	m.alpha_blend = mr_bool(&r) or_return
	_ = mr_u32(&r) or_return // alpha_blend_mode_1
	_ = mr_u32(&r) or_return // alpha_blend_mode_2
	m.alpha_test_ref = mr_u8(&r) or_return
	m.alpha_test = mr_bool(&r) or_return
	_ = mr_bool(&r) or_return // z_buffer_write
	_ = mr_bool(&r) or_return // z_buffer_test
	_ = mr_bool(&r) or_return // screen_space_reflections
	_ = mr_bool(&r) or_return // wetness_ssr
	_ = mr_bool(&r) or_return // decal
	m.two_sided = mr_bool(&r) or_return
	_ = mr_bool(&r) or_return // decal_no_fade
	_ = mr_bool(&r) or_return // non_occluder
	_ = mr_bool(&r) or_return // refraction
	_ = mr_bool(&r) or_return // refraction_falloff
	_ = mr_f32(&r) or_return  // refraction_power
	_ = mr_bool(&r) or_return // environment_mapping_window (or envmap)
	_ = mr_f32(&r) or_return  // envmap_mask_scale
	_ = mr_bool(&r) or_return // grayscale_to_palette_color

	m.base_color = {1, 1, 1}
	m.smoothness = 0.5
	m.specular_color = {1, 1, 1}
	m.specular_mult = 1.0
	defer if !ok {material_destroy(&m, allocator)}

	if m.kind == .BGSM {
		m.diffuse_tex = mr_string(&r, allocator) or_return
		m.normal_tex = mr_string(&r, allocator) or_return
		m.smooth_spec_tex = mr_string(&r, allocator) or_return
		_, _ = mr_string(&r, context.temp_allocator) // greyscale
		_, _ = mr_string(&r, context.temp_allocator) // envmap
		m.glow_tex = mr_string(&r, allocator) or_return
		_, _ = mr_string(&r, context.temp_allocator) // inner_layer
		_, _ = mr_string(&r, context.temp_allocator) // wrinkles
		_, _ = mr_string(&r, context.temp_allocator) // displacement

		// Optional trailing PBR fields (best-effort; keep parsed textures even if truncated)
		if _, ok_tail := mr_bool(&r); ok_tail { // enable_editor_alpha_ref
			_, _ = mr_bool(&r) // rim_lighting
			_, _ = mr_f32(&r)  // rim_power
			_, _ = mr_f32(&r)  // back_light_power
			_, _ = mr_bool(&r) // subsurface_lighting
			_, _ = mr_f32(&r)  // subsurface_rolloff
			if spec_en, sok := mr_bool(&r); sok {
				if sc, scok := mr_vec3(&r); scok {m.specular_color = sc}
				if sm, smok := mr_f32(&r); smok {m.specular_mult = spec_en ? sm : 0}
				if smth, ok2 := mr_f32(&r); ok2 {m.smoothness = clamp(smth, 0, 1)}
				_, _ = mr_f32(&r) // fresnel_power
				_, _ = mr_f32(&r) // wetness_spec_scale
				_, _ = mr_f32(&r) // wetness_spec_power
				_, _ = mr_f32(&r) // wetness_min_var
				_, _ = mr_f32(&r) // wetness_envmap_scale
				_, _ = mr_f32(&r) // wetness_fresnel_power
				_, _ = mr_f32(&r) // wetness_metalness
				_, _ = mr_bool(&r) // pbr
				if em_en, eok := mr_bool(&r); eok {
					m.emissive = em_en
					if em_en {
						if ec, ecok := mr_vec3(&r); ecok {m.emissive_color = ec}
					}
					if em, emok := mr_f32(&r); emok {m.emissive_mult = em}
				}
			}
		}
	} else {
		// BGEM
		m.diffuse_tex = mr_string(&r, allocator) or_return
		_, _ = mr_string(&r, context.temp_allocator) // grayscale
		_, _ = mr_string(&r, context.temp_allocator) // envmap
		m.normal_tex = mr_string(&r, allocator) or_return
		_, _ = mr_string(&r, context.temp_allocator) // envmap_mask
		_, _ = mr_bool(&r) // blood_enabled
		_, _ = mr_bool(&r) // effect_lighting
		_, _ = mr_bool(&r) // falloff
		_, _ = mr_bool(&r) // falloff_color
		_, _ = mr_bool(&r) // grayscale_to_palette_alpha
		_, _ = mr_bool(&r) // soft_enabled
		if bc, bcok := mr_vec3(&r); bcok {m.base_color = bc}
		if bs, bsok := mr_f32(&r); bsok {m.base_color *= bs}
	}

	return m, true
}
