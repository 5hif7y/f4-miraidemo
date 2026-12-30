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
	kind:                       Material_Kind,
	version:                    u32,
	tile_flags:                 u32,
	uv_offset:                  [2]f32,
	uv_scale:                   [2]f32,
	alpha:                      f32,
	alpha_blend:                bool,
	alpha_blend_mode_1:         u32,
	alpha_blend_mode_2:         u32,
	alpha_test_ref:             u8,
	alpha_test:                 bool,
	z_buffer_write:             bool,
	z_buffer_test:              bool,
	screen_space_reflections:   bool,
	wetness_ssr:                bool,
	decal:                      bool,
	two_sided:                  bool,
	decal_no_fade:              bool,
	non_occluder:               bool,
	refraction:                 bool,
	refraction_falloff:         bool,
	refraction_power:           f32,
	envmap_window:              bool,
	envmap_mask_scale:          f32,
	grayscale_to_palette_color: bool,

	// Textures (all 9 BGSM / 5 BGEM slots)
	diffuse_tex:                string,
	normal_tex:                 string,
	smooth_spec_tex:            string,
	greyscale_tex:              string,
	envmap_tex:                 string,
	glow_tex:                   string,
	inner_layer_tex:            string,
	wrinkles_tex:               string,
	displacement_tex:           string,
	envmap_mask_tex:            string,

	// BGSM lighting & PBR parameters
	enable_editor_alpha_ref:    bool,
	rim_lighting:               bool,
	rim_power:                  f32,
	back_light_power:           f32,
	subsurface_lighting:        bool,
	subsurface_rolloff:         f32,
	specular_enabled:           bool,
	specular_color:             [3]f32,
	specular_mult:              f32,
	smoothness:                 f32,
	fresnel_power:              f32,
	wetness_spec_scale:         f32,
	wetness_spec_power:         f32,
	wetness_min_var:            f32,
	wetness_envmap_scale:       f32,
	wetness_fresnel_power:      f32,
	wetness_metalness:          f32,
	pbr:                        bool,
	emissive:                   bool,
	emissive_color:             [3]f32,
	emissive_mult:              f32,
	root_material_path:         string,
	aniso_lighting:             bool,
	emit_enabled_flag:          bool,
	model_space_normals:        bool,
	external_emittance:         bool,
	lum_emittance:              f32,
	use_adaptative_emissive:    bool,
	adaptative_emissive_exp:    f32,
	adaptative_emissive_min:    f32,
	adaptative_emissive_max:    f32,
	back_lighting:              bool,
	receive_shadows:            bool,
	hide_secret:                bool,
	cast_shadows:               bool,
	dissolve_fade:              bool,
	assume_shadowmask:          bool,
	glowmap:                    bool,
	envmap_eye:                 bool,
	hair:                       bool,
	hair_tint_color:            [3]f32,
	tree:                       bool,
	facegen:                    bool,
	skin_tint:                  bool,
	tessellate:                 bool,
	displacement_tex_bias:      f32,
	displacement_tex_scale:     f32,
	tessellation_pn_scale:      f32,
	tessellation_base_factor:   f32,
	tessellation_fade_dist:     f32,
	grayscale_to_palette_scale: f32,
	skew_specular_alpha:        bool,

	// BGEM effect parameters
	blood_enabled:              bool,
	effect_lighting_enabled:    bool,
	falloff_enabled:            bool,
	falloff_color_enabled:      bool,
	grayscale_to_palette_alpha: bool,
	soft_enabled:               bool,
	base_color:                 [3]f32,
	base_color_scale:           f32,
	falloff_start_angle:        f32,
	falloff_stop_angle:         f32,
	falloff_start_opacity:      f32,
	falloff_stop_opacity:       f32,
	lighting_influence:         f32,
	envmap_min_lod:             u8,
	soft_depth:                 f32,
	effect_pbr_specular:        bool,

	bytes_parsed:               int,
}

material_destroy :: proc(m: ^Material_Data, allocator := context.allocator) {
	delete(m.diffuse_tex, allocator)
	delete(m.normal_tex, allocator)
	delete(m.smooth_spec_tex, allocator)
	delete(m.greyscale_tex, allocator)
	delete(m.envmap_tex, allocator)
	delete(m.glow_tex, allocator)
	delete(m.inner_layer_tex, allocator)
	delete(m.wrinkles_tex, allocator)
	delete(m.displacement_tex, allocator)
	delete(m.envmap_mask_tex, allocator)
	delete(m.root_material_path, allocator)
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
	m.tile_flags = mr_u32(&r) or_return
	m.uv_offset.x = mr_f32(&r) or_return
	m.uv_offset.y = mr_f32(&r) or_return
	m.uv_scale.x = mr_f32(&r) or_return
	m.uv_scale.y = mr_f32(&r) or_return
	if m.uv_scale.x == 0 {m.uv_scale.x = 1}
	if m.uv_scale.y == 0 {m.uv_scale.y = 1}

	m.alpha = mr_f32(&r) or_return
	m.alpha_blend = mr_bool(&r) or_return
	m.alpha_blend_mode_1 = mr_u32(&r) or_return
	m.alpha_blend_mode_2 = mr_u32(&r) or_return
	m.alpha_test_ref = mr_u8(&r) or_return
	m.alpha_test = mr_bool(&r) or_return
	m.z_buffer_write = mr_bool(&r) or_return
	m.z_buffer_test = mr_bool(&r) or_return
	m.screen_space_reflections = mr_bool(&r) or_return
	m.wetness_ssr = mr_bool(&r) or_return
	m.decal = mr_bool(&r) or_return
	m.two_sided = mr_bool(&r) or_return
	m.decal_no_fade = mr_bool(&r) or_return
	m.non_occluder = mr_bool(&r) or_return
	m.refraction = mr_bool(&r) or_return
	m.refraction_falloff = mr_bool(&r) or_return
	m.refraction_power = mr_f32(&r) or_return
	m.envmap_window = mr_bool(&r) or_return
	m.envmap_mask_scale = mr_f32(&r) or_return
	if m.version >= 10 {
		m.grayscale_to_palette_color = mr_bool(&r) or_return
	} else {
		m.grayscale_to_palette_color = mr_bool(&r) or_return
	}

	m.base_color = {1, 1, 1}
	m.base_color_scale = 1.0
	m.smoothness = 0.5
	m.specular_color = {1, 1, 1}
	m.specular_mult = 1.0
	defer if !ok {material_destroy(&m, allocator)}

	if m.kind == .BGSM {
		m.diffuse_tex = mr_string(&r, allocator) or_return
		m.normal_tex = mr_string(&r, allocator) or_return
		m.smooth_spec_tex = mr_string(&r, allocator) or_return
		m.greyscale_tex = mr_string(&r, allocator) or_return
		m.envmap_tex = mr_string(&r, allocator) or_return
		m.glow_tex = mr_string(&r, allocator) or_return
		m.inner_layer_tex = mr_string(&r, allocator) or_return
		m.wrinkles_tex = mr_string(&r, allocator) or_return
		m.displacement_tex = mr_string(&r, allocator) or_return

		// Complete BGSM tail fields (v2..v22)
		if v, ok_t := mr_bool(&r); ok_t {m.enable_editor_alpha_ref = v}
		if v, ok_t := mr_bool(&r); ok_t {m.rim_lighting = v}
		if v, ok_t := mr_f32(&r); ok_t {m.rim_power = v}
		if v, ok_t := mr_f32(&r); ok_t {m.back_light_power = v}
		if v, ok_t := mr_bool(&r); ok_t {m.subsurface_lighting = v}
		if v, ok_t := mr_f32(&r); ok_t {m.subsurface_rolloff = v}
		if spec_en, sok := mr_bool(&r); sok {
			m.specular_enabled = spec_en
			if sc, scok := mr_vec3(&r); scok {m.specular_color = sc}
			if sm, smok := mr_f32(&r); smok {m.specular_mult = spec_en ? sm : 0}
			if smth, ok2 := mr_f32(&r); ok2 {m.smoothness = clamp(smth, 0, 1)}
			if v, ok2 := mr_f32(&r); ok2 {m.fresnel_power = v}
			if v, ok2 := mr_f32(&r); ok2 {m.wetness_spec_scale = v}
			if v, ok2 := mr_f32(&r); ok2 {m.wetness_spec_power = v}
			if v, ok2 := mr_f32(&r); ok2 {m.wetness_min_var = v}
			if v, ok2 := mr_f32(&r); ok2 {m.wetness_envmap_scale = v}
			if v, ok2 := mr_f32(&r); ok2 {m.wetness_fresnel_power = v}
			if v, ok2 := mr_f32(&r); ok2 {m.wetness_metalness = v}
			if v, ok2 := mr_bool(&r); ok2 {m.pbr = v}
			if m.version >= 8 {
				if rp, rpok := mr_string(&r, allocator); rpok {m.root_material_path = rp}
			}
			if v, ok2 := mr_bool(&r); ok2 {m.aniso_lighting = v}
			if em_en, eok := mr_bool(&r); eok {
				m.emissive = em_en
				m.emit_enabled_flag = em_en
				if em_en {
					if ec, ecok := mr_vec3(&r); ecok {m.emissive_color = ec}
				}
				if em, emok := mr_f32(&r); emok {m.emissive_mult = em}
			}
			if v, ok2 := mr_bool(&r); ok2 {m.model_space_normals = v}
			if v, ok2 := mr_bool(&r); ok2 {m.external_emittance = v}
			if m.version >= 12 {
				if v, ok2 := mr_f32(&r); ok2 {m.lum_emittance = v}
				if v, ok2 := mr_bool(&r); ok2 {m.use_adaptative_emissive = v}
				if v, ok2 := mr_f32(&r); ok2 {m.adaptative_emissive_exp = v}
				if v, ok2 := mr_f32(&r); ok2 {m.adaptative_emissive_min = v}
				if v, ok2 := mr_f32(&r); ok2 {m.adaptative_emissive_max = v}
			}
			if v, ok2 := mr_bool(&r); ok2 {m.back_lighting = v}
			if v, ok2 := mr_bool(&r); ok2 {m.receive_shadows = v}
			if v, ok2 := mr_bool(&r); ok2 {m.hide_secret = v}
			if v, ok2 := mr_bool(&r); ok2 {m.cast_shadows = v}
			if v, ok2 := mr_bool(&r); ok2 {m.dissolve_fade = v}
			if v, ok2 := mr_bool(&r); ok2 {m.assume_shadowmask = v}
			if v, ok2 := mr_bool(&r); ok2 {m.glowmap = v}
			if v, ok2 := mr_bool(&r); ok2 {m.envmap_window = m.envmap_window || v}
			if v, ok2 := mr_bool(&r); ok2 {m.envmap_eye = v}
			if v, ok2 := mr_bool(&r); ok2 {m.hair = v}
			if v, ok2 := mr_vec3(&r); ok2 {m.hair_tint_color = v}
			if v, ok2 := mr_bool(&r); ok2 {m.tree = v}
			if v, ok2 := mr_bool(&r); ok2 {m.facegen = v}
			if v, ok2 := mr_bool(&r); ok2 {m.skin_tint = v}
			if v, ok2 := mr_bool(&r); ok2 {m.tessellate = v}
			if v, ok2 := mr_f32(&r); ok2 {m.displacement_tex_bias = v}
			if v, ok2 := mr_f32(&r); ok2 {m.displacement_tex_scale = v}
			if v, ok2 := mr_f32(&r); ok2 {m.tessellation_pn_scale = v}
			if v, ok2 := mr_f32(&r); ok2 {m.tessellation_base_factor = v}
			if v, ok2 := mr_f32(&r); ok2 {m.tessellation_fade_dist = v}
			if v, ok2 := mr_f32(&r); ok2 {m.grayscale_to_palette_scale = v}
			if m.version >= 1 {
				if v, ok2 := mr_bool(&r); ok2 {m.skew_specular_alpha = v}
			}
		}
	} else {
		// BGEM (v2..v22)
		m.diffuse_tex = mr_string(&r, allocator) or_return
		m.greyscale_tex = mr_string(&r, allocator) or_return
		m.envmap_tex = mr_string(&r, allocator) or_return
		m.normal_tex = mr_string(&r, allocator) or_return
		m.envmap_mask_tex = mr_string(&r, allocator) or_return
		if v, ok2 := mr_bool(&r); ok2 {m.blood_enabled = v}
		if v, ok2 := mr_bool(&r); ok2 {m.effect_lighting_enabled = v}
		if v, ok2 := mr_bool(&r); ok2 {m.falloff_enabled = v}
		if v, ok2 := mr_bool(&r); ok2 {m.falloff_color_enabled = v}
		if v, ok2 := mr_bool(&r); ok2 {m.grayscale_to_palette_alpha = v}
		if v, ok2 := mr_bool(&r); ok2 {m.soft_enabled = v}
		if bc, bcok := mr_vec3(&r); bcok {m.base_color = bc}
		if bs, bsok := mr_f32(&r); bsok {
			m.base_color_scale = bs
			m.base_color *= bs
		}
		if v, ok2 := mr_f32(&r); ok2 {m.falloff_start_angle = v}
		if v, ok2 := mr_f32(&r); ok2 {m.falloff_stop_angle = v}
		if v, ok2 := mr_f32(&r); ok2 {m.falloff_start_opacity = v}
		if v, ok2 := mr_f32(&r); ok2 {m.falloff_stop_opacity = v}
		if v, ok2 := mr_f32(&r); ok2 {m.lighting_influence = v}
		if v, ok2 := mr_u8(&r); ok2 {m.envmap_min_lod = v}
		if v, ok2 := mr_f32(&r); ok2 {m.soft_depth = v}
		if m.version >= 11 {
			if v, ok2 := mr_vec3(&r); ok2 {m.emissive_color = v}
		}
		if m.version >= 15 {
			if v, ok2 := mr_f32(&r); ok2 {m.adaptative_emissive_exp = v}
			if v, ok2 := mr_f32(&r); ok2 {m.adaptative_emissive_min = v}
			if v, ok2 := mr_f32(&r); ok2 {m.adaptative_emissive_max = v}
		}
		if m.version >= 16 {
			if v, ok2 := mr_bool(&r); ok2 {m.effect_pbr_specular = v}
		}
	}

	m.bytes_parsed = r.pos
	return m, true
}
