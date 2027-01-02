package f4

import "core:fmt"
import "core:math"
import "core:math/linalg"
import "core:slice"
import "core:strings"
import ctime "core:time"
import "mirai:asset"
import "mirai:core"
import gui "mirai:engine/gui"
import render "mirai:engine/render"
import "mirai:host"
import gpu "mirai:render"
import "mirai:std/base"
import mg "mirai:std/geom"
import mm "mirai:std/math"
import phys "plugins:physics/runtime"
import port "project:plugins/f4/runtime/port"

// 1 Fallout 4 world unit ≈ 1/70 meter (~1.42857 cm).
FO4_TO_METERS :: f32(1.0 / 70.0)
FO4_CELL_UNITS :: f32(4096.0)
FO4_LAND_STEP_UNITS :: f32(128.0) // 4096 / 32

MAX_NEW_MESHES_PER_TICK :: 2
BURST_NEW_MESHES_PER_TICK :: 12
BURST_REF_THRESHOLD :: 1800
MAX_INITIAL_REFS :: 1800
MAX_SPAWN_REFS_PER_TICK :: 96
MAX_LANDS_PER_TICK :: 6
MAX_LODS_PER_TICK :: 2
MAX_MESH_COLLIDERS :: 1024
MAX_POINT_LIGHTS :: 24
SHADOW_CAST_DIST_SQ :: f32(45.0 * 45.0)
LIGHT_SPAWN_DIST_SQ :: f32(55.0 * 55.0)
CLUTTER_MAX_DIST_SQ :: f32(2600.0 * 2600.0)
STREAM_TIME_BUDGET :: 2 * ctime.Millisecond
BURST_TIME_BUDGET :: 12 * ctime.Millisecond
TEXTURE_MAX_DIM :: 512

@(private="file")
is_distant_clutter :: proc(model_path: string) -> bool {
	norm := port.normalize_path(model_path, context.temp_allocator)
	return strings.contains(norm, "/clutter/") ||
		strings.contains(norm, "/setdressing/") ||
		strings.contains(norm, "/debris/") ||
		strings.contains(norm, "/grass/") ||
		strings.contains(norm, "/plants/") ||
		strings.contains(norm, "/foliage/") ||
		strings.contains(norm, "/markers/") ||
		strings.contains(norm, "/effects/") ||
		strings.contains(norm, "/fx/")
}

@(private="file")
wants_mesh_collider :: proc(norm_path: string) -> bool {
	if strings.contains(norm_path, "/grass/") ||
		strings.contains(norm_path, "/plants/") ||
		strings.contains(norm_path, "/foliage/") ||
		strings.contains(norm_path, "/fx/") ||
		strings.contains(norm_path, "/decal") ||
		strings.contains(norm_path, "/markers/") ||
		strings.contains(norm_path, "/effects/") ||
		strings.contains(norm_path, "/clutter/") ||
		strings.contains(norm_path, "/trash/") ||
		strings.contains(norm_path, "/vines/") ||
		strings.contains(norm_path, "/shrub") ||
		strings.contains(norm_path, "/bush") {
		return false
	}
	return strings.has_prefix(norm_path, "meshes/architecture/") ||
		strings.has_prefix(norm_path, "meshes/interiors/") ||
		strings.has_prefix(norm_path, "meshes/landscape/")
}

@(private="package")
fo4_to_mirai_pos :: #force_inline proc(p, origin: [3]f32) -> [3]f32 {
	d := (p - origin) * FO4_TO_METERS
	return {d.x, d.z, -d.y}
}

@(private="package")
mirai_to_fo4_pos :: #force_inline proc(p, origin: [3]f32) -> [3]f32 {
	inv := 1.0 / FO4_TO_METERS
	return {origin.x + p.x * inv, origin.y - p.z * inv, origin.z + p.y * inv}
}

@(private="file")
track_cell_entity :: proc(cache: ^F4_Cache, cell_id: u32, e: core.Entity) {
	if ents, ok := &cache.cell_ents[cell_id]; ok {
		append(ents, e)
	} else {
		arr := make([dynamic]core.Entity, 0, 32)
		append(&arr, e)
		cache.cell_ents[cell_id] = arr
	}
}

@(private="package")
f4_clear_world_state :: proc(cache: ^F4_Cache, commands: core.Commands, players: ^core.Table(F4_Player)) {
	for e in cache.spawned_ents {core.commands_destroy(commands, e)}
	clear(&cache.spawned_ents)
	for _, ents in cache.cell_ents {
		for e in ents {core.commands_destroy(commands, e)}
		delete(ents)
	}
	clear(&cache.cell_ents)
	clear(&cache.cell_colliders)
	for e in cache.lod_ents {core.commands_destroy(commands, e)}
	clear(&cache.lod_ents)
	for e in cache.rig_ents {core.commands_destroy(commands, e)}
	clear(&cache.rig_ents)
	cache.sun_ent = {}
	cache.sky_ent = {}
	cache.vol_ent = {}
	clear(&cache.player_visual_ents)
	clear(&cache.weapon_ents)
	f4_player_skins_free(cache)
	f4_npc_skins_free(cache)
	for _, ents in cache.npc_visuals {
		for e in ents {core.commands_destroy(commands, e)}
		delete(ents)
	}
	clear(&cache.npc_visuals)
	for _, ents in cache.npc_weapons {
		for e in ents {core.commands_destroy(commands, e)}
		delete(ents)
	}
	clear(&cache.npc_weapons)
	for pr in cache.projectiles {core.commands_destroy(commands, pr.entity)}
	clear(&cache.projectiles)
	for &nm in cache.active_navms {port.navmesh_destroy(&nm)}
	clear(&cache.active_navms)
	cache.navms_loaded_for = 0
	cache.vats = {}
	for _, list in cache.container_loot {
		for it in list {delete(it.name)}
		delete(list)
	}
	clear(&cache.container_loot)
	clear(&cache.active_cells)
	clear(&cache.active_cell_set)
	clear(&cache.loaded_land_cells)
	clear(&cache.pending_refs)
	clear(&cache.pending_actors)
	clear(&cache.pending_lands)
	for lr in cache.pending_lods {delete(lr.path)}
	clear(&cache.pending_lods)
	clear(&cache.fos_disabled_refs)
	cache.world_ready = false
	cache.player_visual_built = false
	cache.has_water_level = false
	cache.player_swimming = false
	cache.refs_spawned = 0
	cache.lands_built = 0
	cache.lods_built = 0
	cache.lights_spawned = 0
	cache.npcs_spawned = 0
	cache.colliders_built = 0
	if players != nil {
		pit := core.rows(players)
		for pe, _ in core.each(&pit) {
			core.commands_destroy(commands, pe)
		}
	}
	cache.player_spawned = false
}

@(private="package")
fo4_to_mirai_vec :: #force_inline proc(v: [3]f32) -> [3]f32 {
	return {v.x, v.z, -v.y}
}

// Converts Fallout 4 Euler angles (rx, ry, rz in radians, Z-up) into a Mirai Y-up quaternion.
// Uses basis conjugation M_mirai = P * M_fo4 * P^T where P maps (x,y,z) -> (x,z,-y).
@(private="file")
fo4_rot_to_mirai_quat :: proc(rot: [3]f32) -> mm.Quat {
	cx, sx := math.cos(-rot.x), math.sin(-rot.x)
	cy, sy := math.cos(-rot.y), math.sin(-rot.y)
	cz, sz := math.cos(-rot.z), math.sin(-rot.z)

	rx := matrix[3, 3]f32{
		1, 0, 0,
		0, cx, -sx,
		0, sx, cx,
	}
	ry := matrix[3, 3]f32{
		cy, 0, sy,
		0, 1, 0,
		-sy, 0, cy,
	}
	rz := matrix[3, 3]f32{
		cz, -sz, 0,
		sz, cz, 0,
		0, 0, 1,
	}
	m_fo4 := rx * ry * rz

	// P maps FO4 (x, y, z) -> Mirai (x, z, -y)
	p := matrix[3, 3]f32{
		1, 0, 0,
		0, 0, 1,
		0, -1, 0,
	}
	pt := matrix[3, 3]f32{
		1, 0, 0,
		0, 0, -1,
		0, 1, 0,
	}
	m_mirai := p * m_fo4 * pt
	q := linalg.quaternion_from_matrix3_f32(m_mirai)
	out: mm.Quat
	out.x, out.y, out.z, out.w = q.x, q.y, q.z, q.w
	return out
}

@(private="file")
ensure_base_materials :: proc(cache: ^F4_Cache, assets: ^host.Assets) {
	if cache.fallback_mat == {} {
		info := asset.MATERIAL_DEFAULTS
		info.base_color = {0.55, 0.54, 0.52}
		info.roughness = 0.85
		if id, ok := host.assets_material_generate(assets, info); ok {
			cache.fallback_mat = id
		}
	}
	if cache.terrain_mat == {} {
		info := asset.MATERIAL_DEFAULTS
		info.base_color = {0.032, 0.035, 0.032}
		info.roughness = 0.99
		if id, ok := host.assets_material_generate(assets, info); ok {
			cache.terrain_mat = id
		}
	}
	if cache.npc_mat == {} {
		info := asset.MATERIAL_DEFAULTS
		info.base_color = {0.16, 0.42, 0.68} // Vault-Tec blue accent for spawned NPCs
		info.roughness = 0.65
		if id, ok := host.assets_material_generate(assets, info); ok {
			cache.npc_mat = id
		}
	}
	if cache.water_mat == {} {
		info := asset.MATERIAL_DEFAULTS
		info.base_color = {0.05, 0.14, 0.16}
		info.opacity = 0.76
		info.alpha_mode = .Blend
		info.roughness = 0.08
		info.metallic = 0.10
		info.ior = 1.333
		if id, ok := host.assets_material_generate(assets, info); ok {
			cache.water_mat = id
		}
	}
}

@(private="file")
get_or_load_texture :: proc(cache: ^F4_Cache, assets: ^host.Assets, path: string, srgb: bool) -> base.Asset_Id {
	if path == "" {return {}}
	if id, known := cache.tex_ids[path]; known {return id}

	id: base.Asset_Id
	if raw, rok := port.vfs_read(&cache.vfs, path, context.temp_allocator, max_dim = TEXTURE_MAX_DIM); rok {
		// Fast path: upload GPU-compressed BC1/BC5/BC7 mip chains directly (zero CPU decode / mipgen).
		if levels, w, h, fmt_dds, dds_srgb, mok := port.dds_extract_mips(raw, TEXTURE_MAX_DIM, context.temp_allocator); mok {
			direct_fmt: asset.Texture_Format
			can_direct := false
			#partial switch fmt_dds {
			case .BC1: direct_fmt = .BC1; can_direct = true
			case .BC3: direct_fmt = .BC3; can_direct = true
			case .BC5: direct_fmt = .BC5; can_direct = true
			case .BC7: direct_fmt = .BC7; can_direct = true
			case .RGBA8: direct_fmt = .RGBA8; can_direct = true
			}
			if can_direct {
				use_srgb := (srgb || dds_srgb) && direct_fmt != .BC5
				if made, gok := host.assets_texture_generate_mips(assets, levels, w, h, direct_fmt, use_srgb, path); gok {
					id = made
				}
			}
		}
		// Fallback for BC2/BC3/BC4/BGRA8: decode to compact RGBA8 so CPU mipgen stays negligible.
		if id == {} {
			if px, w, h, dds_srgb, dok := port.dds_decode_rgba8(raw, 128, context.temp_allocator); dok {
				if made, mok := host.assets_texture_generate(assets, px, w, h, srgb || dds_srgb, path); mok {
					id = made
				}
			}
		}
	}
	cache.tex_ids[strings.clone(path)] = id
	return id
}

@(private="file")
get_or_load_smooth_spec_texture :: proc(
	cache: ^F4_Cache,
	assets: ^host.Assets,
	path: string,
	smoothness: f32,
) -> base.Asset_Id {
	if path == "" {return {}}
	// Quantize smoothness to 10% buckets for cache sharing across materials
	sbucket := int(math.round(clamp(smoothness, 0.1, 1.0) * 10.0))
	mr_key := fmt.tprintf("mr%d:%s", sbucket, path)
	if id, known := cache.tex_ids[mr_key]; known {return id}

	id: base.Asset_Id
	if raw, rok := port.vfs_read(&cache.vfs, path, context.temp_allocator, max_dim = 128); rok {
		if px, w, h, _, dok := port.dds_decode_rgba8(raw, 128, context.temp_allocator); dok {
			sm := clamp(smoothness, 0.15, 1.0)
			// Fallout 4 _s.dds (BC5): R = specular mask, G = glossiness.
			// Convert to linear Mirai metallic_roughness (G = roughness, B = metallic) + specular (A = spec).
			for i := 0; i + 3 < len(px); i += 4 {
				spec := px[i + 0]
				gloss := f32(px[i + 1]) / 255.0
				rough := clamp(1.0 - gloss * sm, 0.14, 0.98)
				px[i + 0] = 255
				px[i + 1] = u8(rough * 255.0)
				px[i + 2] = 0
				px[i + 3] = spec
			}
			if made, mok := host.assets_texture_generate(assets, px, w, h, false, mr_key); mok {
				id = made
			}
		}
	}
	cache.tex_ids[strings.clone(mr_key)] = id
	return id
}

@(private="file")
get_or_load_greyscale_tinted_texture :: proc(
	cache: ^F4_Cache,
	assets: ^host.Assets,
	diff_path: string,
	lut_path: string,
	palette_scale: f32,
) -> base.Asset_Id {
	if diff_path == "" || lut_path == "" {return {}}
	v := clamp(palette_scale, 0.0, 1.0)
	vbucket := int(math.round(v * 20.0))
	pal_key := fmt.tprintf("pal%d:%s|%s", vbucket, diff_path, lut_path)
	if id, known := cache.tex_ids[pal_key]; known {return id}

	id: base.Asset_Id
	if raw_d, dok := port.vfs_read(&cache.vfs, diff_path, context.temp_allocator, max_dim = 256); dok {
		if raw_l, lok := port.vfs_read(&cache.vfs, lut_path, context.temp_allocator, max_dim = 256); lok {
			if px_d, wd, hd, _, dec_d := port.dds_decode_rgba8(raw_d, 256, context.temp_allocator); dec_d {
				if px_l, wl, hl, _, dec_l := port.dds_decode_rgba8(raw_l, 256, context.temp_allocator); dec_l && wl > 0 && hl > 0 {
					ly := clamp(int(v * f32(hl - 1)), 0, hl - 1)
					for i := 0; i + 3 < len(px_d); i += 4 {
						lum := f32(px_d[i + 0]) / 255.0
						lx := clamp(int(lum * f32(wl - 1)), 0, wl - 1)
						li := (ly * wl + lx) * 4
						px_d[i + 0] = px_l[li + 0]
						px_d[i + 1] = px_l[li + 1]
						px_d[i + 2] = px_l[li + 2]
					}
					if made, mok := host.assets_texture_generate(assets, px_d, wd, hd, true, pal_key); mok {
						id = made
					}
				}
			}
		}
	}
	cache.tex_ids[strings.clone(pal_key)] = id
	return id
}

@(private="package")
get_or_load_material :: proc(cache: ^F4_Cache, assets: ^host.Assets, shape: port.NIF_Shape) -> base.Asset_Id {
	key := shape.material_path
	if key == "" {key = shape.diffuse_tex}
	if key == "" {return cache.fallback_mat}
	if id, known := cache.mat_ids[key]; known {return id != {} ? id : cache.fallback_mat}

	info := asset.MATERIAL_DEFAULTS
	info.roughness = 0.8
	diff_path := shape.diffuse_tex
	nrm_path := shape.normal_tex
	smooth_path := shape.smooth_tex
	glow_path := shape.glow_tex
	alpha_test := shape.alpha_test
	alpha_blend := shape.alpha_blend
	alpha_ref := shape.alpha_ref
	two_sided := shape.two_sided
	bgsm_smoothness := f32(0.85)
	bgsm_spec_mult := f32(0.75)
	bgsm_use_palette := false
	bgsm_palette_tex := ""
	bgsm_palette_scale := f32(0.5)

	is_glass := strings.contains(key, "glass") || strings.contains(key, "window")
	is_lamp := strings.contains(key, "light") || strings.contains(key, "lamp") || strings.contains(key, "bulb")
	is_bgem := false

	if shape.material_path != "" {
		if raw, rok := port.vfs_read(&cache.vfs, shape.material_path, context.temp_allocator); rok {
			if m, mok := port.material_parse(raw, context.temp_allocator); mok {
				is_bgem = m.kind == .BGEM
				if m.diffuse_tex != "" {diff_path = m.diffuse_tex}
				if m.normal_tex != "" {nrm_path = m.normal_tex}
				if m.smooth_spec_tex != "" {smooth_path = m.smooth_spec_tex}
				if m.glow_tex != "" {glow_path = m.glow_tex}
				alpha_test = alpha_test || m.alpha_test
				alpha_blend = alpha_blend || m.alpha_blend
				if m.alpha_test_ref > 0 {alpha_ref = m.alpha_test_ref}
				two_sided = two_sided || m.two_sided
				info.base_color = m.base_color
				bgsm_smoothness = m.smoothness
				bgsm_spec_mult = m.specular_mult
				bgsm_use_palette = m.grayscale_to_palette_color && m.greyscale_tex != ""
				bgsm_palette_tex = m.greyscale_tex
				bgsm_palette_scale = m.grayscale_to_palette_scale
				// Fallback scalar roughness when _s.dds is absent
				info.roughness = clamp(1.0 - m.smoothness * 0.55, 0.42, 0.96)
				info.specular_color = m.specular_color
				info.specular_factor = clamp(m.specular_mult * 0.65, 0.0, 0.85)
				if m.alpha > 0 && m.alpha < 1 {info.opacity = m.alpha}
				if m.emissive && m.emissive_mult > 0 {
					ec := m.emissive_color
					if is_lamp && ec.x > 0.9 && ec.y > 0.9 && ec.z > 0.9 {
						ec = {1.0, 0.90, 0.64} // warm industrial bulb glow matching Fallout 4 catwalk lamps
					}
					// Mirai emission is in physical nits; scale FO4 emissive_mult so lamps visibly glow at dusk (EV100 ~11.5)
					info.emission = ec * clamp(m.emissive_mult * 450.0, 300.0, 1800.0)
				}
			}
		}
	}

	diff_tid: base.Asset_Id
	if bgsm_use_palette && diff_path != "" {
		diff_tid = get_or_load_greyscale_tinted_texture(cache, assets, diff_path, bgsm_palette_tex, bgsm_palette_scale)
	}
	if diff_tid == {} {
		diff_tid = get_or_load_texture(cache, assets, diff_path, true)
	}
	if diff_tid != {} {
		info.maps.base_color.texture = diff_tid
	} else {
		// Avoid blinding white untextured surfaces when a diffuse map is absent.
		info.base_color = is_glass ? [3]f32{0.35, 0.42, 0.46} : [3]f32{0.26, 0.25, 0.24}
	}
	if nid := get_or_load_texture(cache, assets, nrm_path, false); nid != {} {
		info.maps.normal.texture = nid
	}
	if !is_glass {
		if mrid := get_or_load_smooth_spec_texture(cache, assets, smooth_path, bgsm_smoothness); mrid != {} {
			info.maps.metallic_roughness.texture = mrid
			info.maps.specular.texture = mrid
			info.roughness = 1.0
			info.metallic = 0.0
			info.specular_factor = clamp(bgsm_spec_mult, 0.0, 1.0)
		}
	}
	if gid := get_or_load_texture(cache, assets, glow_path, true); gid != {} {
		info.maps.emission.texture = gid
	}

	info.two_sided = two_sided
	if is_glass && (alpha_blend || is_bgem || info.opacity < 0.99) {
		info.alpha_mode = .Blend
		info.opacity = clamp(info.opacity < 0.99 ? info.opacity : 0.38, 0.18, 0.62)
		info.roughness = min(info.roughness, 0.14)
		info.specular_factor = 1.0
		info.ior = 1.5
		info.two_sided = true
	} else if alpha_test {
		info.alpha_mode = .Mask
		info.alpha_cutoff = alpha_ref > 0 ? f32(alpha_ref) / 255.0 : 0.5
	} else if alpha_blend {
		info.alpha_mode = .Blend
	}

	id := cache.fallback_mat
	if made, ok := host.assets_material_generate(assets, info); ok {
		id = made
	}
	cache.mat_ids[strings.clone(key)] = id
	return id
}

@(private="file")
resolve_material_swap :: proc(cache: ^F4_Cache, mswp_id: u32) -> []port.Material_Swap_Entry {
	if mswp_id == 0 {return nil}
	if cached, ok := cache.mswp_cache[mswp_id]; ok {return cached}
	ents: []port.Material_Swap_Entry
	if rec, rok := port.esm_find_by_id(&cache.esm, mswp_id); rok && rec.kind == port.TAG_MSWP {
		scratch := make([dynamic]u8, 0, 1024, context.temp_allocator)
		if decoded, dok := port.esm_decode_mswp(&cache.esm, rec, &scratch); dok {
			ents = decoded
		}
	}
	cache.mswp_cache[mswp_id] = ents
	return ents
}

@(private="package")
get_or_load_nif_mesh :: proc(
	cache: ^F4_Cache,
	assets: ^host.Assets,
	model_path: string,
	budget_left: ^int,
	mswp_id: u32 = 0,
	allow_collider: bool = true,
) -> (id: base.Asset_Id, ready: bool) {
	norm := port.normalize_path(model_path, context.temp_allocator)
	if !strings.has_prefix(norm, "meshes/") {
		norm = fmt.tprintf("meshes/%s", norm)
	}
	cache_key := mswp_id != 0 ? fmt.tprintf("%s#mswp:%08x", norm, mswp_id) : norm
	if existing, known := cache.mesh_ids[cache_key]; known {
		return existing, true
	}
	if budget_left^ <= 0 {return {}, false}
	budget_left^ -= 1

	raw, rok := port.vfs_read(&cache.vfs, norm, context.temp_allocator)
	if !rok {
		cache.mesh_ids[strings.clone(cache_key)] = {}
		return {}, true
	}

	mdl, mok := port.nif_parse(raw, context.temp_allocator)
	if !mok || len(mdl.shapes) == 0 {
		cache.mesh_ids[strings.clone(cache_key)] = {}
		return {}, true
	}

	swaps := resolve_material_swap(cache, mswp_id)

	// Merge shapes into a single multi-slot Mirai geom.Mesh (capped at MESH_MAX_SLOTS).
	total_v, total_i := 0, 0
	for s in mdl.shapes {
		total_v += len(s.positions)
		total_i += len(s.indices)
	}
	if total_v == 0 || total_i < 3 {
		cache.mesh_ids[strings.clone(cache_key)] = {}
		return {}, true
	}

	pos := make([]mg.Vec3, total_v, context.temp_allocator)
	nrm := make([]mg.Vec3, total_v, context.temp_allocator)
	uvs := make([]mg.Vec2, total_v, context.temp_allocator)
	idx := make([dynamic]u32, 0, total_i, context.temp_allocator)
	tri_mats := make([dynamic]u32, 0, total_i / 3, context.temp_allocator)

	slot_mats := make([dynamic]base.Asset_Id, 0, min(len(mdl.shapes), asset.MESH_MAX_SLOTS), context.temp_allocator)
	v_off := 0
	for s in mdl.shapes {
		eff_shape := s
		if len(swaps) > 0 && eff_shape.material_path != "" {
			for sw in swaps {
				if eff_shape.material_path == sw.original_path || strings.has_suffix(eff_shape.material_path, sw.original_path) {
					eff_shape.material_path = sw.replacement_path
					break
				}
			}
		}
		slot := u32(0)
		if len(slot_mats) < asset.MESH_MAX_SLOTS {
			slot = u32(len(slot_mats))
			append(&slot_mats, get_or_load_material(cache, assets, eff_shape))
		} else {
			slot = u32(asset.MESH_MAX_SLOTS - 1)
		}

		for v, vi in s.positions {
			pos[v_off + vi] = fo4_to_mirai_vec(v) * FO4_TO_METERS
			nrm[v_off + vi] = fo4_to_mirai_vec(s.normals[vi])
			uvs[v_off + vi] = s.uvs[vi]
		}
		for t := 0; t + 2 < len(s.indices); t += 3 {
			a := s.indices[t + 0] + u32(v_off)
			b := s.indices[t + 1] + u32(v_off)
			c := s.indices[t + 2] + u32(v_off)
			if a == b || b == c || a == c {continue}
			e1 := pos[b] - pos[a]
			e2 := pos[c] - pos[a]
			if linalg.length2(linalg.cross(e1, e2)) < 1e-10 {continue}
			append(&idx, a, b, c)
			append(&tri_mats, slot)
		}
		v_off += len(s.positions)
	}
	if len(idx) < 3 {
		cache.mesh_ids[strings.clone(cache_key)] = {}
		return {}, true
	}

	m := mg.Mesh{
		positions = pos,
		normals   = nrm,
		uvs       = uvs,
		indices   = idx[:],
		materials = tri_mats[:],
	}
	collide := allow_collider && wants_mesh_collider(norm) && cache.colliders_built < MAX_MESH_COLLIDERS
	opts := host.Mesh_Generate_Options{
		no_lods   = true,
		collision = collide,
		label     = cache_key,
	}
	made, ok := host.assets_mesh_generate(assets, m, slot_mats[:], nil, opts)
	if ok {
		cache.meshes_built += 1
	} else {
		made = {}
	}
	cache.mesh_ids[strings.clone(cache_key)] = made
	return made, true
}

@(private="file")
get_or_load_land_material :: proc(
	cache: ^F4_Cache,
	assets: ^host.Assets,
	ltex_id: u32,
	scratch: ^[dynamic]u8,
) -> base.Asset_Id {
	if ltex_id == 0 {return cache.terrain_mat}
	key := fmt.tprintf("ltex:%08x", ltex_id)
	if id, known := cache.mat_ids[key]; known {return id != {} ? id : cache.terrain_mat}

	id := cache.terrain_mat
	if paths, ok := port.esm_resolve_ltex_textures(&cache.esm, ltex_id, scratch, context.temp_allocator); ok {
		info := asset.MATERIAL_DEFAULTS
		info.base_color = {0.72, 0.70, 0.66}
		info.roughness = 0.94
		info.specular_factor = 0.18
		if tid := get_or_load_texture(cache, assets, paths.diffuse, true); tid != {} {
			info.maps.base_color.texture = tid
		}
		if nid := get_or_load_texture(cache, assets, paths.normal, false); nid != {} {
			info.maps.normal.texture = nid
		}
		if mrid := get_or_load_smooth_spec_texture(cache, assets, paths.smooth, 0.35); mrid != {} {
			info.maps.metallic_roughness.texture = mrid
			info.maps.specular.texture = mrid
			info.roughness = 1.0
		}
		if made, mok := host.assets_material_generate(assets, info); mok {
			id = made
		}
	}
	cache.mat_ids[strings.clone(key)] = id
	return id
}

@(private="file")
build_land_chunk :: proc(
	cache: ^F4_Cache,
	assets: ^host.Assets,
	commands: core.Commands,
	land: port.Land_Info,
) {
	cidx, has_cell := cache.esm.cell_by_id[land.cell_id]
	if !has_cell {return}
	cell := cache.esm.cells[cidx]

	scratch := make([dynamic]u8, 0, 65536, context.temp_allocator)
	full, ok_full := port.esm_decode_land_full(&cache.esm, land, &scratch, context.temp_allocator)
	if !ok_full || !full.has_heights {return}

	N :: port.LAND_GRID_SIZE
	pos := make([]mg.Vec3, N * N, context.temp_allocator)
	nrm := make([]mg.Vec3, N * N, context.temp_allocator)
	uvs := make([]mg.Vec2, N * N, context.temp_allocator)
	cols := make([]mg.Vec4, N * N, context.temp_allocator)

	base_x := f32(cell.grid_x) * FO4_CELL_UNITS
	base_y := f32(cell.grid_y) * FO4_CELL_UNITS
	min_land_z := f32(1e9)

	for gy in 0 ..< N {
		for gx in 0 ..< N {
			vi := gy * N + gx
			fx := base_x + f32(gx) * FO4_LAND_STEP_UNITS
			fy := base_y + f32(gy) * FO4_LAND_STEP_UNITS
			fz := full.heights[vi]
			if fz < min_land_z {min_land_z = fz}
			pos[vi] = fo4_to_mirai_pos({fx, fy, fz}, cache.origin_fo4)
			uvs[vi] = {f32(gx) * 0.5, f32(gy) * 0.5} // 16 tiles per 32-quad cell
			if full.has_normals {
				vn := fo4_to_mirai_vec(full.normals[vi])
				nl := linalg.length(vn)
				nrm[vi] = nl > 1e-4 ? vn / nl : mg.Vec3{0, 1, 0}
			}
			if full.has_colors {
				cr := f32(full.colors[vi].x) / 255.0
				cg := f32(full.colors[vi].y) / 255.0
				cb := f32(full.colors[vi].z) / 255.0
				cols[vi] = {cr * cr, cg * cg, cb * cb, 1.0}
			} else {
				cols[vi] = {1, 1, 1, 1}
			}
		}
	}

	// Build multi-layer ATXT/BTXT material palette (up to 16 distinct LTEX materials per cell)
	MAX_LAND_SLOTS :: 16
	palette_ids: [MAX_LAND_SLOTS]u32
	slots: [MAX_LAND_SLOTS]base.Asset_Id
	num_slots := 0
	find_or_add_slot :: proc(
		cache: ^F4_Cache, assets: ^host.Assets, scratch: ^[dynamic]u8,
		palette_ids: ^[MAX_LAND_SLOTS]u32, slots: ^[MAX_LAND_SLOTS]base.Asset_Id, num_slots: ^int, ltex_id: u32,
	) -> u32 {
		for s in 0 ..< num_slots^ {
			if palette_ids[s] == ltex_id {return u32(s)}
		}
		if num_slots^ < MAX_LAND_SLOTS {
			s := num_slots^
			palette_ids[s] = ltex_id
			slots[s] = get_or_load_land_material(cache, assets, ltex_id, scratch)
			num_slots^ += 1
			return u32(s)
		}
		return 0
	}

	base_slot: [4]u32
	for q in 0 ..< 4 {
		base_slot[q] = find_or_add_slot(cache, assets, &scratch, &palette_ids, &slots, &num_slots, full.base_textures[q])
	}
	layer_slots := make([]u32, len(full.alpha_layers), context.temp_allocator)
	for layer, li in full.alpha_layers {
		if layer.texture_id != 0 {
			layer_slots[li] = find_or_add_slot(cache, assets, &scratch, &palette_ids, &slots, &num_slots, layer.texture_id)
		}
	}

	num_quads := (N - 1) * (N - 1)
	idx := make([]u32, num_quads * 6, context.temp_allocator)
	tri_mats := make([]u32, num_quads * 2, context.temp_allocator)
	k := 0
	tk := 0
	for gy in 0 ..< N - 1 {
		for gx in 0 ..< N - 1 {
			i00 := u32(gy * N + gx)
			i10 := u32(gy * N + gx + 1)
			i01 := u32((gy + 1) * N + gx)
			i11 := u32((gy + 1) * N + gx + 1)
			idx[k+0], idx[k+1], idx[k+2] = i00, i10, i11
			idx[k+3], idx[k+4], idx[k+5] = i00, i11, i01
			k += 6

			q := (gy >= 16 ? 2 : 0) + (gx >= 16 ? 1 : 0)
			lx := gx - ((q & 1) * 16)
			ly := gy - ((q >> 1) * 16)
			p00 := ly * 17 + lx
			p10 := ly * 17 + lx + 1
			p01 := (ly + 1) * 17 + lx
			p11 := (ly + 1) * 17 + lx + 1

			// Evaluate per-quad ATXT/VTXT alpha layers over the BTXT base texture
			chosen_slot := base_slot[q]
			best_op := f32(0.42)
			for layer, li in full.alpha_layers {
				if int(layer.quadrant) != q || layer.texture_id == 0 {continue}
				op := 0.25 * (layer.opacity[p00] + layer.opacity[p10] + layer.opacity[p01] + layer.opacity[p11])
				if op >= best_op {
					best_op = op
					chosen_slot = layer_slots[li]
				}
			}
			tri_mats[tk+0] = chosen_slot
			tri_mats[tk+1] = chosen_slot
			tk += 2
		}
	}

	if !full.has_normals {
		mg.mesh_compute_normals(pos, idx, nrm)
	}

	m := mg.Mesh{
		positions = pos,
		normals   = nrm,
		uvs       = uvs,
		colors    = cols,
		indices   = idx,
		materials = tri_mats,
	}
	opts := host.Mesh_Generate_Options{
		no_lods   = true,
		collision = true,
		label     = fmt.tprintf("land_%d_%d", cell.grid_x, cell.grid_y),
	}
	mesh_id, ok := host.assets_mesh_generate(assets, m, slots[:num_slots], nil, opts)
	if !ok {return}

	e := core.commands_create(commands)
	core.commands_add(commands, e, core.Transient{})
	core.commands_add(commands, e, core.Transform{
		position = {0, 0, 0},
		rotation = transmute(mm.Quat)[4]f32{0, 0, 0, 1},
		scale    = {1, 1, 1},
	})
	core.commands_add(commands, e, render.Mesh_Renderer{
		mesh    = mesh_id,
		shape   = .None,
		shadows = true,
	})
	core.commands_add(commands, e, phys.collider_mesh())
	track_cell_entity(cache, cell.form_id, e)
	cache.lands_built += 1

	// Spawn water plane for cells whose terrain dips below CELL XCLW / WRLD DNAM water height
	if cache.water_mat != {} {
		if water_z, has_w := port.esm_get_cell_water_height(&cache.esm, cell.form_id, &scratch); has_w && min_land_z < water_z {
			if cell.form_id == cache.current_cell_id || !cache.has_water_level {
				cache.water_height_mirai = (water_z - cache.origin_fo4.z) * FO4_TO_METERS
				cache.has_water_level = true
			}
			wpos := [4]mg.Vec3{
				fo4_to_mirai_pos({base_x, base_y, water_z}, cache.origin_fo4),
				fo4_to_mirai_pos({base_x + FO4_CELL_UNITS, base_y, water_z}, cache.origin_fo4),
				fo4_to_mirai_pos({base_x + FO4_CELL_UNITS, base_y + FO4_CELL_UNITS, water_z}, cache.origin_fo4),
				fo4_to_mirai_pos({base_x, base_y + FO4_CELL_UNITS, water_z}, cache.origin_fo4),
			}
			wnrm := [4]mg.Vec3{{0, 1, 0}, {0, 1, 0}, {0, 1, 0}, {0, 1, 0}}
			wuv := [4]mg.Vec2{{0, 0}, {8, 0}, {8, 8}, {0, 8}}
			widx := [6]u32{0, 1, 2, 0, 2, 3}
			wm := mg.Mesh{positions = wpos[:], normals = wnrm[:], uvs = wuv[:], indices = widx[:]}
			wmats := [1]base.Asset_Id{cache.water_mat}
			wopts := host.Mesh_Generate_Options{no_lods = true, collision = false, label = fmt.tprintf("water_%d_%d", cell.grid_x, cell.grid_y)}
			if wmid, wok := host.assets_mesh_generate(assets, wm, wmats[:], nil, wopts); wok {
				we := core.commands_create(commands)
				core.commands_add(commands, we, core.Transient{})
				core.commands_add(commands, we, core.Transform{
					position = {0, 0, 0},
					rotation = transmute(mm.Quat)[4]f32{0, 0, 0, 1},
					scale    = {1, 1, 1},
				})
				core.commands_add(commands, we, render.Mesh_Renderer{
					mesh    = wmid,
					shape   = .None,
					shadows = false,
				})
				track_cell_entity(cache, cell.form_id, we)
			}
		}
	}
}

@(private="file")
select_initial_world :: proc(
	cache: ^F4_Cache,
	targets: ^core.Table(F4_Cell_Target, .Read),
) {
	desired := "sanctuaryext"
	radius := i32(1)
	if targets != nil && core.count(targets) > 0 {
		t := core.at(targets, 0)
		if name := base.text_get(t.cell_edid[:]); name != "" {
			desired = strings.to_lower(name, context.temp_allocator)
		}
		if t.radius > 0 {radius = min(t.radius, 2)}
	}

	target_cell: port.Cell_Info
	found := false
	if cache.target_cell_override != 0 {
		if cidx, cok := cache.esm.cell_by_id[cache.target_cell_override]; cok {
			target_cell = cache.esm.cells[cidx]
			found = true
		}
	}
	if !found && cache.has_pos_override {
		px_gx := i32(math.floor(cache.target_pos_override.x / FO4_CELL_UNITS))
		py_gy := i32(math.floor(cache.target_pos_override.y / FO4_CELL_UNITS))
		for c in cache.esm.cells {
			if c.is_interior {continue}
			if (cache.world_id == 0 || c.world_id == cache.world_id) && c.grid_x == px_gx && c.grid_y == py_gy {
				target_cell = c
				found = true
				break
			}
		}
	}
	if !found && cache.has_fos && cache.fos.has_player_loc {
		// Derive exact exterior cell grid from saved player_pos (handles cell-boundary saves accurately)
		px_gx := i32(math.floor(cache.fos.player_pos.x / FO4_CELL_UNITS))
		py_gy := i32(math.floor(cache.fos.player_pos.y / FO4_CELL_UNITS))
		for c in cache.esm.cells {
			if c.is_interior {continue}
			if (cache.fos.worldspace_id == 0 || c.world_id == cache.fos.worldspace_id) &&
				c.grid_x == px_gx && c.grid_y == py_gy {
				target_cell = c
				found = true
				break
			}
		}
		if !found {
			for c in cache.esm.cells {
				if c.is_interior {continue}
				if (cache.fos.worldspace_id == 0 || c.world_id == cache.fos.worldspace_id) &&
					c.grid_x == cache.fos.cell_grid_x && c.grid_y == cache.fos.cell_grid_y {
					target_cell = c
					found = true
					break
				}
			}
		}
	}
	if !found {
		if rec, ok := port.esm_find_by_edid(&cache.esm, desired); ok && rec.kind == port.TAG_CELL {
			if cidx, cok := cache.esm.cell_by_id[rec.form_id]; cok {
				target_cell = cache.esm.cells[cidx]
				found = true
			}
		}
	}
	if !found {
		// Fallback to first exterior cell with refs
		for c in cache.esm.cells {
			if !c.is_interior && c.ref_count > 20 {
				target_cell = c
				found = true
				break
			}
		}
	}
	if !found && len(cache.esm.cells) > 0 {
		target_cell = cache.esm.cells[0]
		found = true
	}
	if !found {return}

	cache.world_id = target_cell.world_id
	cache.current_cell_id = target_cell.form_id
	cache.in_interior = target_cell.is_interior
	cache.stream_radius = radius
	cache.persistent_cell_id = 0
	cache.center_gx = target_cell.grid_x
	cache.center_gy = target_cell.grid_y
	cache.current_cell_light = {}

	// Initialize live GameHour and weather cycle list once
	if !cache.game_hour_init {
		cache.game_hour_init = true
		cache.game_hour = (cache.has_fos && cache.fos.has_game_hour) ? math.mod(cache.fos.game_hour, 24.0) : f32(14.0)
		if cache.game_hour < 0 {cache.game_hour += 24.0}
		if cache.has_fos && cache.fos.weather_id != 0 {
			cache.active_weather_id = cache.fos.weather_id
		}
	}
	if len(cache.weather_ids) == 0 {
		for rec in cache.esm.records {
			if rec.kind != port.TAG_WTHR || rec.edid == "" {continue}
			low := strings.to_lower(rec.edid, context.temp_allocator)
			if low == "commonwealthclear" || low == "commonwealthovercast" || low == "commonwealthrain" || low == "commonwealthradstorm" {
				append(&cache.weather_ids, rec.form_id)
			}
		}
	}

	// Floating origin at center of target cell (or teleport / saved position)
	if target_cell.is_interior {
		cache.origin_fo4 = cache.has_pos_override ? cache.target_pos_override : [3]f32{0, 0, 0}
		append(&cache.active_cells, target_cell.form_id)
		if crec, crok := port.esm_find_by_id(&cache.esm, target_cell.form_id); crok {
			lscratch := make([dynamic]u8, 0, 1024, context.temp_allocator)
			if cl, clok := port.esm_decode_cell_lighting(&cache.esm, crec, &lscratch); clok {
				cache.current_cell_light = cl
			}
		}
	} else {
		cache.origin_fo4 = {
			(f32(target_cell.grid_x) + 0.5) * FO4_CELL_UNITS,
			(f32(target_cell.grid_y) + 0.5) * FO4_CELL_UNITS,
			0,
		}
		// Also include the worldspace persistent cell (first exterior cell of the worldspace)
		// so persistent doors, structures, and landmarks near the player spawn.
		added_persistent := false
		for c in cache.esm.cells {
			if c.is_interior || c.world_id != cache.world_id {continue}
			if !added_persistent {
				added_persistent = true
				cache.persistent_cell_id = c.form_id
				if abs(c.grid_x - cache.center_gx) > radius || abs(c.grid_y - cache.center_gy) > radius {
					append(&cache.active_cells, c.form_id)
				}
			}
			if abs(c.grid_x - cache.center_gx) <= radius && abs(c.grid_y - cache.center_gy) <= radius {
				append(&cache.active_cells, c.form_id)
			}
		}
	}

	// Build active cell set and materialize deferred CELL child GRUPs on demand
	active_set := make(map[u32]bool, len(cache.active_cells) * 2, context.temp_allocator)
	clear(&cache.active_cell_set)
	clear(&cache.loaded_land_cells)
	for cid in cache.active_cells {
		active_set[cid] = true
		cache.active_cell_set[cid] = true
		port.esm_materialize_cell(&cache.esm, cid)
	}

	// Seal LAND-to-LOD seam: also materialize & queue LAND for any exterior cells covered by
	// skipped level-4 LOD blocks so detailed terrain meets the level-4 .btr ring with zero gaps.
	land_set := make(map[u32]bool, len(cache.active_cells) * 4, context.temp_allocator)
	for cid in cache.active_cells {land_set[cid] = true}
	if !target_cell.is_interior {
		align_floor_l :: proc(v, step: i32) -> i32 {
			r := v % step
			if r < 0 {r += step}
			return v - r
		}
		min_ax := cache.center_gx - radius
		max_ax := cache.center_gx + radius
		min_ay := cache.center_gy - radius
		max_ay := cache.center_gy + radius
		sx0 := align_floor_l(min_ax, 4)
		sx1 := align_floor_l(max_ax, 4) + 3
		sy0 := align_floor_l(min_ay, 4)
		sy1 := align_floor_l(max_ay, 4) + 3
		for c in cache.esm.cells {
			if c.is_interior || c.world_id != cache.world_id {continue}
			if c.grid_x >= sx0 && c.grid_x <= sx1 && c.grid_y >= sy0 && c.grid_y <= sy1 {
				if c.form_id not_in land_set {
					land_set[c.form_id] = true
					port.esm_materialize_cell(&cache.esm, c.form_id)
				}
			}
		}
	}

	// Queue LAND chunks for active + seam cells (sorted closest-first so ground under feet builds immediately)
	Land_Dist :: struct {
		idx: u32,
		d2:  f32,
	}
	land_dists := make([dynamic]Land_Dist, 0, 64, context.temp_allocator)
	origin_z_sum := f32(0)
	origin_z_cnt := 0
	scratch := make([dynamic]u8, 0, 65536, context.temp_allocator)
	heights: [port.LAND_GRID_SIZE * port.LAND_GRID_SIZE]f32
	for land, li in cache.esm.lands {
		if land.cell_id not_in land_set {continue}
		d2 := f32(9999.0)
		if ci, cok := cache.esm.cell_by_id[land.cell_id]; cok {
			c := cache.esm.cells[ci]
			dx := f32(c.grid_x - cache.center_gx)
			dy := f32(c.grid_y - cache.center_gy)
			d2 = dx * dx + dy * dy
		}
		append(&land_dists, Land_Dist{idx = u32(li), d2 = d2})
		if land.cell_id == target_cell.form_id {
			if port.esm_decode_land_heights(&cache.esm, land, &heights, &scratch) {
				mid := (port.LAND_GRID_SIZE / 2) * port.LAND_GRID_SIZE + (port.LAND_GRID_SIZE / 2)
				origin_z_sum += heights[mid]
				origin_z_cnt += 1
			}
		}
	}
	// Sort descending so pop() builds the closest LAND chunks first (under the player's feet).
	slice.sort_by(land_dists[:], proc(a, b: Land_Dist) -> bool {return a.d2 > b.d2})
	for ld in land_dists {
		append(&cache.pending_lands, ld.idx)
		cache.loaded_land_cells[cache.esm.lands[ld.idx].cell_id] = true
	}
	if origin_z_cnt > 0 {
		cache.origin_fo4.z = origin_z_sum / f32(origin_z_cnt)
	}
	if cache.has_pos_override {
		cache.origin_fo4 = cache.target_pos_override
	} else if cache.has_fos && cache.fos.has_player_loc {
		cache.origin_fo4 = cache.fos.player_pos
	}

	// Apply .fos ChangeForms: index REFRs whose saved flags mark them disabled/deleted
	clear(&cache.fos_disabled_refs)
	if cache.has_fos && len(cache.fos.change_forms) > 0 {
		for cf in cache.fos.change_forms {
			// form_type 0 = REFR; change_flags bit 0 (0x1) = CHANGE_FORM_FLAGS
			if cf.form_type == 0 && (cf.change_flags & 0x0000_0001) != 0 && cf.ref_id != 0 {
				// Record change-tracked refs; if bit 25 (0x0200_0000 = disabled state changed) is set, mark disabled
				if (cf.change_flags & 0x0200_0000) != 0 {
					cache.fos_disabled_refs[cf.ref_id] = true
				}
			}
		}
	}

	// Queue distant LOD terrain (.btr) & object (.bto) blocks outside the active cell square
	if !target_cell.is_interior {
		ws_name := "commonwealth"
		if wrec, wok := port.esm_find_by_id(&cache.esm, cache.world_id); wok && wrec.edid != "" {
			ws_name = strings.to_lower(wrec.edid, context.temp_allocator)
		}
		align_floor :: proc(v, step: i32) -> i32 {
			r := v % step
			if r < 0 {r += step}
			return v - r
		}
		min_ax := cache.center_gx - radius
		max_ax := cache.center_gx + radius
		min_ay := cache.center_gy - radius
		max_ay := cache.center_gy + radius

		// Level-4 ring: [-16..+16] cells around center (4x4 cell blocks)
		c4x := align_floor(cache.center_gx, 4)
		c4y := align_floor(cache.center_gy, 4)
		for by := c4y - 16; by <= c4y + 12; by += 4 {
			for bx := c4x - 16; bx <= c4x + 12; bx += 4 {
				// Skip blocks overlapping active detailed cells to prevent Z-fighting
				overlaps := !(bx + 3 < min_ax || bx > max_ax || by + 3 < min_ay || by > max_ay)
				if overlaps {continue}
				base_fo4 := [3]f32{f32(bx) * FO4_CELL_UNITS, f32(by) * FO4_CELL_UNITS, 0}
				btr := fmt.tprintf("meshes/terrain/%s/%s.4.%d.%d.btr", ws_name, ws_name, bx, by)
				if port.vfs_exists(&cache.vfs, btr) {
					append(&cache.pending_lods, F4_LOD_Request{path = strings.clone(btr), base_fo4 = base_fo4, is_terrain = true})
				}
				bto := fmt.tprintf("meshes/terrain/%s/objects/%s.4.%d.%d.bto", ws_name, ws_name, bx, by)
				if port.vfs_exists(&cache.vfs, bto) {
					append(&cache.pending_lods, F4_LOD_Request{path = strings.clone(bto), base_fo4 = base_fo4, is_terrain = false})
				}
			}
		}
		// Level-8 outer horizon ring: [-32..+32] excluding the level-4 covered area
		c8x := align_floor(cache.center_gx, 8)
		c8y := align_floor(cache.center_gy, 8)
		for by := c8y - 32; by <= c8y + 24; by += 8 {
			for bx := c8x - 32; bx <= c8x + 24; bx += 8 {
				inside_l4 := (bx >= c4x - 16 && bx + 7 <= c4x + 15 && by >= c4y - 16 && by + 7 <= c4y + 15)
				if inside_l4 {continue}
				base_fo4 := [3]f32{f32(bx) * FO4_CELL_UNITS, f32(by) * FO4_CELL_UNITS, 0}
				btr := fmt.tprintf("meshes/terrain/%s/%s.8.%d.%d.btr", ws_name, ws_name, bx, by)
				if port.vfs_exists(&cache.vfs, btr) {
					append(&cache.pending_lods, F4_LOD_Request{path = strings.clone(btr), base_fo4 = base_fo4, is_terrain = true})
				}
				bto := fmt.tprintf("meshes/terrain/%s/objects/%s.8.%d.%d.bto", ws_name, ws_name, bx, by)
				if port.vfs_exists(&cache.vfs, bto) {
					append(&cache.pending_lods, F4_LOD_Request{path = strings.clone(bto), base_fo4 = base_fo4, is_terrain = false})
				}
			}
		}
	}

	// Queue static REFRs and nearby ACHR NPCs in active cells
	Ref_Dist :: struct {idx: u32, d2: f32}
	ref_dists := make([dynamic]Ref_Dist, 0, 1024, context.temp_allocator)
	for r, ri in cache.esm.refs {
		if r.cell_id not_in active_set {continue}
		if (r.flags & (port.RECORD_FLAG_DELETED | port.RECORD_FLAG_DISABLED)) != 0 {continue}
		if cache.fos_disabled_refs[r.form_id] {continue}
		if r.enable_parent != 0 {
			if ep, epok := port.esm_find_by_id(&cache.esm, r.enable_parent); epok {
				parent_disabled := (ep.flags & port.RECORD_FLAG_DISABLED) != 0
				if (!r.enable_opposite && parent_disabled) || (r.enable_opposite && !parent_disabled) {
					continue
				}
			}
		}
		if r.is_actor {
			if len(cache.pending_actors) < NPC_MAX_ACTIVE * 2 {
				append(&cache.pending_actors, u32(ri))
			}
			continue
		}
		base_rec, bok := port.esm_find_by_id(&cache.esm, r.base_id)
		if !bok || (base_rec.model_path == "" && base_rec.kind != port.TAG_LIGH) {continue}
		if base_rec.kind != port.TAG_LIGH {
			low_mp := port.normalize_path(base_rec.model_path, context.temp_allocator)
			if strings.contains(low_mp, "/markers/") || strings.contains(low_mp, "/effects/") || strings.contains(low_mp, "marker") {
				continue
			}
		}
		dx := r.pos.x - cache.origin_fo4.x
		dy := r.pos.y - cache.origin_fo4.y
		dz := r.pos.z - cache.origin_fo4.z
		d2 := dx*dx + dy*dy + dz*dz
		// Skip distant persistent-cell refs outside the 3x3 exterior streaming radius (~107 m)
		if d2 > 7500.0 * 7500.0 {continue}
		// Skip tiny non-structural clutter beyond ~37 m so streaming completes rapidly without CPU stalls
		if d2 > CLUTTER_MAX_DIST_SQ && base_rec.kind != port.TAG_LIGH && is_distant_clutter(base_rec.model_path) {continue}
		append(&ref_dists, Ref_Dist{idx = u32(ri), d2 = d2})
	}
	// Sort ascending first to keep the closest MAX_INITIAL_REFS, then reverse so backward scan spawns closest first
	slice.sort_by(ref_dists[:], proc(a, b: Ref_Dist) -> bool {return a.d2 < b.d2})
	keep := min(len(ref_dists), MAX_INITIAL_REFS)
	reserve(&cache.pending_refs, keep)
	for k := keep - 1; k >= 0; k -= 1 {
		append(&cache.pending_refs, ref_dists[k].idx)
	}
}

@(private="file")
compute_env_rig :: proc(cache: ^F4_Cache, log_wthr: bool) -> (sun_rot: mm.Quat, sun_cfg: render.Sun, sky_cfg: render.Sky, view_vol: render.View_Volume) {
	sun_cfg = render.SUN_DEFAULT
	sky_cfg = render.SKY_DEFAULT
	view_vol = render.VIEW_VOLUME_DEFAULT
	view_vol.display = .AgX
	view_vol.exposure.mode = .Auto
	view_vol.exposure.compensation = -0.35
	view_vol.exposure.min_ev100 = -2.0
	view_vol.exposure.max_ev100 = 14.0
	view_vol.exposure.adaptation = 2.5

	if cache.in_interior {
		// Interior XCLL lighting: disable outdoor sun disc & atmosphere; let ESM LIGH point lights + XCLL ambient lead
		cl := cache.current_cell_light
		amb := cl.has_lighting ? cl.ambient_color : [3]f32{0.18, 0.20, 0.22}
		fog := cl.has_lighting ? cl.fog_color : [3]f32{0.06, 0.07, 0.08}
		sun_cfg.color = cl.has_lighting && linalg.length2(cl.directional_color) > 0.01 ? cl.directional_color : [3]f32{0.85, 0.88, 0.92}
		sun_cfg.illuminance = 180.0
		sun_cfg.indirect = 0.65
		sun_cfg.disc = false
		sky_cfg.atmosphere = false
		sky_cfg.use_background = true
		sky_cfg.tint = amb
		sky_cfg.background = {clamp(fog.x * 255.0, 4, 255), clamp(fog.y * 255.0, 4, 255), clamp(fog.z * 255.0, 4, 255)}
		view_vol.sky_scale = 0.18
		view_vol.exposure.compensation = 0.45
		q := linalg.quaternion_angle_axis_f32(0.4, {0, 1, 0}) * linalg.quaternion_angle_axis_f32(-1.1, {1, 0, 0})
		sun_rot.x, sun_rot.y, sun_rot.z, sun_rot.w = q.x, q.y, q.z, q.w
		return
	}

	hour := cache.game_hour_init ? cache.game_hour : f32(14.0)
	if !cache.game_hour_init && cache.has_fos && cache.fos.has_game_hour {
		hour = math.mod(cache.fos.game_hour, 24.0)
		if hour < 0 {hour += 24.0}
	}

	sun_pitch := f32(-0.75)
	sun_yaw := f32(0.6)
	if hour >= 18.5 && hour <= 21.5 {
		t := clamp((hour - 18.5) / 3.0, 0.0, 1.0)
		sun_pitch = math.lerp(f32(-0.08), f32(-0.015), t)
		sun_yaw = -1.75
		sun_cfg.color = {1.0, 0.56, 0.62}
		sun_cfg.illuminance = math.lerp(f32(3200.0), f32(420.0), t)
		sun_cfg.indirect = 0.26
		sky_cfg.atmosphere = true
		sky_cfg.use_background = false
		sky_cfg.tint = {0.42, 0.26, 0.46}
		sky_cfg.background = {12, 10, 22}
		view_vol.sky_scale = math.lerp(f32(0.28), f32(0.12), t)
		view_vol.tint = {0.76, 0.85, 1.12}
		view_vol.exposure.mode = .Manual
		view_vol.exposure.aperture = 8.0
		view_vol.exposure.shutter = 1.0 / 45.0
		view_vol.exposure.iso = 100.0
		view_vol.exposure.compensation = 0.0
	} else if hour > 21.5 || hour < 5.0 {
		sun_pitch = -0.45
		sun_yaw = 0.9
		sun_cfg.color = {0.55, 0.68, 1.0}
		sun_cfg.illuminance = 450.0
		sun_cfg.disc = false
		sky_cfg.atmosphere = true
		sky_cfg.tint = {0.16, 0.22, 0.38}
		sky_cfg.background = {6, 9, 18}
	} else if hour < 7.5 {
		t := clamp((hour - 5.0) / 2.5, 0.0, 1.0)
		sun_pitch = math.lerp(f32(-0.04), f32(-0.28), t)
		sun_yaw = -1.4
		sun_cfg.color = {1.0, 0.72, 0.52}
		sun_cfg.illuminance = math.lerp(f32(2500.0), f32(32000.0), t)
		sky_cfg.atmosphere = true
		sky_cfg.tint = {0.75, 0.68, 0.82}
	} else {
		// Smooth sun arc across daylight hours (7.5..18.5)
		day_t := clamp((hour - 7.5) / 11.0, 0.0, 1.0)
		sun_pitch = -0.28 - math.sin(day_t * math.PI) * 0.65
		sun_yaw = math.lerp(f32(-1.4), f32(1.4), day_t)
		sun_cfg.illuminance = math.lerp(f32(32000.0), f32(58000.0), math.sin(day_t * math.PI))
	}

	// Blend authentic ESM WTHR NAM0 sky & sun tint
	w_id := cache.active_weather_id
	if w_id == 0 && cache.has_fos {w_id = cache.fos.weather_id}
	if w_id != 0 {
		if wrec, wok := port.esm_find_by_id(&cache.esm, w_id); wok && wrec.kind == port.TAG_WTHR {
			wscratch := make([dynamic]u8, 0, 2048, context.temp_allocator)
			if wd, dok := port.esm_decode_wthr(&cache.esm, wrec, &wscratch); dok {
				tod := 1
				if hour >= 5.0 && hour < 8.5 {tod = 0} else if hour >= 18.0 && hour <= 21.5 {tod = 2} else if hour > 21.5 || hour < 5.0 {tod = 3}
				w_sun := wd.sun_color[tod]
				w_sky := wd.sky_upper[tod]
				if linalg.length2(w_sun) > 0.02 {
					sun_cfg.color = linalg.lerp(sun_cfg.color, w_sun, f32(0.45))
				}
				if linalg.length2(w_sky) > 0.02 {
					sky_cfg.tint = linalg.lerp(sky_cfg.tint, w_sky, f32(0.45))
				}
				if cache.weather_is_rain {
					sun_cfg.illuminance *= 0.45
					view_vol.sky_scale *= 0.72
				}
				if log_wthr {
					fmt.printfln("[f4] applied ESM WTHR 0x%08x (%s, tod=%d) sun=(%.2f,%.2f,%.2f) sky=(%.2f,%.2f,%.2f)",
						wrec.form_id, wrec.edid, tod, w_sun.x, w_sun.y, w_sun.z, w_sky.x, w_sky.y, w_sky.z)
				}
			}
		}
	}

	q := linalg.quaternion_angle_axis_f32(sun_yaw, {0, 1, 0}) * linalg.quaternion_angle_axis_f32(sun_pitch, {1, 0, 0})
	sun_rot.x, sun_rot.y, sun_rot.z, sun_rot.w = q.x, q.y, q.z, q.w
	return
}

@(private="file")
ensure_default_scene_rig :: proc(
	cache: ^F4_Cache,
	commands: core.Commands,
	cameras: ^core.Table(render.Camera, .Read),
	suns: ^core.Table(render.Sun, .Read),
) {
	sun_rot, sun_cfg, sky_cfg, view_vol := compute_env_rig(cache, true)

	// Replace any previous rig entities (Sun, Sky, View_Volume) so reloading a save never duplicates them.
	for re in cache.rig_ents {
		core.commands_destroy(commands, re)
	}
	clear(&cache.rig_ents)

	// Replace any scene-default Sun entity with our GameHour-driven Sun.
	if suns != nil && core.count(suns) > 0 {
		sit := core.rows(suns)
		for se, _ in core.each(&sit) {
			core.commands_destroy(commands, se)
		}
	}
	e_sun := core.commands_create(commands)
	core.commands_add(commands, e_sun, core.Transient{})
	core.commands_add(commands, e_sun, core.Transform{
		position = {0, 50, 0},
		rotation = sun_rot,
		scale    = {1, 1, 1},
	})
	core.commands_add(commands, e_sun, sun_cfg)
	append(&cache.rig_ents, e_sun)
	cache.sun_ent = e_sun

	e_sky := core.commands_create(commands)
	core.commands_add(commands, e_sky, core.Transient{})
	core.commands_add(commands, e_sky, sky_cfg)
	append(&cache.rig_ents, e_sky)
	cache.sky_ent = e_sky

	e_vol := core.commands_create(commands)
	core.commands_add(commands, e_vol, core.Transient{})
	core.commands_add(commands, e_vol, view_vol)
	append(&cache.rig_ents, e_vol)
	cache.vol_ent = e_vol

	// Create persistent UI_Screen entities once; reloading a save must never duplicate them.
	if !cache.ui_screens_created {
		cache.ui_screens_created = true
		if hud_id, hok := base.asset_id_parse(F4_HUD_UI_HEX); hok {
			e_hud := core.commands_create(commands)
			core.commands_add(commands, e_hud, core.Transient{})
			core.commands_add(commands, e_hud, gui.UI_Screen{asset = hud_id})
		}
		if pb_id, pok := base.asset_id_parse(F4_PIPBOY_UI_HEX); pok {
			e_pb := core.commands_create(commands)
			core.commands_add(commands, e_pb, core.Transient{})
			core.commands_add(commands, e_pb, gui.UI_Screen{
				asset = pb_id,
				order = 10,
				input = .Modal,
			})
		}
		if im_id, iok := base.asset_id_parse(F4_INGAME_UI_HEX); iok {
			e_im := core.commands_create(commands)
			core.commands_add(commands, e_im, core.Transient{})
			core.commands_add(commands, e_im, gui.UI_Screen{
				asset = im_id,
				order = 15,
				input = .Modal,
			})
		}
		if menu_id, mok := base.asset_id_parse(F4_MENU_UI_HEX); mok {
			e_menu := core.commands_create(commands)
			core.commands_add(commands, e_menu, core.Transient{})
			core.commands_add(commands, e_menu, gui.UI_Screen{
				asset = menu_id,
				order = 20,
				input = .Modal,
			})
		}
	}

	// Replace any scene-default Camera entity so FOV matches Fallout 4 (~52 deg vertical = 80 deg horizontal at 16:9).
	if cameras != nil && core.count(cameras) > 0 {
		cit := core.rows(cameras)
		for ce, _ in core.each(&cit) {
			core.commands_destroy(commands, ce)
		}
	}
	{
		e := core.commands_create(commands)
		core.commands_add(commands, e, core.Transient{})
		cq := linalg.quaternion_angle_axis_f32(0.35, {0, 1, 0}) * linalg.quaternion_angle_axis_f32(-0.18, {1, 0, 0})
		rot: mm.Quat
		rot.x, rot.y, rot.z, rot.w = cq.x, cq.y, cq.z, cq.w
		core.commands_add(commands, e, core.Transform{
			position = {0, 6.0, 12.0},
			rotation = rot,
			scale    = {1, 1, 1},
		})
		core.commands_add(commands, e, render.Camera{
			fov    = 52 * mm.RAD_PER_DEG,
			near   = 0.1,
			active = true,
		})
	}
}

// Spawns the player character's 3rd-person visual meshes (head, hands, Vault suit + equipped armor from .fos).
@(private="package")
spawn_player_visuals :: proc(
	cache: ^F4_Cache,
	assets: ^host.Assets,
	commands: core.Commands,
) {
	if cache.player_visual_built || assets == nil {return}
	cache.player_visual_built = true

	// Clean up previous player visual & weapon meshes when rebuilding live on equip/unequip
	for e in cache.player_visual_ents {core.commands_destroy(commands, e)}
	clear(&cache.player_visual_ents)
	for e in cache.weapon_ents {core.commands_destroy(commands, e)}
	clear(&cache.weapon_ents)
	f4_player_skins_free(cache)

	female := cache.has_fos && cache.fos.player_female
	paths := make([dynamic]string, 0, 12, context.temp_allocator)

	// Base head (face + rear scalp) and hands
	append(&paths, female ? "meshes/actors/character/characterassets/basefemalehead.nif" : "meshes/actors/character/characterassets/basemalehead.nif")
	append(&paths, female ? "meshes/actors/character/characterassets/faceparts/femaleheadrear.nif" : "meshes/actors/character/characterassets/faceparts/maleheadrear.nif")
	append(&paths, female ? "meshes/actors/character/characterassets/femalehands.nif" : "meshes/actors/character/characterassets/malehands.nif")

	// Resolve equipped human ARMO -> ARMA models from live RPG inventory (or .fos ChangeForm fallback)
	added_suit := false
	armo_ids := make([dynamic]u32, 0, 16, context.temp_allocator)
	if cache.rpg.initialized {
		for it in cache.rpg.items {
			if it.equipped && it.kind == port.TAG_ARMO {
				append(&armo_ids, it.form_id)
			}
		}
	} else if cache.has_fos && len(cache.fos.player_ref_ids) > 0 {
		for fid in cache.fos.player_ref_ids {append(&armo_ids, fid)}
	}
	for fid in armo_ids {
		rec, ok := port.esm_find_by_id(&cache.esm, fid)
		if !ok || rec.kind != port.TAG_ARMO {continue}
		low_ed := strings.to_lower(rec.edid, context.temp_allocator)
		if strings.contains(low_ed, "supermutant") || strings.contains(low_ed, "powerarmor") ||
			strings.contains(low_ed, "ring") || strings.contains(low_ed, "glasses") ||
			strings.contains(low_ed, "raidermod") || strings.contains(low_ed, "pipboy") {
			continue
		}
		chosen_model := ""
		for aid in rec.arma_ids {
			if aid == 0 {continue}
			arma, aok := port.esm_find_by_id(&cache.esm, aid)
			if !aok || arma.kind != port.TAG_ARMA {continue}
			mp := female && arma.female_model != "" ? arma.female_model : arma.model_path
			if mp == "" {continue}
			low_mp := strings.to_lower(mp, context.temp_allocator)
			if strings.contains(low_mp, "dog.nif") || strings.contains(low_mp, "supermutant") {continue}
			chosen_model = mp
			if strings.contains(low_mp, "lite") {break}
		}
		if chosen_model != "" {
			if strings.contains(strings.to_lower(chosen_model, context.temp_allocator), "vault111") {
				added_suit = true
			}
			append(&paths, chosen_model)
			if len(paths) >= 12 {break}
		}
	}
	if !added_suit {
		append(&paths, female ? "meshes/clothes/vault111suit/femalevault111suit.nif" : "meshes/clothes/vault111suit/vault111suit.nif")
	}

	has_skel := f4_ensure_player_skeleton(cache)
	budget := 20
	for p in paths {
		mesh_id: base.Asset_Id
		infs: []gpu.Skin_Influence
		bones: []F4_Skin_Bone_Ref
		skinned := false
		if has_skel {
			if mid, si, sb, sok := load_player_skinned_mesh(cache, assets, p); sok {
				mesh_id = mid
				infs = si
				bones = sb
				skinned = true
			}
		}
		if !skinned {
			mid, ready := get_or_load_nif_mesh(cache, assets, p, &budget)
			if !ready || mid == {} {continue}
			mesh_id = mid
		}
		e := core.commands_create(commands)
		core.commands_add(commands, e, core.Transient{})
		core.commands_add(commands, e, core.Transform{
			position = {0, 1.66, 0},
			rotation = transmute(mm.Quat)[4]f32{0, 0, 0, 1},
			scale    = {1, 1, 1},
		})
		core.commands_add(commands, e, render.Mesh_Renderer{
			mesh    = mesh_id,
			shape   = .None,
			shadows = true,
		})
		append(&cache.player_visual_ents, e)
		append(&cache.spawned_ents, e)
		if skinned {
			append(&cache.player_skins, F4_Player_Skin_Entry{
				entity     = e,
				mesh_id    = mesh_id,
				influences = infs,
				bones      = bones,
			})
		}
		fmt.printfln("[f4] player gear: %s (skinned=%v, bones=%d)", p, skinned, len(bones))
	}
	fmt.printfln("[f4] spawned player character visuals: %d equipped meshes (female=%v, skinned=%d)", len(cache.player_visual_ents), female, len(cache.player_skins))

	// Spawn 3D equipped weapon mesh(es) from .fos-detected WEAP record (resolving modular OBTS OMODs or direct MODL)
	if cache.equipped_weapon_id != 0 && cache.weapon_bone_idx >= 0 {
		if wrec, wok := port.esm_find_by_id(&cache.esm, cache.equipped_weapon_id); wok && wrec.kind == port.TAG_WEAP {
			wpn_models := make([dynamic]string, 0, 8, context.temp_allocator)
			wscratch := make([dynamic]u8, 0, 4096, context.temp_allocator)
			if omods, ook := port.esm_decode_weap_default_omods(&cache.esm, wrec, &wscratch, context.temp_allocator); ook {
				for oid in omods {
					if orec, orok := port.esm_find_by_id(&cache.esm, oid); orok && orec.model_path != "" {
						append(&wpn_models, orec.model_path)
					}
				}
			}
			if len(wpn_models) == 0 && wrec.model_path != "" {
				append(&wpn_models, wrec.model_path)
			}
			wbudget := 16
			for mp in wpn_models {
				mid, ready := get_or_load_nif_mesh(cache, assets, mp, &wbudget)
				if !ready || mid == {} {continue}
				we := core.commands_create(commands)
				core.commands_add(commands, we, core.Transient{})
				core.commands_add(commands, we, core.Transform{
					position = {0, 1.3, 0},
					rotation = transmute(mm.Quat)[4]f32{0, 0, 0, 1},
					scale    = {1, 1, 1},
				})
				core.commands_add(commands, we, render.Mesh_Renderer{
					mesh    = mid,
					shape   = .None,
					shadows = true,
				})
				append(&cache.weapon_ents, we)
				append(&cache.spawned_ents, we)
			}
			fmt.printfln("[f4] spawned equipped weapon '%s' (0x%08x): %d NIF parts attached to Weapon bone #%d",
				cache.equipped_weapon_name, cache.equipped_weapon_id, len(cache.weapon_ents), cache.weapon_bone_idx)
		}
	}
}

@(private="file")
update_exterior_streaming :: proc(cache: ^F4_Cache, commands: core.Commands) {
	if !cache.world_ready || cache.in_interior || cache.in_frontend || cache.pending_teleport {return}

	pfo4 := mirai_to_fo4_pos(cache.player_world_pos, cache.origin_fo4)

	// Floating-origin recenter when player walks > 512 m from current origin (prevents f32 precision drift)
	if linalg.length(cache.player_world_pos.xz) > 512.0 {
		cache.pending_teleport = true
		cache.tp_cell_id = 0
		cache.tp_world_id = cache.world_id
		cache.tp_pos_fo4 = pfo4
		cache.tp_yaw = cache.player_world_yaw
		delete(cache.tp_label)
		cache.tp_label = ""
		fmt.printfln("[f4] floating-origin recenter at FO4 (%.0f, %.0f, %.0f)", pfo4.x, pfo4.y, pfo4.z)
		return
	}

	ngx := i32(math.floor(pfo4.x / FO4_CELL_UNITS))
	ngy := i32(math.floor(pfo4.y / FO4_CELL_UNITS))
	if ngx == cache.center_gx && ngy == cache.center_gy {return}

	radius := cache.stream_radius > 0 ? cache.stream_radius : 1
	cache.center_gx = ngx
	cache.center_gy = ngy

	new_set := make(map[u32]bool, 32, context.temp_allocator)
	if cache.persistent_cell_id != 0 {
		new_set[cache.persistent_cell_id] = true
	}
	for c in cache.esm.cells {
		if c.is_interior || c.world_id != cache.world_id {continue}
		if abs(c.grid_x - ngx) <= radius && abs(c.grid_y - ngy) <= radius {
			new_set[c.form_id] = true
			if c.grid_x == ngx && c.grid_y == ngy {
				cache.current_cell_id = c.form_id
			}
		}
	}

	// 1. Unload departed cells and release their entities & collider budget
	unloaded := 0
	to_remove := make([dynamic]u32, 0, 16, context.temp_allocator)
	for cid, _ in cache.active_cell_set {
		if cid not_in new_set {
			append(&to_remove, cid)
		}
	}
	for cid in to_remove {
		if ents, ok := &cache.cell_ents[cid]; ok {
			for e in ents {core.commands_destroy(commands, e)}
			delete(ents^)
			delete_key(&cache.cell_ents, cid)
		}
		if cc, cok := cache.cell_colliders[cid]; cok {
			cache.colliders_built = max(cache.colliders_built - cc, 0)
			delete_key(&cache.cell_colliders, cid)
		}
		delete_key(&cache.active_cell_set, cid)
		delete_key(&cache.loaded_land_cells, cid)
		unloaded += 1
	}

	// Prune pending queues for unloaded cells
	for pi := len(cache.pending_refs) - 1; pi >= 0; pi -= 1 {
		if cache.esm.refs[cache.pending_refs[pi]].cell_id not_in new_set {
			unordered_remove(&cache.pending_refs, pi)
		}
	}
	for pi := len(cache.pending_lands) - 1; pi >= 0; pi -= 1 {
		if cache.esm.lands[cache.pending_lands[pi]].cell_id not_in new_set {
			unordered_remove(&cache.pending_lands, pi)
		}
	}

	// 2. Materialize & enqueue newly entered cells
	entered := make(map[u32]bool, 16, context.temp_allocator)
	loaded := 0
	for cid, _ in new_set {
		if cid not_in cache.active_cell_set {
			cache.active_cell_set[cid] = true
			entered[cid] = true
			port.esm_materialize_cell(&cache.esm, cid)
			loaded += 1
		}
	}
	if loaded > 0 {
		for land, li in cache.esm.lands {
			if land.cell_id in entered && land.cell_id not_in cache.loaded_land_cells {
				cache.loaded_land_cells[land.cell_id] = true
				append(&cache.pending_lands, u32(li))
			}
		}
		for r, ri in cache.esm.refs {
			if r.cell_id not_in entered {continue}
			if (r.flags & (port.RECORD_FLAG_DELETED | port.RECORD_FLAG_DISABLED)) != 0 {continue}
			if cache.fos_disabled_refs[r.form_id] {continue}
			if r.is_actor {
				if len(cache.pending_actors) < NPC_MAX_ACTIVE * 2 {
					append(&cache.pending_actors, u32(ri))
				}
				continue
			}
			base_rec, bok := port.esm_find_by_id(&cache.esm, r.base_id)
			if !bok || (base_rec.model_path == "" && base_rec.kind != port.TAG_LIGH) {continue}
			if base_rec.kind != port.TAG_LIGH {
				low_mp := port.normalize_path(base_rec.model_path, context.temp_allocator)
				if strings.contains(low_mp, "/markers/") || strings.contains(low_mp, "/effects/") || strings.contains(low_mp, "marker") {continue}
			}
			append(&cache.pending_refs, u32(ri))
		}
	}

	clear(&cache.active_cells)
	for cid, _ in cache.active_cell_set {append(&cache.active_cells, cid)}
	fmt.printfln("[f4] streamed cell shift -> (%d, %d): unloaded=%d loaded=%d active=%d", ngx, ngy, unloaded, loaded, len(cache.active_cells))
}

@(private="file")
update_dynamic_env :: proc(
	cache: ^F4_Cache,
	commands: core.Commands,
	dt: f32,
) {
	if !cache.world_ready || cache.in_interior || cache.in_frontend {return}

	// Cycle ESM WTHR weather every 180 seconds of active exploration
	weather_changed := false
	if len(cache.weather_ids) > 1 {
		cache.weather_timer += dt
		if cache.weather_timer >= 180.0 {
			cache.weather_timer = 0
			cache.weather_cycle_idx = (cache.weather_cycle_idx + 1) % i32(len(cache.weather_ids))
			wid := cache.weather_ids[cache.weather_cycle_idx]
			cache.active_weather_id = wid
			cache.weather_is_rain = false
			weather_changed = true
			if wrec, wok := port.esm_find_by_id(&cache.esm, wid); wok {
				low := strings.to_lower(wrec.edid, context.temp_allocator)
				cache.weather_is_rain = strings.contains(low, "rain") || strings.contains(low, "radstorm")
				fmt.printfln("[f4] dynamic weather -> %s (0x%08x, rain=%v)", wrec.edid, wid, cache.weather_is_rain)
			}
		}
	}

	cache.env_sync_accum += dt
	if !weather_changed && cache.env_sync_accum < 2.0 {return}
	cache.env_sync_accum = 0

	sun_rot, sun_cfg, sky_cfg, view_vol := compute_env_rig(cache, false)
	if cache.sun_ent != {} {
		core.commands_add(commands, cache.sun_ent, core.Transform{
			position = {0, 50, 0},
			rotation = sun_rot,
			scale    = {1, 1, 1},
		})
		core.commands_add(commands, cache.sun_ent, sun_cfg)
	}
	if cache.sky_ent != {} {
		core.commands_add(commands, cache.sky_ent, sky_cfg)
	}
	if cache.vol_ent != {} {
		core.commands_add(commands, cache.vol_ent, view_vol)
	}
}

f4_world_tick :: proc(
	cache: ^F4_Cache,
	assets: ^host.Assets,
	commands: core.Commands,
	targets: ^core.Table(F4_Cell_Target, .Read),
	players: ^core.Table(F4_Player),
	cameras: ^core.Table(render.Camera, .Read),
	suns: ^core.Table(render.Sun, .Read),
	hud: ^F4_HUD,
	dt: f32,
) {
	ensure_base_materials(cache, assets)

	// Handle queued DOOR XTEL interior/exterior transition or floating-origin recenter
	if cache.pending_teleport {
		cache.pending_teleport = false
		f4_clear_world_state(cache, commands, players)
		cache.target_cell_override = cache.tp_cell_id
		cache.target_pos_override = cache.tp_pos_fo4
		cache.has_pos_override = true
		if cache.tp_world_id != 0 {cache.world_id = cache.tp_world_id}
		cache.fos.player_pos = cache.tp_pos_fo4
		cache.fos.has_player_loc = true
		cache.fos.player_rot.z = -cache.tp_yaw
		if hud != nil && cache.tp_label != "" {
			base.text_set(hud.location[:], cache.tp_label)
		}
		fmt.printfln("[f4] teleporting -> cell=0x%08x world=0x%08x pos=(%.1f,%.1f,%.1f) label='%s'",
			cache.tp_cell_id, cache.tp_world_id, cache.tp_pos_fo4.x, cache.tp_pos_fo4.y, cache.tp_pos_fo4.z, cache.tp_label)
	}

	if !cache.world_ready {
		cache.world_ready = true
		select_initial_world(cache, targets)
		if !cache.rpg.initialized {
			rpg_init_for_world(cache)
		}
		ensure_default_scene_rig(cache, commands, cameras, suns)
		fmt.printfln(
			"[f4] world ready: %d active cells (interior=%v), %d pending lands, %d pending refs, origin=(%.0f, %.0f, %.0f)",
			len(cache.active_cells), cache.in_interior, len(cache.pending_lands), len(cache.pending_refs),
			cache.origin_fo4.x, cache.origin_fo4.y, cache.origin_fo4.z,
		)
	}
	if !cache.player_visual_built {
		spawn_player_visuals(cache, assets, commands)
	}

	update_exterior_streaming(cache, commands)
	update_dynamic_env(cache, commands, dt)

	t0 := ctime.tick_now()
	burst := cache.refs_spawned < BURST_REF_THRESHOLD
	budget := burst ? BURST_TIME_BUDGET : STREAM_TIME_BUDGET

	// Stream LAND terrain chunks (with static collision)
	lands_this_tick := 0
	for len(cache.pending_lands) > 0 && lands_this_tick < MAX_LANDS_PER_TICK && ctime.tick_since(t0) < budget {
		li := pop(&cache.pending_lands)
		build_land_chunk(cache, assets, commands, cache.esm.lands[li])
		lands_this_tick += 1
	}

	// Stream distant LOD terrain (.btr) & object (.bto) chunks (no collision, no shadows)
	lods_this_tick := 0
	lod_budget := MAX_LODS_PER_TICK
	for len(cache.pending_lods) > 0 && lods_this_tick < MAX_LODS_PER_TICK && ctime.tick_since(t0) < budget {
		req := pop(&cache.pending_lods)
		mid, ready := get_or_load_nif_mesh(cache, assets, req.path, &lod_budget, 0, false)
		delete(req.path)
		if ready && mid != {} {
			e := core.commands_create(commands)
			core.commands_add(commands, e, core.Transient{})
			core.commands_add(commands, e, core.Transform{
				position = fo4_to_mirai_pos(req.base_fo4, cache.origin_fo4),
				rotation = transmute(mm.Quat)[4]f32{0, 0, 0, 1},
				scale    = {1, 1, 1},
			})
			core.commands_add(commands, e, render.Mesh_Renderer{
				mesh    = mid,
				shape   = .None,
				shadows = false,
			})
			append(&cache.lod_ents, e)
			cache.lods_built += 1
		}
		lods_this_tick += 1
	}

	// Stream static REFR meshes, lights + colliders with per-tick time and mesh budgets.
	// Scan backward without head-of-line blocking, bounded to 64 misses when mesh_budget == 0.
	mesh_budget := burst ? BURST_NEW_MESHES_PER_TICK : MAX_NEW_MESHES_PER_TICK
	spawned_this_tick := 0
	misses := 0
	vscratch := make([dynamic]u8, 0, 1024, context.temp_allocator)
	vscripts := make([dynamic]string, 0, 2, context.temp_allocator)
	i := len(cache.pending_refs) - 1
	for i >= 0 && spawned_this_tick < MAX_SPAWN_REFS_PER_TICK && misses < 64 && ctime.tick_since(t0) < budget {
		ri := cache.pending_refs[i]
		ref := cache.esm.refs[ri]
		base_rec, bok := port.esm_find_by_id(&cache.esm, ref.base_id)
		if !bok || (base_rec.model_path == "" && base_rec.kind != port.TAG_LIGH) {
			unordered_remove(&cache.pending_refs, i)
			i -= 1
			continue
		}

		world_pos := fo4_to_mirai_pos(ref.pos, cache.origin_fo4)
		dist_sq := linalg.length2(world_pos)

		// Spawn ESM LIGH point lights near the player (higher budget for interiors)
		if base_rec.kind == port.TAG_LIGH {
			unordered_remove(&cache.pending_refs, i)
			i -= 1
			light_cap := i32(cache.in_interior ? MAX_POINT_LIGHTS * 2 : MAX_POINT_LIGHTS)
			if dist_sq <= LIGHT_SPAWN_DIST_SQ && cache.lights_spawned < light_cap && base_rec.light_radius > 0 {
				e := core.commands_create(commands)
				core.commands_add(commands, e, core.Transient{})
				core.commands_add(commands, e, core.Transform{
					position = world_pos,
					rotation = transmute(mm.Quat)[4]f32{0, 0, 0, 1},
					scale    = {1, 1, 1},
				})
				col := base_rec.light_color
				if col == {0, 0, 0} {col = {1.0, 0.85, 0.65}}
				fade := base_rec.light_fade > 0 ? base_rec.light_fade : 1.0
				core.commands_add(commands, e, render.Point_Light{
					color      = col,
					intensity  = clamp(fade * 8500.0, 2400.0, 18000.0),
					range      = clamp(base_rec.light_radius * FO4_TO_METERS * 1.8, 6.0, 28.0),
					radius     = 0.16,
					shadows    = false,
					indirect   = 0.85,
					scattering = 0.65,
				})
				track_cell_entity(cache, ref.cell_id, e)
				cache.lights_spawned += 1
				spawned_this_tick += 1
			}
			continue
		}

		mesh_id, ready := get_or_load_nif_mesh(cache, assets, base_rec.model_path, &mesh_budget, ref.material_swap_id)
		if !ready {
			misses += 1
			i -= 1
			continue
		}
		unordered_remove(&cache.pending_refs, i)
		i -= 1
		if mesh_id == {} {continue}

		sc := ref.scale > 0 ? ref.scale : 1.0
		e := core.commands_create(commands)
		core.commands_add(commands, e, core.Transient{})
		core.commands_add(commands, e, core.Transform{
			position = world_pos,
			rotation = fo4_rot_to_mirai_quat(ref.rot),
			scale    = {sc, sc, sc},
		})
		core.commands_add(commands, e, render.Mesh_Renderer{
			mesh    = mesh_id,
			shape   = .None,
			shadows = dist_sq <= SHADOW_CAST_DIST_SQ,
		})
		norm := port.normalize_path(base_rec.model_path, context.temp_allocator)
		if !strings.has_prefix(norm, "meshes/") {norm = fmt.tprintf("meshes/%s", norm)}
		is_pickup := base_rec.kind == port.TAG_WEAP || base_rec.kind == port.TAG_ARMO || base_rec.kind == port.TAG_ALCH || base_rec.kind == port.TAG_AMMO || base_rec.kind == port.TAG_MISC
		is_interactable := base_rec.kind == port.TAG_DOOR || base_rec.kind == port.TAG_CONT || base_rec.kind == port.TAG_ACTI || base_rec.kind == port.TAG_TERM || is_pickup
		if (is_interactable || wants_mesh_collider(norm)) && cache.colliders_built < MAX_MESH_COLLIDERS {
			core.commands_add(commands, e, phys.collider_mesh())
			cache.colliders_built += 1
			cache.cell_colliders[ref.cell_id] = cache.cell_colliders[ref.cell_id] + 1
		}
		if is_interactable {
			tag := F4_Ref_Tag{
				form_id      = ref.form_id,
				base_id      = ref.base_id,
				has_xtel     = ref.has_xtel,
				xtel_door_id = ref.xtel_door_id,
				xtel_pos     = ref.xtel_pos,
				xtel_rot     = ref.xtel_rot,
				is_container = base_rec.kind == port.TAG_CONT,
				is_pickup    = is_pickup,
				is_terminal  = base_rec.kind == port.TAG_TERM,
				lock_level   = ref.lock_level,
			}
			lbl := base_rec.edid
			if base_rec.full_id != 0 {
				if s, sok := port.strings_lookup(&cache.strings, base_rec.full_id); sok && s != "" {lbl = s}
			}
			base.text_set(tag.label[:], lbl)
			// Bind first VMAD script if present (reusing scratch buffers)
			clear(&vscripts)
			if port.esm_extract_vmad_scripts(&cache.esm, base_rec, &vscripts, &vscratch) > 0 {
				base.text_set(tag.script_name[:], vscripts[0])
			}
			core.commands_add(commands, e, tag)
		}
		track_cell_entity(cache, ref.cell_id, e)
		cache.refs_spawned += 1
		spawned_this_tick += 1
	}
}
