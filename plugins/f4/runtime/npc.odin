package f4

import "core:fmt"
import "core:math"
import "core:math/linalg"
import "core:strings"
import mixer "mirai:audio"
import "mirai:core"
import render "mirai:engine/render"
import "mirai:host"
import gpu "mirai:render"
import "mirai:std/base"
import mm "mirai:std/math"
import phys "plugins:physics/runtime"
import port "project:plugins/f4/runtime/port"

FO4_PLAYER_FACTION_ID :: u32(0x0001_c21c)

F4_NPC_AI_State :: enum u8 {
	Idle,
	Patrol,
	Chase,
	Attack,
	Dead,
}

F4_NPC_Skin_Entry :: struct {
	npc_entity: core.Entity,
	entity:     core.Entity,
	mesh_id:    base.Asset_Id,
	pose:       gpu.Pose_Handle,
	source:     gpu.Mesh_Handle,
	influences: []gpu.Skin_Influence,
	bones:      []F4_Skin_Bone_Ref,
	attached:   bool,
}

@(private="package")
f4_npc_skins_free :: proc(cache: ^F4_Cache) {
	for &s in cache.npc_skins {
		delete(s.influences)
		delete(s.bones)
	}
	delete(cache.npc_skins)
	cache.npc_skins = nil
}

// Loads NAVM records from currently active cells into cache.active_navms (capped for fast A*).
@(private="package")
npc_load_cell_navmeshes :: proc(cache: ^F4_Cache) {
	if cache == nil || cache.current_cell_id == 0 || cache.navms_loaded_for == cache.current_cell_id {return}
	cache.navms_loaded_for = cache.current_cell_id
	for &nm in cache.active_navms {port.navmesh_destroy(&nm)}
	clear(&cache.active_navms)

	scratch := make([dynamic]u8, 0, 16384, context.temp_allocator)
	for ni in cache.esm.navms {
		if ni.cell_id not_in cache.active_cell_set && ni.cell_id != cache.current_cell_id {continue}
		if len(cache.active_navms) >= 4 {break}
		nrec := cache.esm.records[ni.record_idx]
		if nm, ok := port.esm_decode_navm(&cache.esm, nrec, &scratch); ok && len(nm.triangles) > 0 {
			append(&cache.active_navms, nm)
		}
	}
	if len(cache.active_navms) > 0 {
		fmt.printfln("[f4] loaded %d NAVM navmeshes for active cells", len(cache.active_navms))
	}
}

@(private="package")
npc_find_navmesh_path :: proc(cache: ^F4_Cache, start_mirai, goal_mirai: [3]f32) -> ([][3]f32, bool) {
	if cache == nil || len(cache.active_navms) == 0 {return nil, false}
	s_fo4 := mirai_to_fo4_pos(start_mirai, cache.origin_fo4)
	g_fo4 := mirai_to_fo4_pos(goal_mirai, cache.origin_fo4)
	for &nm in cache.active_navms {
		if pts, ok := port.navmesh_find_path(&nm, s_fo4, g_fo4, 192, context.temp_allocator); ok && len(pts) > 0 {
			out := make([][3]f32, len(pts), context.temp_allocator)
			for p, i in pts {
				out[i] = fo4_to_mirai_pos(p, cache.origin_fo4)
			}
			return out, true
		}
	}
	return nil, false
}

@(private="file")
npc_is_hostile_to_player :: proc(cache: ^F4_Cache, prof: port.NPC_Profile, edid, name: string) -> bool {
	if prof.aggression >= 2 {return true}
	scratch := make([dynamic]u8, 0, 1024, context.temp_allocator)
	for fi in 0 ..< int(prof.faction_count) {
		fid := prof.factions[fi]
		if fid == 0 {continue}
		if rels, ok := port.esm_decode_faction_relations(&cache.esm, fid, &scratch, context.temp_allocator); ok {
			for r in rels {
				if r.faction_id == FO4_PLAYER_FACTION_ID && r.combat_reaction == 1 {
					return true
				}
			}
		}
		if frec, fok := port.esm_find_by_id(&cache.esm, fid); fok {
			fed := strings.to_lower(frec.edid, context.temp_allocator)
			if strings.contains(fed, "raider") || strings.contains(fed, "gunner") ||
				strings.contains(fed, "feralghoul") || strings.contains(fed, "supermutant") ||
				strings.contains(fed, "mirelurk") || strings.contains(fed, "radroach") ||
				strings.contains(fed, "bloatfly") || strings.contains(fed, "molerat") {
				return true
			}
		}
	}
	low := strings.to_lower(edid, context.temp_allocator)
	low_n := strings.to_lower(name, context.temp_allocator)
	for kw in ([?]string{"raider", "gunner", "feral", "supermutant", "mirelurk", "radroach", "bloatfly", "molerat", "bandit"}) {
		if strings.contains(low, kw) || strings.contains(low_n, kw) {return true}
	}
	return false
}

// Spawns pending ACHR NPCs with real TESNPC meshes (head + OTFT/ARMO/ARMA + weapon + GPU .hkx skinning).
@(private="package")
npc_spawn_pending :: proc(
	cache: ^F4_Cache,
	assets: ^host.Assets,
	commands: core.Commands,
) {
	if !cache.world_ready || len(cache.pending_actors) == 0 || cache.npcs_spawned >= NPC_MAX_ACTIVE {return}
	npc_load_cell_navmeshes(cache)

	ri := pop(&cache.pending_actors)
	ref := cache.esm.refs[ri]
	pos := fo4_to_mirai_pos(ref.pos, cache.origin_fo4)
	pos.y += 0.25

	npc_name := "Settler"
	npc_edid := ""
	prof: port.NPC_Profile
	has_prof := false
	if base_rec, ok := port.esm_find_by_id(&cache.esm, ref.base_id); ok {
		npc_edid = base_rec.edid
		if base_rec.full_id != 0 {
			if s, sok := port.strings_lookup(&cache.strings, base_rec.full_id); sok && s != "" {npc_name = s}
		}
		if npc_name == "Settler" && base_rec.full_text != "" {npc_name = base_rec.full_text}
		if npc_name == "Settler" && base_rec.edid != "" {npc_name = base_rec.edid}
		scratch := make([dynamic]u8, 0, 4096, context.temp_allocator)
		prof, has_prof = port.esm_decode_npc_profile(&cache.esm, base_rec, &scratch)
	}

	hostile := npc_is_hostile_to_player(cache, prof, npc_edid, npc_name)
	hp := f32(55.0 + f32(max(prof.level, 1)) * 8.0)

	e := core.commands_create(commands)
	core.commands_add(commands, e, core.Transient{})
	core.commands_add(commands, e, core.Transform{
		position = pos,
		rotation = transmute(mm.Quat)[4]f32{0, 0, 0, 1},
		scale    = {1, 1, 1},
	})
	core.commands_add(commands, e, phys.character_default())
	core.commands_add(commands, e, phys.collider_character(0.38, 1.8))
	core.commands_add(commands, e, phys.Character_Move{})

	npc := F4_NPC{
		form_id       = ref.form_id,
		base_id       = ref.base_id,
		health        = hp,
		max_health    = hp,
		level         = max(prof.level, 1),
		is_female     = prof.is_female,
		is_hostile    = hostile,
		ai_state      = .Patrol,
		home_pos      = pos,
		alive         = true,
		has_weapon    = prof.weapon_id != 0 || hostile,
		weapon_id     = prof.weapon_id,
		weapon_damage = hostile ? f32(8.0 + f32(prof.level) * 1.2) : 6.0,
		weapon_range  = 24.0,
	}
	base.text_set(npc.name[:], npc_name)
	core.commands_add(commands, e, npc)
	append(&cache.spawned_ents, e)
	cache.npcs_spawned += 1

	// Build real TESNPC 3D visual meshes (head + OTFT ARMO/ARMA outfit + weapon) with GPU .hkx skinning
	vis_built := false
	if assets != nil && f4_ensure_player_skeleton(cache) {
		paths := make([dynamic]string, 0, 6, context.temp_allocator)
		append(&paths, prof.is_female ? "meshes/actors/character/characterassets/basefemalehead.nif" : "meshes/actors/character/characterassets/basemalehead.nif")
		added_body := false
		if has_prof && prof.outfit_id != 0 {
			scratch := make([dynamic]u8, 0, 2048, context.temp_allocator)
			if armos, aok := port.esm_decode_outfit_armors(&cache.esm, prof.outfit_id, &scratch, context.temp_allocator); aok {
				for aid in armos {
					arec, ok := port.esm_find_by_id(&cache.esm, aid)
					if !ok || arec.kind != port.TAG_ARMO {continue}
					for mid_id in arec.arma_ids {
						if mid_id == 0 {continue}
						arma, arm_ok := port.esm_find_by_id(&cache.esm, mid_id)
						if !arm_ok || arma.kind != port.TAG_ARMA {continue}
						mp := prof.is_female && arma.female_model != "" ? arma.female_model : arma.model_path
						if mp == "" {continue}
						low_mp := strings.to_lower(mp, context.temp_allocator)
						if strings.contains(low_mp, "dog.nif") || strings.contains(low_mp, "supermutant") {continue}
						append(&paths, mp)
						added_body = true
						break
					}
					if len(paths) >= 4 {break}
				}
			}
		}
		if !added_body {
			append(&paths, prof.is_female ? "meshes/clothes/vault111suit/femalevault111suit.nif" : "meshes/clothes/vault111suit/vault111suit.nif")
		}

		vis_ents := make([dynamic]core.Entity, 0, len(paths))
		for p in paths {
			mid, infs, bones, sok := load_player_skinned_mesh(cache, assets, p)
			if !sok {continue}
			ve := core.commands_create(commands)
			core.commands_add(commands, ve, core.Transient{})
			core.commands_add(commands, ve, core.Transform{
				position = pos + {0, 1.66, 0},
				rotation = transmute(mm.Quat)[4]f32{0, 0, 0, 1},
				scale    = {1, 1, 1},
			})
			core.commands_add(commands, ve, render.Mesh_Renderer{
				mesh    = mid,
				shape   = .None,
				shadows = true,
			})
			append(&vis_ents, ve)
			append(&cache.npc_skins, F4_NPC_Skin_Entry{
				npc_entity = e,
				entity     = ve,
				mesh_id    = mid,
				influences = infs,
				bones      = bones,
			})
			vis_built = true
		}
		if len(vis_ents) > 0 {
			cache.npc_visuals[e] = vis_ents
		} else {
			delete(vis_ents)
		}

		// Attach NPC held weapon mesh if NPC has a WEAP
		wid := prof.weapon_id != 0 ? prof.weapon_id : (hostile ? FO4_PISTOL10_ID : u32(0))
		if wid != 0 {
			if wrec, wok := port.esm_find_by_id(&cache.esm, wid); wok && wrec.kind == port.TAG_WEAP {
				wscratch := make([dynamic]u8, 0, 2048, context.temp_allocator)
				wpn_mp := ""
				if omods, ook := port.esm_decode_weap_default_omods(&cache.esm, wrec, &wscratch, context.temp_allocator); ook {
					for oid in omods {
						if orec, orok := port.esm_find_by_id(&cache.esm, oid); orok && orec.model_path != "" {
							wpn_mp = orec.model_path
							break
						}
					}
				}
				if wpn_mp == "" {wpn_mp = wrec.model_path}
				if wpn_mp != "" {
					wbudget := 4
					if wmid, ready := get_or_load_nif_mesh(cache, assets, wpn_mp, &wbudget); ready && wmid != {} {
						we := core.commands_create(commands)
						core.commands_add(commands, we, core.Transient{})
						core.commands_add(commands, we, core.Transform{
							position = pos + {0, 1.25, 0},
							rotation = transmute(mm.Quat)[4]f32{0, 0, 0, 1},
							scale    = {1, 1, 1},
						})
						core.commands_add(commands, we, render.Mesh_Renderer{
							mesh    = wmid,
							shape   = .None,
							shadows = true,
						})
						warr := make([dynamic]core.Entity, 0, 1)
						append(&warr, we)
						cache.npc_weapons[e] = warr
					}
				}
			}
		}
	}

	if !vis_built {
		// Fallback capsule only if NIF meshes could not be built
		core.commands_add(commands, e, render.Mesh_Renderer{
			shape    = .Capsule,
			material = cache.npc_mat,
			shadows  = true,
		})
	}
}

@(private="package")
npc_tick_ai :: proc(
	cache: ^F4_Cache,
	commands: core.Commands,
	p: ^F4_Player,
	player_ent: core.Entity,
	player_pos: [3]f32,
	npcs: ^core.Table(F4_NPC),
	transforms: ^core.Table(core.Transform),
	char_moves: ^core.Table(phys.Character_Move),
	m: ^mixer.Mixer,
	dt: f32,
) {
	if cache == nil || npcs == nil {return}
	max_stealth := i32(0) // 0=HIDDEN, 1=CAUTION, 2=DANGER
	vats_scale := cache.vats.active ? f32(0.15) : f32(1.0)
	adt := dt * vats_scale

	nit := core.rows(npcs)
	for ne, _ in core.each(&nit) {
		npc := core.edit(npcs, ne)
		if npc == nil {continue}
		cm := core.edit(char_moves, ne)
		cur_pos := npc.home_pos
		if tr, ok := core.get(transforms, ne); ok {cur_pos = tr.position}

		if !npc.alive {
			npc.ai_state = .Dead
			if cm != nil {cm.value.ground = {}}
			continue
		}

		npc.anim_time += adt
		if npc.fire_cooldown > 0 {npc.fire_cooldown = max(npc.fire_cooldown - adt, 0)}
		if npc.path_timer > 0 {npc.path_timer = max(npc.path_timer - adt, 0)}

		to_player := player_pos - cur_pos
		dist := linalg.length(to_player)
		detect_range := cache.player_crouching ? f32(14.0) : f32(28.0)
		if cache.last_player_shot_s < 2.5 {detect_range = 42.0}

		if npc.is_hostile {
			if dist < detect_range {
				rate := cache.player_crouching ? f32(0.45) : f32(1.1)
				if cache.last_player_shot_s < 2.0 {rate = 3.0}
				npc.alert_level = min(npc.alert_level + rate * adt, 1.0)
			} else {
				npc.alert_level = max(npc.alert_level - 0.25 * adt, 0.0)
			}
			if npc.alert_level >= 0.85 {
				max_stealth = max(max_stealth, 2)
				npc.ai_state = dist <= npc.weapon_range * 0.75 ? .Attack : .Chase
			} else if npc.alert_level >= 0.25 {
				max_stealth = max(max_stealth, 1)
				npc.ai_state = .Chase
			} else {
				npc.ai_state = .Patrol
			}
		}

		move_dir := [3]f32{}
		move_speed := NPC_PATROL_SPEED
		face_dir := [3]f32{}

		switch npc.ai_state {
		case .Idle, .Dead:
			move_speed = 0
		case .Patrol:
			// Use NAVM A* waypoints when available, else gentle patrol loop around home_pos
			if npc.wp_count == 0 && npc.path_timer <= 0 && len(cache.active_navms) > 0 {
				npc.path_timer = 4.0
				npc.patrol_angle += 1.7
				goal := npc.home_pos + {math.cos(npc.patrol_angle) * 7.0, 0, math.sin(npc.patrol_angle) * 7.0}
				if wps, ok := npc_find_navmesh_path(cache, cur_pos, goal); ok {
					cnt := min(len(wps), len(npc.waypoints))
					for i in 0 ..< cnt {npc.waypoints[i] = wps[i]}
					npc.wp_count = i32(cnt)
					npc.wp_idx = 0
				}
			}
			target: [3]f32
			if npc.wp_count > 0 && npc.wp_idx < npc.wp_count {
				target = npc.waypoints[npc.wp_idx]
				if linalg.length((target - cur_pos).xz) < 1.1 {
					npc.wp_idx += 1
					if npc.wp_idx >= npc.wp_count {npc.wp_count = 0}
				}
			} else {
				npc.patrol_angle += adt * 0.45
				target = npc.home_pos + {math.cos(npc.patrol_angle) * NPC_PATROL_RADIUS, 0, math.sin(npc.patrol_angle) * NPC_PATROL_RADIUS}
			}
			delta := target - cur_pos
			delta.y = 0
			move_dir = linalg.normalize0(delta)
			face_dir = move_dir
		case .Chase:
			move_speed = NPC_PATROL_SPEED * 2.1
			if npc.path_timer <= 0 && len(cache.active_navms) > 0 {
				npc.path_timer = 1.2
				if wps, ok := npc_find_navmesh_path(cache, cur_pos, player_pos); ok {
					cnt := min(len(wps), len(npc.waypoints))
					for i in 0 ..< cnt {npc.waypoints[i] = wps[i]}
					npc.wp_count = i32(cnt)
					npc.wp_idx = 0
				}
			}
			target := player_pos
			if npc.wp_count > 0 && npc.wp_idx < npc.wp_count {
				target = npc.waypoints[npc.wp_idx]
				if linalg.length((target - cur_pos).xz) < 1.2 {npc.wp_idx += 1}
			}
			delta := target - cur_pos
			delta.y = 0
			move_dir = linalg.normalize0(delta)
			face_dir = linalg.normalize0([3]f32{to_player.x, 0, to_player.z})
		case .Attack:
			// Strafe lightly for cover and fire real projectiles at the player
			face_dir = linalg.normalize0([3]f32{to_player.x, 0, to_player.z})
			strafe := [3]f32{-face_dir.z, 0, face_dir.x} * math.sin(npc.anim_time * 1.4)
			move_dir = linalg.normalize0(strafe)
			move_speed = NPC_PATROL_SPEED * 0.9
			if npc.fire_cooldown <= 0 && dist <= npc.weapon_range {
				npc.fire_cooldown = 1.35
				aim_dir := linalg.normalize0((player_pos + {0, 1.25, 0}) - (cur_pos + {0, 1.35, 0}))
				combat_spawn_projectile(
					cache, commands,
					cur_pos + {0, 1.35, 0} + aim_dir * 0.6, aim_dir,
					55.0, 0.0, npc.weapon_damage, 0, 0,
					from_player = false, is_beam = false, is_crit = false,
					part = .Torso, source = ne,
				)
				if m != nil && cache.sound_fire_pistol != {} {mixer.voice_play(m, cache.sound_fire_pistol)}
			}
		}

		npc.speed = linalg.length(move_dir) * move_speed
		if linalg.length2(face_dir) > 1e-4 {
			npc.yaw = math.atan2(-face_dir.x, -face_dir.z)
		}
		if cm != nil {
			cm.value.ground = {velocity = move_dir * move_speed, force = 900}
			cm.value.yaw = npc.yaw
			cm.value.pace = vats_scale
		}
	}
	cache.stealth_state = max_stealth
	_ = p
	_ = player_ent
}

// Synchronizes NPC 3D visual meshes & evaluates GPU .hkx skinning for live nearby NPCs.
@(step="frame")
f4_npc_animate :: proc(
	app: ^host.App,
	cache: ^F4_Cache,
	assets: ^host.Assets,
	posed: ^render.Posed_Meshes,
	npcs: ^core.Table(F4_NPC, .Read),
	transforms: ^core.Table(core.Transform),
	menu: core.Ref(F4_Menu),
) {
	if app == nil || app.renderer == nil || cache == nil || assets == nil || posed == nil || npcs == nil {return}
	if len(cache.npc_visuals) == 0 || len(cache.skeleton.bones) == 0 || len(cache.hkx_skel.bones) == 0 {return}
	if menu.ptr != nil && menu.ptr.open {return}

	hnb := len(cache.hkx_skel.bones)
	nb := len(cache.skeleton.bones)
	h_pos := make([][3]f32, hnb, context.temp_allocator)
	h_rot := make([]quaternion128, hnb, context.temp_allocator)
	h_scl := make([][3]f32, hnb, context.temp_allocator)
	w_pos := make([][3]f32, hnb, context.temp_allocator)
	w_rot := make([]quaternion128, hnb, context.temp_allocator)
	w_scl := make([][3]f32, hnb, context.temp_allocator)
	anim_pos := make([][3]f32, nb, context.temp_allocator)
	anim_rot := make([]matrix[3, 3]f32, nb, context.temp_allocator)
	anim_scl := make([]f32, nb, context.temp_allocator)
	palette := make([dynamic]matrix[4, 4]f32, 0, 64, context.temp_allocator)

	for ne, vis_ents in cache.npc_visuals {
		npc, nok := core.get(npcs, ne)
		if !nok {continue}
		ntr, tok := core.get(transforms, ne)
		if !tok {continue}

		// Sync visual entity transforms (lying flat when dead, upright when alive)
		nyq := linalg.quaternion_angle_axis_f32(npc.yaw, {0, 1, 0})
		if !npc.alive {
			nyq = nyq * linalg.quaternion_angle_axis_f32(math.PI * 0.5, {1, 0, 0})
		}
		nrot: mm.Quat
		nrot.x, nrot.y, nrot.z, nrot.w = nyq.x, nyq.y, nyq.z, nyq.w
		vpos := npc.alive ? ntr.position + {0, 1.66, 0} : ntr.position + {0, 0.25, 0}
		for ve in vis_ents {
			if vtr := core.edit(transforms, ve); vtr != nil {
				vtr.position = vpos
				vtr.rotation = nrot
			}
		}

		// Skip expensive skin evaluation for distant or dead NPCs
		if !npc.alive || linalg.distance(ntr.position, cache.player_world_pos) > 45.0 {continue}

		use_wpn := npc.has_weapon && len(cache.anim_wpn_idle.blocks) > 0
		idle_clip := use_wpn ? &cache.anim_wpn_idle : &cache.anim_idle
		walk_clip := (use_wpn && len(cache.anim_wpn_walk.blocks) > 0) ? &cache.anim_wpn_walk : &cache.anim_walk
		if len(idle_clip.blocks) == 0 {continue}

		port.hkx_sample_animation(idle_clip, &cache.hkx_skel, npc.anim_time, h_pos, h_rot, h_scl)
		spd_b := clamp(npc.speed / NPC_PATROL_SPEED, 0.0, 1.0)
		if spd_b > 0.05 && len(walk_clip.blocks) > 0 {
			port.hkx_sample_animation(walk_clip, &cache.hkx_skel, npc.anim_time, w_pos, w_rot, w_scl)
			for i in 0 ..< hnb {
				h_pos[i] = linalg.lerp(h_pos[i], w_pos[i], spd_b)
				h_rot[i] = nlerp_quat(h_rot[i], w_rot[i], spd_b)
				h_scl[i] = linalg.lerp(h_scl[i], w_scl[i], spd_b)
			}
		}

		for i in 0 ..< nb {
			b := cache.skeleton.bones[i]
			l_pos := b.local_xform.translation
			l_rot := b.local_xform.rotation
			l_scl := b.local_xform.scale > 0 ? b.local_xform.scale : 1.0
			if i < len(cache.nif_to_hkx) {
				hi := cache.nif_to_hkx[i]
				if hi >= 0 && int(hi) < hnb {
					l_pos = hi == 0 ? [3]f32{0, 0, h_pos[hi].z} : h_pos[hi]
					l_rot = linalg.matrix3_from_quaternion_f32(h_rot[hi])
					l_scl = (h_scl[hi].x + h_scl[hi].y + h_scl[hi].z) / 3.0
					if l_scl <= 0.01 {l_scl = 1.0}
				}
			}
			if b.parent < 0 {
				anim_pos[i], anim_rot[i], anim_scl[i] = l_pos, l_rot, l_scl
			} else {
				pi := int(b.parent)
				anim_pos[i] = anim_pos[pi] + anim_scl[pi] * (anim_rot[pi] * l_pos)
				anim_rot[i] = anim_rot[pi] * l_rot
				anim_scl[i] = anim_scl[pi] * l_scl
			}
		}

		for &entry in cache.npc_skins {
			if entry.npc_entity != ne || len(entry.bones) == 0 || len(entry.influences) == 0 {continue}
			if !entry.attached {
				am := host.assets_mesh(assets, entry.mesh_id)
				if am == nil || am.handle == 0 {continue}
				pose_h, pok := render.posed_acquire_skin(posed, app.renderer, entry.entity, am.handle, entry.influences, u32(len(entry.bones)))
				entry.attached = true
				if !pok {continue}
				entry.pose = pose_h
				entry.source = am.handle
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

		// Sync NPC held weapon transform to animated Weapon bone
		if wents, wok := cache.npc_weapons[ne]; wok && cache.weapon_bone_idx >= 0 && int(cache.weapon_bone_idx) < nb {
			wi := int(cache.weapon_bone_idx)
			wlp := fo4_to_mirai_vec(anim_pos[wi]) * FO4_TO_METERS
			wlr := fo4_rot3_to_mirai_quat(anim_rot[wi])
			wpos := ntr.position + linalg.quaternion128_mul_vector3(nyq, wlp)
			wq := nyq * wlr
			wrot: mm.Quat
			wrot.x, wrot.y, wrot.z, wrot.w = wq.x, wq.y, wq.z, wq.w
			for we in wents {
				if wtr := core.edit(transforms, we); wtr != nil {
					wtr.position = wpos
					wtr.rotation = wrot
					wtr.scale = npc.alive ? [3]f32{1, 1, 1} : [3]f32{0, 0, 0}
				}
			}
		}
	}
}
