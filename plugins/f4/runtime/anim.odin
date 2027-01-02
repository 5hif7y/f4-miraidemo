package f4

import "core:fmt"
import "core:math"
import "core:math/linalg"
import "core:strings"
import "mirai:asset"
import "mirai:core"
import render "mirai:engine/render"
import "mirai:host"
import gpu "mirai:render"
import "mirai:std/base"
import mg "mirai:std/geom"
import mm "mirai:std/math"
import port "project:plugins/f4/runtime/port"

F4_Skin_Bone_Ref :: struct {
	skel_idx:       i32, // index into cache.skeleton.bones, or -1
	inv_bind_rot:   matrix[3, 3]f32,
	inv_bind_trans: [3]f32,
	inv_bind_scale: f32,
	bind_offset:    [3]f32, // W_bind * inv_bind translation offset (so bind pose evaluates to identity)
}

F4_Player_Skin_Entry :: struct {
	entity:       core.Entity,
	mesh_id:      base.Asset_Id,
	pose:         gpu.Pose_Handle,
	source:       gpu.Mesh_Handle,
	influences:   []gpu.Skin_Influence,
	bones:        []F4_Skin_Bone_Ref,
	attached:     bool,
}

f4_player_skins_free :: proc(cache: ^F4_Cache) {
	for &s in cache.player_skins {
		delete(s.influences)
		delete(s.bones)
	}
	delete(cache.player_skins)
	cache.player_skins = nil
}

@(private="package")
f4_sync_equipped_weapon_anims_for_id :: proc(cache: ^F4_Cache, weapon_id: u32) {
	if cache == nil || len(cache.hkx_skel.bones) == 0 {return}
	if weapon_id != 0 && weapon_id == cache.equipped_weapon_id && len(cache.anim_wpn_idle.blocks) > 0 {return}
	port.hkx_animation_destroy(&cache.anim_wpn_idle)
	port.hkx_animation_destroy(&cache.anim_wpn_walk)
	port.hkx_animation_destroy(&cache.anim_wpn_run)
	cache.equipped_weapon_id = 0
	cache.weapon_drawn = false
	delete(cache.equipped_weapon_name)
	cache.equipped_weapon_name = ""

	if weapon_id == 0 {return}
	rec, ok := port.esm_find_by_id(&cache.esm, weapon_id)
	if !ok || rec.kind != port.TAG_WEAP {return}

	load_clip :: proc(vfs: ^port.VFS, path: string) -> (a: port.HKX_Animation, ok: bool) {
		if d, dok := port.vfs_read(vfs, path, context.temp_allocator); dok {
			return port.hkx_parse_animation(d)
		}
		return {}, false
	}

	low := strings.to_lower(rec.edid, context.temp_allocator)
	cache.equipped_weapon_id = weapon_id
	cache.weapon_drawn = true
	wname := rec.edid
	if rec.full_id != 0 {
		if s, sok := port.strings_lookup(&cache.strings, rec.full_id); sok && s != "" {wname = s}
	}
	cache.equipped_weapon_name = strings.clone(wname)
	wpn_anim_dir := "meshes/actors/character/animations/weapon/pistol/player"
	if strings.contains(low, "shotgun") || strings.contains(low, "rifle") || strings.contains(low, "musket") || strings.contains(low, "submachine") || strings.contains(low, "laser") || strings.contains(low, "plasma") {
		wpn_anim_dir = "meshes/actors/character/animations/weapon/gripriflestraight/player"
	}
	if a, aok := load_clip(&cache.vfs, fmt.tprintf("%s/wpnidleready.hkx", wpn_anim_dir)); aok {
		cache.anim_wpn_idle = a
	}
	if a, aok := load_clip(&cache.vfs, fmt.tprintf("%s/wpnwalkforwardready.hkx", wpn_anim_dir)); aok {
		cache.anim_wpn_walk = a
	}
	if a, aok := load_clip(&cache.vfs, fmt.tprintf("%s/wpnrunforwardready.hkx", wpn_anim_dir)); aok {
		cache.anim_wpn_run = a
	}
	fmt.printfln(
		"[f4] weapon anims synced: equipped_weap=%s (0x%08x, drawn=%v, wpn_idle=%.2fs)",
		rec.edid, cache.equipped_weapon_id, cache.weapon_drawn, cache.anim_wpn_idle.duration,
	)
}

@(private="package")
f4_sync_equipped_weapon_anims :: proc(cache: ^F4_Cache) {
	if cache == nil || len(cache.hkx_skel.bones) == 0 {return}
	if cache.rpg.initialized {
		for it in cache.rpg.items {
			if it.equipped && it.kind == port.TAG_WEAP {
				f4_sync_equipped_weapon_anims_for_id(cache, it.form_id)
				return
			}
		}
		f4_sync_equipped_weapon_anims_for_id(cache, 0)
		return
	}
	if cache.has_fos && len(cache.fos.actor_state_ref_ids) > 0 {
		for fid in cache.fos.actor_state_ref_ids {
			if rec, ok := port.esm_find_by_id(&cache.esm, fid); ok && rec.kind == port.TAG_WEAP {
				low := strings.to_lower(rec.edid, context.temp_allocator)
				if strings.contains(low, "grenade") || strings.contains(low, "mine") || strings.contains(low, "molotov") {
					continue
				}
				f4_sync_equipped_weapon_anims_for_id(cache, fid)
				return
			}
		}
	}
	f4_sync_equipped_weapon_anims_for_id(cache, 0)
}

@(private="package")
f4_ensure_player_skeleton :: proc(cache: ^F4_Cache) -> bool {
	if cache.skeleton_loaded {
		f4_sync_equipped_weapon_anims(cache)
		return len(cache.skeleton.bones) > 0
	}
	cache.skeleton_loaded = true
	raw, rok := port.vfs_read(&cache.vfs, "meshes/actors/character/characterassets/skeleton.nif", context.temp_allocator)
	if !rok {
		fmt.println("[f4] skeleton.nif not found in VFS")
		return false
	}
	sk, ok := port.nif_parse_skeleton(raw)
	if !ok {
		fmt.println("[f4] failed to parse skeleton.nif")
		return false
	}
	cache.skeleton = sk
	cache.weapon_bone_idx = -1
	for b, bi in sk.bones {
		low := strings.to_lower(b.name, context.temp_allocator)
		if low == "weapon" {
			cache.weapon_bone_idx = i32(bi)
			break
		}
	}

	// Load Havok skeleton.hkx and core 3rd-person HKX animations from Fallout4 - Animations.ba2
	if hsk_raw, hok := port.vfs_read(&cache.vfs, "meshes/actors/character/characterassets/skeleton.hkx", context.temp_allocator); hok {
		if hsk, pok := port.hkx_parse_skeleton(hsk_raw); pok {
			cache.hkx_skel = hsk
			cache.nif_to_hkx = make([]i32, len(sk.bones))
			matched := 0
			for b, i in sk.bones {
				low := strings.to_lower(b.name, context.temp_allocator)
				if hi, found := hsk.by_name[low]; found {
					cache.nif_to_hkx[i] = hi
					matched += 1
				} else {
					cache.nif_to_hkx[i] = -1
				}
			}
			load_clip :: proc(vfs: ^port.VFS, path: string) -> (a: port.HKX_Animation, ok: bool) {
				if d, dok := port.vfs_read(vfs, path, context.temp_allocator); dok {
					return port.hkx_parse_animation(d)
				}
				return {}, false
			}
			idle_path := "meshes/actors/character/animations/mt/neutral/posea_idle1.hkx"
			if cache.has_fos && cache.fos.player_female {
				idle_path = "meshes/actors/character/animations/mt/neutral/female/posea_idle1.hkx"
			}
			if a, aok := load_clip(&cache.vfs, idle_path); aok {
				cache.anim_idle = a
			} else if a2, aok2 := load_clip(&cache.vfs, "meshes/actors/character/animations/mt/neutral/posea_idle1.hkx"); aok2 {
				cache.anim_idle = a2
			}
			if a, aok := load_clip(&cache.vfs, "meshes/actors/character/animations/mt/neutral/walkforward.hkx"); aok {
				cache.anim_walk = a
			}
			if a, aok := load_clip(&cache.vfs, "meshes/actors/character/animations/mt/neutral/runforward.hkx"); aok {
				cache.anim_run = a
			}
			if a, aok := load_clip(&cache.vfs, "meshes/actors/character/animations/mt/sneak/sneak_idle.hkx"); aok {
				cache.anim_sneak_idle = a
			}
			if a, aok := load_clip(&cache.vfs, "meshes/actors/character/animations/mt/sneak/sneakwalkforward.hkx"); aok {
				cache.anim_sneak_walk = a
			}
			if a, aok := load_clip(&cache.vfs, "meshes/actors/character/animations/mt/neutral/sprintforward.hkx"); aok {
				cache.anim_sprint = a
			}
			if a, aok := load_clip(&cache.vfs, "meshes/actors/character/animations/mt/jump/jump.hkx"); aok {
				cache.anim_jump = a
			}

			fmt.printfln(
				"[f4] loaded HKX animations: nif_bones=%d hkx_bones=%d matched=%d idle=%.2fs walk=%.2fs run=%.2fs",
				len(sk.bones), len(hsk.bones), matched, cache.anim_idle.duration, cache.anim_walk.duration, cache.anim_run.duration,
			)
			f4_sync_equipped_weapon_anims(cache)
		}
	}
	return true
}

// Loads a player gear NIF mesh with no_lods=true and builds per-cluster-vertex GPU skin influences.
@(private="package")
load_player_skinned_mesh :: proc(
	cache: ^F4_Cache,
	assets: ^host.Assets,
	model_path: string,
) -> (mesh_id: base.Asset_Id, influences: []gpu.Skin_Influence, bones: []F4_Skin_Bone_Ref, ok: bool) {
	norm := port.normalize_path(model_path, context.temp_allocator)
	if !strings.has_prefix(norm, "meshes/") {
		norm = fmt.tprintf("meshes/%s", norm)
	}
	raw, rok := port.vfs_read(&cache.vfs, norm, context.temp_allocator)
	if !rok {return}

	mdl, mok := port.nif_parse(raw, context.temp_allocator)
	if !mok || len(mdl.shapes) == 0 {return}

	total_v, total_i := 0, 0
	for s in mdl.shapes {
		total_v += len(s.positions)
		total_i += len(s.indices)
	}
	if total_v == 0 || total_i < 3 {return}

	pos := make([]mg.Vec3, total_v, context.temp_allocator)
	nrm := make([]mg.Vec3, total_v, context.temp_allocator)
	uvs := make([]mg.Vec2, total_v, context.temp_allocator)
	src_inf := make([]gpu.Skin_Influence, total_v, context.temp_allocator)
	idx := make([dynamic]u32, 0, total_i, context.temp_allocator)
	tri_mats := make([dynamic]u32, 0, total_i / 3, context.temp_allocator)
	slot_mats := make([dynamic]base.Asset_Id, 0, min(len(mdl.shapes), asset.MESH_MAX_SLOTS), context.temp_allocator)

	// Deduplicated bone palette across all shapes of this NIF
	merged_bones := make([dynamic]F4_Skin_Bone_Ref, 0, 64)
	bone_map := make(map[string]u16, 64, context.temp_allocator)

	head_skel_idx: i32 = -1
	if hi, hok := cache.skeleton.by_name["HEAD"]; hok {head_skel_idx = hi}

	add_bone_ref :: proc(
		cache: ^F4_Cache,
		merged: ^[dynamic]F4_Skin_Bone_Ref,
		bmap: ^map[string]u16,
		name: string,
		inv_rot: matrix[3, 3]f32,
		inv_trans: [3]f32,
		inv_scale: f32,
	) -> u16 {
		if existing, found := bmap^[name]; found {return existing}
		if len(merged) >= 255 {return 0}
		bi := u16(len(merged))
		sidx: i32 = -1
		bind_off := [3]f32{0, 0, 0}
		if si, sok := cache.skeleton.by_name[name]; sok {
			sidx = si
			bw := cache.skeleton.bones[si].bind_world
			// Compute constant bind offset = W_bind * inv_bind translation so bind pose is exact identity
			bind_off = bw.translation + bw.scale * (bw.rotation * inv_trans)
		}
		append(merged, F4_Skin_Bone_Ref{
			skel_idx       = sidx,
			inv_bind_rot   = inv_rot,
			inv_bind_trans = inv_trans,
			inv_bind_scale = inv_scale > 0 ? inv_scale : 1.0,
			bind_offset    = bind_off,
		})
		bmap^[name] = bi
		return bi
	}

	v_off := 0
	for s in mdl.shapes {
		slot := u32(0)
		if len(slot_mats) < asset.MESH_MAX_SLOTS {
			slot = u32(len(slot_mats))
			append(&slot_mats, get_or_load_material(cache, assets, s))
		} else {
			slot = u32(asset.MESH_MAX_SLOTS - 1)
		}

		shape_to_merged := make([]u16, len(s.skin_bones), context.temp_allocator)
		for sb, bi in s.skin_bones {
			shape_to_merged[bi] = add_bone_ref(cache, &merged_bones, &bone_map, sb.name, sb.inv_bind_rot, sb.inv_bind_trans, sb.inv_bind_scale)
		}

		rigid_head_joint := u16(0)
		if len(s.skin_bones) == 0 && head_skel_idx >= 0 {
			hb := cache.skeleton.bones[head_skel_idx].bind_world
			inv_r := linalg.transpose(hb.rotation)
			inv_t := -(inv_r * hb.translation)
			rigid_head_joint = add_bone_ref(cache, &merged_bones, &bone_map, "HEAD", inv_r, inv_t, 1.0)
		}

		for v, vi in s.positions {
			pos[v_off + vi] = fo4_to_mirai_vec(v) * FO4_TO_METERS
			nrm[v_off + vi] = fo4_to_mirai_vec(s.normals[vi])
			uvs[v_off + vi] = s.uvs[vi]

			inf: gpu.Skin_Influence
			if len(s.skin_bones) > 0 && vi < len(s.skin_joints) && vi < len(s.skin_weights) {
				sj := s.skin_joints[vi]
				sw := s.skin_weights[vi]
				for k in 0 ..< 4 {
					j := int(sj[k])
					inf.joints[k] = j < len(shape_to_merged) ? shape_to_merged[j] : 0
					inf.weights[k] = sw[k]
				}
			} else {
				inf.joints[0] = rigid_head_joint
				inf.weights[0] = 255
			}
			src_inf[v_off + vi] = inf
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
		delete(merged_bones)
		return
	}

	gm := mg.Mesh{
		positions = pos,
		normals   = nrm,
		uvs       = uvs,
		indices   = idx[:],
		materials = tri_mats[:],
	}
	origins := make([dynamic]u32, 0, total_v, context.temp_allocator)
	made, gok := host.assets_mesh_generate(assets, gm, slot_mats[:], options = {
		no_lods = true,
		origins = &origins,
		label   = norm,
	})
	if !gok {
		delete(merged_bones)
		return
	}
	cache.meshes_built += 1

	cooked_inf := make([]gpu.Skin_Influence, len(origins))
	for src_v, ci in origins {
		if int(src_v) < len(src_inf) {
			cooked_inf[ci] = src_inf[src_v]
		} else {
			cooked_inf[ci].weights[0] = 255
		}
	}
	return made, cooked_inf, merged_bones[:], true
}

// Converts a FO4 Z-up skinning transform (rot3, trans3) into Mirai Y-up 4x4 palette matrix:
//   M_mirai = C * M_fo4 * C^-1
@(private="package")
fo4_skin_to_mirai_mat4 :: proc(r: matrix[3, 3]f32, t: [3]f32) -> matrix[4, 4]f32 {
	tx := t.x * FO4_TO_METERS
	ty := t.z * FO4_TO_METERS
	tz := -t.y * FO4_TO_METERS
	return matrix[4, 4]f32{
		 r[0, 0],  r[0, 2], -r[0, 1], tx,
		 r[2, 0],  r[2, 2], -r[2, 1], ty,
		-r[1, 0], -r[1, 2],  r[1, 1], tz,
		 0,        0,        0,       1,
	}
}

@(private="package")
nlerp_quat :: proc(a, b: quaternion128, t: f32) -> quaternion128 {
	dot := a.x*b.x + a.y*b.y + a.z*b.z + a.w*b.w
	bb := dot < 0 ? -b : b
	res := quaternion(
		x = a.x + (bb.x - a.x) * t,
		y = a.y + (bb.y - a.y) * t,
		z = a.z + (bb.z - a.z) * t,
		w = a.w + (bb.w - a.w) * t,
	)
	if l := abs(res); l > 1e-6 {return linalg.normalize(res)}
	return 1
}

// Converts a FO4 Z-up 3x3 rotation matrix to a Mirai Y-up quaternion via P * R * P^T.
@(private="package")
fo4_rot3_to_mirai_quat :: proc(r: matrix[3, 3]f32) -> quaternion128 {
	m := matrix[3, 3]f32{
		 r[0, 0],  r[0, 2], -r[0, 1],
		 r[2, 0],  r[2, 2], -r[2, 1],
		-r[1, 0], -r[1, 2],  r[1, 1],
	}
	return linalg.quaternion_from_matrix3_f32(m)
}

// Evaluates real Fallout 4 Havok .hkx spline-compressed animations (posea_idle1.hkx, walkforward.hkx,
// runforward.hkx) on skeleton.hkx -> skeleton.nif and uploads GPU skinning palettes to Mirai.
@(step="frame")
f4_player_animate :: proc(
	app: ^host.App,
	cache: ^F4_Cache,
	assets: ^host.Assets,
	posed: ^render.Posed_Meshes,
	transforms: ^core.Table(core.Transform),
	menu: core.Ref(F4_Menu),
	time: core.Time,
) {
	if app == nil || app.renderer == nil || cache == nil || assets == nil || posed == nil {return}
	paused := menu.ptr != nil && menu.ptr.open
	dt := clamp(f32(time.dt), 0.0, 0.05)
	if dt <= 0 {dt = 1.0 / 60.0}
	if !paused {
		cache.anim_time += dt
		if cache.player_speed > 0.25 {
			cache.walk_phase += dt * (cache.player_sprinting ? 1.45 : 1.0)
		}
		if cache.fire_anim > 0 {cache.fire_anim = max(cache.fire_anim - dt, 0)}
		if cache.reload_anim > 0 {cache.reload_anim = max(cache.reload_anim - dt, 0)}
		if cache.bash_anim > 0 {cache.bash_anim = max(cache.bash_anim - dt, 0)}
		if cache.hit_react_anim > 0 {cache.hit_react_anim = max(cache.hit_react_anim - dt, 0)}
	}

	// 1st-person viewmodel weapon rig (sway, ADS aim, fire recoil, reload dip, melee bash)
	if !cache.third_person {
		if transforms != nil && len(cache.weapon_ents) > 0 {
			cam_q := linalg.quaternion_angle_axis_f32(cache.player_world_yaw, {0, 1, 0}) *
				linalg.quaternion_angle_axis_f32(cache.player_cam_pitch, {1, 0, 0})
			sway_x := math.sin(cache.walk_phase * 7.5) * clamp(cache.player_speed / PLAYER_WALK_SPEED, 0, 1) * (cache.player_aiming ? 0.004 : 0.016)
			sway_y := abs(math.cos(cache.walk_phase * 7.5)) * clamp(cache.player_speed / PLAYER_WALK_SPEED, 0, 1) * (cache.player_aiming ? 0.004 : 0.014)
			recoil_z := cache.fire_anim * 0.26
			recoil_p := cache.fire_anim * 0.55
			reload_dip := math.sin(clamp(cache.reload_anim / 1.1, 0, 1) * math.PI) * 0.28
			bash_fwd := math.sin(clamp(cache.bash_anim / 0.30, 0, 1) * math.PI) * 0.24
			// Local offset in camera space (-Z is forward)
			base_off := cache.player_aiming ? [3]f32{0.02, -0.14, -0.36} : [3]f32{0.20, -0.19, -0.44}
			local_off := base_off + {sway_x, -sway_y - reload_dip, recoil_z - bash_fwd}
			wpos := cache.player_cam_pos + linalg.quaternion128_mul_vector3(cam_q, local_off)
			wpn_q := cam_q *
				linalg.quaternion_angle_axis_f32(math.PI * 0.5, {0, 1, 0}) *
				linalg.quaternion_angle_axis_f32(recoil_p - reload_dip * 1.4, {0, 0, 1})
			wrot: mm.Quat
			wrot.x, wrot.y, wrot.z, wrot.w = wpn_q.x, wpn_q.y, wpn_q.z, wpn_q.w
			wscale := cache.weapon_drawn ? [3]f32{0.92, 0.92, 0.92} : [3]f32{0, 0, 0}
			for we in cache.weapon_ents {
				if wtr := core.edit(transforms, we); wtr != nil {
					wtr.position = wpos
					wtr.rotation = wrot
					wtr.scale = wscale
				}
			}
		}
		return
	}

	if len(cache.player_skins) == 0 || len(cache.skeleton.bones) == 0 {return}
	if len(cache.hkx_skel.bones) == 0 || len(cache.anim_idle.blocks) == 0 {return}

	// Sample real Havok .hkx animation state machine (Idle / Walk / Run / Sprint / Sneak / Jump)
	hnb := len(cache.hkx_skel.bones)
	h_pos := make([][3]f32, hnb, context.temp_allocator)
	h_rot := make([]quaternion128, hnb, context.temp_allocator)
	h_scl := make([][3]f32, hnb, context.temp_allocator)

	use_wpn := cache.weapon_drawn && len(cache.anim_wpn_idle.blocks) > 0
	idle_clip := use_wpn ? &cache.anim_wpn_idle : &cache.anim_idle
	if cache.player_crouching && len(cache.anim_sneak_idle.blocks) > 0 {
		idle_clip = &cache.anim_sneak_idle
	}
	walk_clip := (use_wpn && len(cache.anim_wpn_walk.blocks) > 0) ? &cache.anim_wpn_walk : &cache.anim_walk
	if cache.player_crouching && len(cache.anim_sneak_walk.blocks) > 0 {
		walk_clip = &cache.anim_sneak_walk
	}
	run_clip := (use_wpn && len(cache.anim_wpn_run.blocks) > 0) ? &cache.anim_wpn_run : &cache.anim_run
	if cache.player_sprinting && len(cache.anim_sprint.blocks) > 0 {
		run_clip = &cache.anim_sprint
	}

	if !cache.player_grounded && len(cache.anim_jump.blocks) > 0 {
		port.hkx_sample_animation(&cache.anim_jump, &cache.hkx_skel, cache.anim_time, h_pos, h_rot, h_scl)
	} else {
		port.hkx_sample_animation(idle_clip, &cache.hkx_skel, cache.anim_time, h_pos, h_rot, h_scl)
		speed_blend := clamp(cache.player_speed / PLAYER_WALK_SPEED, 0.0, 1.0)
		if speed_blend > 0.02 && len(walk_clip.blocks) > 0 {
			w_pos := make([][3]f32, hnb, context.temp_allocator)
			w_rot := make([]quaternion128, hnb, context.temp_allocator)
			w_scl := make([][3]f32, hnb, context.temp_allocator)
			move_clip := ((cache.player_sprinting || cache.player_speed > PLAYER_WALK_SPEED * 0.85) && len(run_clip.blocks) > 0) ? run_clip : walk_clip
			port.hkx_sample_animation(move_clip, &cache.hkx_skel, cache.walk_phase, w_pos, w_rot, w_scl)
			for i in 0 ..< hnb {
				h_pos[i] = linalg.lerp(h_pos[i], w_pos[i], speed_blend)
				h_rot[i] = nlerp_quat(h_rot[i], w_rot[i], speed_blend)
				h_scl[i] = linalg.lerp(h_scl[i], w_scl[i], speed_blend)
			}
		}
	}

	// Forward kinematics over full skeleton.nif hierarchy (129 bones), driving the 95 matched bones
	// directly from the sampled .hkx tracks and letting *_skin helper children inherit naturally.
	nb := len(cache.skeleton.bones)
	anim_pos := make([][3]f32, nb, context.temp_allocator)
	anim_rot := make([]matrix[3, 3]f32, nb, context.temp_allocator)
	anim_scl := make([]f32, nb, context.temp_allocator)

	for i in 0 ..< nb {
		b := cache.skeleton.bones[i]
		l_pos := b.local_xform.translation
		l_rot := b.local_xform.rotation
		l_scl := b.local_xform.scale > 0 ? b.local_xform.scale : 1.0

		if i < len(cache.nif_to_hkx) {
			hi := cache.nif_to_hkx[i]
			if hi >= 0 && int(hi) < hnb {
				if hi == 0 {
					// Keep Root anchored to player controller collider (ignore root-motion XY drift)
					l_pos = {0, 0, h_pos[hi].z}
				} else {
					l_pos = h_pos[hi]
				}
				l_rot = linalg.matrix3_from_quaternion_f32(h_rot[hi])
				l_scl = (h_scl[hi].x + h_scl[hi].y + h_scl[hi].z) / 3.0
				if l_scl <= 0.01 {l_scl = 1.0}
			}
		}

		if b.parent < 0 {
			anim_pos[i] = l_pos
			anim_rot[i] = l_rot
			anim_scl[i] = l_scl
		} else {
			pi := int(b.parent)
			anim_pos[i] = anim_pos[pi] + anim_scl[pi] * (anim_rot[pi] * l_pos)
			anim_rot[i] = anim_rot[pi] * l_rot
			anim_scl[i] = anim_scl[pi] * l_scl
		}
	}

	// Upload GPU skinning palette for every equipped player mesh
	palette := make([dynamic]matrix[4, 4]f32, 0, 64, context.temp_allocator)
	for &entry in cache.player_skins {
		if len(entry.bones) == 0 || len(entry.influences) == 0 {continue}

		if !entry.attached {
			am := host.assets_mesh(assets, entry.mesh_id)
			if am == nil || am.handle == 0 {continue}
			pose_h, pok := render.posed_acquire_skin(posed, app.renderer, entry.entity, am.handle, entry.influences, u32(len(entry.bones)))
			if !pok {
				fmt.printfln("[f4] skin attach failed for mesh=%v (infs=%d, bones=%d, src_verts=%d)", entry.mesh_id, len(entry.influences), len(entry.bones), am.vertex_count)
				entry.attached = true
				continue
			}
			entry.pose = pose_h
			entry.source = am.handle
			entry.attached = true
		}
		if entry.pose == 0 {continue}

		clear(&palette)
		for b in entry.bones {
			if b.skel_idx < 0 || int(b.skel_idx) >= nb {
				append(&palette, linalg.MATRIX4F32_IDENTITY)
				continue
			}
			si := int(b.skel_idx)
			w_r := anim_rot[si]
			w_t := anim_pos[si]
			m_r := w_r * b.inv_bind_rot
			m_t := w_t + (w_r * b.inv_bind_trans) - b.bind_offset
			append(&palette, fo4_skin_to_mirai_mat4(m_r, m_t))
		}
		_ = render.skin_update(app.renderer, entry.pose, palette[:])
	}

	// Drive attached 3D equipped weapon mesh(es) directly from the animated Weapon bone of skeleton.nif
	if transforms != nil && len(cache.weapon_ents) > 0 && cache.weapon_bone_idx >= 0 && int(cache.weapon_bone_idx) < nb {
		wi := int(cache.weapon_bone_idx)
		wpn_local_pos := fo4_to_mirai_vec(anim_pos[wi]) * FO4_TO_METERS
		wpn_local_rot := fo4_rot3_to_mirai_quat(anim_rot[wi])
		pyq := linalg.quaternion_angle_axis_f32(cache.player_world_yaw, {0, 1, 0})
		wpos := cache.player_world_pos + linalg.quaternion128_mul_vector3(pyq, wpn_local_pos)
		wq := pyq * wpn_local_rot
		wrot: mm.Quat
		wrot.x, wrot.y, wrot.z, wrot.w = wq.x, wq.y, wq.z, wq.w
		wscale := (cache.third_person && cache.weapon_drawn) ? [3]f32{1, 1, 1} : [3]f32{0, 0, 0}
		for we in cache.weapon_ents {
			if wtr := core.edit(transforms, we); wtr != nil {
				wtr.position = wpos
				wtr.rotation = wrot
				wtr.scale = wscale
			}
		}
	}
}
