package f4

import "core:fmt"
import "core:math"
import "core:math/linalg"
import "core:strings"
import mixer "mirai:audio"
import "mirai:asset"
import "mirai:core"
import render "mirai:engine/render"
import "mirai:host"
import "mirai:std/base"
import mm "mirai:std/math"
import phys "plugins:physics/runtime"
import port "project:plugins/f4/runtime/port"

F4_Body_Part :: enum u8 {
	Head,
	Torso,
	LArm,
	RArm,
	LLeg,
	RLeg,
}

F4_Weapon_Category :: enum u8 {
	Pistol,
	Rifle,
	Laser,
	Melee,
	Explosive,
}

F4_Weapon_Runtime :: struct {
	weapon_id:    u32,
	ammo_id:      u32,
	damage:       f32,
	fire_delay:   f32,
	mag_size:     i32,
	max_range:    f32,
	ap_cost:      f32,
	crit_mult:    f32,
	proj_speed:   f32,
	proj_gravity: f32,
	expl_radius:  f32,
	expl_damage:  f32,
	is_beam:      bool,
	is_explosive: bool,
	is_melee:     bool,
	is_auto:      bool,
	category:     F4_Weapon_Category,
}

F4_Projectile :: struct {
	entity:      core.Entity,
	pos:         [3]f32,
	vel:         [3]f32,
	gravity:     f32,
	damage:      f32,
	expl_radius: f32,
	expl_damage: f32,
	life:        f32,
	from_player: bool,
	is_beam:     bool,
	is_crit:     bool,
	body_part:   F4_Body_Part,
	source:      core.Entity,
}

F4_Vats_State :: struct {
	active:        bool,
	target:        core.Entity,
	part:          F4_Body_Part,
	queued:        [8]F4_Body_Part,
	queued_count:  i32,
	executing:     bool,
	exec_timer:    f32,
	crit_meter:    f32, // 0.0 .. 1.0
	use_crit_next: bool,
}

@(private="package")
combat_vats_part_name :: proc(part: F4_Body_Part) -> string {
	switch part {
	case .Head:  return "HEAD"
	case .Torso: return "TORSO"
	case .LArm:  return "L.ARM"
	case .RArm:  return "R.ARM"
	case .LLeg:  return "L.LEG"
	case .RLeg:  return "R.LEG"
	}
	return "TORSO"
}

@(private="package")
combat_vats_part_mult :: proc(part: F4_Body_Part) -> f32 {
	switch part {
	case .Head:  return 2.0
	case .Torso: return 1.0
	case .LArm, .RArm, .LLeg, .RLeg: return 0.8
	}
	return 1.0
}

@(private="package")
combat_vats_part_height_offset :: proc(part: F4_Body_Part) -> f32 {
	switch part {
	case .Head:  return 1.58
	case .Torso: return 1.15
	case .LArm, .RArm: return 1.10
	case .LLeg, .RLeg: return 0.55
	}
	return 1.15
}

@(private="package")
combat_vats_hit_chance :: proc(dist, perception: f32, part: F4_Body_Part, crouched: bool) -> i32 {
	base_pct := f32(82.0) + (perception - 5.0) * 4.5 - dist * 1.45
	if crouched {base_pct += 6.0}
	switch part {
	case .Head:  base_pct -= 24.0
	case .Torso: base_pct += 10.0
	case .LArm, .RArm: base_pct -= 10.0
	case .LLeg, .RLeg: base_pct -= 8.0
	}
	return i32(clamp(math.round(base_pct), 5.0, 95.0))
}

@(private="package")
combat_sync_weapon_stats :: proc(cache: ^F4_Cache) {
	if cache == nil {return}
	wid := cache.equipped_weapon_id
	if wid == 0 && cache.rpg.initialized {
		for it in cache.rpg.items {
			if it.equipped && it.kind == port.TAG_WEAP {
				wid = it.form_id
				break
			}
		}
	}
	if cache.weapon_rt.weapon_id == wid && wid != 0 {return}

	rt := F4_Weapon_Runtime{
		weapon_id  = wid,
		damage     = 20.0,
		fire_delay = 0.25,
		mag_size   = PLAYER_MAG_SIZE,
		max_range  = PLAYER_FIRE_DIST,
		ap_cost    = 25.0,
		crit_mult  = 2.0,
		proj_speed = 95.0,
		category   = .Pistol,
	}

	if wid != 0 {
		if rec, rok := port.esm_find_by_id(&cache.esm, wid); rok && rec.kind == port.TAG_WEAP {
			scratch := make([dynamic]u8, 0, 4096, context.temp_allocator)
			if ws, wok := port.esm_decode_weapon_stats(&cache.esm, rec, &scratch); wok {
				rt.ammo_id = ws.ammo_id
				rt.damage = max(ws.damage, 8.0)
				rt.fire_delay = clamp(ws.attack_delay, 0.08, 2.0)
				rt.mag_size = clamp(ws.mag_capacity, 1, 200)
				rt.max_range = clamp(ws.max_range, 12.0, 160.0)
				rt.ap_cost = clamp(ws.ap_cost, 10.0, 65.0)
				rt.crit_mult = clamp(ws.crit_mult, 1.5, 4.0)
				rt.is_auto = ws.is_automatic
				rt.is_melee = ws.is_melee
				if ws.proj_id != 0 {
					if prec, pok := port.esm_find_by_id(&cache.esm, ws.proj_id); pok {
						if pr, dok := port.esm_decode_proj(&cache.esm, prec, &scratch); dok {
							rt.is_beam = pr.is_beam
							rt.is_explosive = pr.is_explosive
							if pr.speed > 50.0 {
								rt.proj_speed = clamp(pr.speed * FO4_TO_METERS, 24.0, 180.0)
							}
							rt.proj_gravity = clamp(pr.gravity, 0.0, 2.0) * 9.81
							if pr.explosion_id != 0 {
								if erec, eok := port.esm_find_by_id(&cache.esm, pr.explosion_id); eok {
									if ex, xok := port.esm_decode_expl(&cache.esm, erec, &scratch); xok {
										rt.expl_radius = clamp(ex.radius * FO4_TO_METERS, 2.0, 14.0)
										rt.expl_damage = max(ex.damage, rt.damage)
									}
								}
							}
						}
					}
				}
			}
			low := strings.to_lower(rec.edid, context.temp_allocator)
			switch {
			case rt.is_melee:
				rt.category = .Melee
			case rt.is_beam || strings.contains(low, "laser") || strings.contains(low, "plasma") || strings.contains(low, "institute"):
				rt.category = .Laser
				rt.is_beam = true
			case rt.is_explosive || strings.contains(low, "missile") || strings.contains(low, "fatman") || strings.contains(low, "grenade"):
				rt.category = .Explosive
				rt.is_explosive = true
				if rt.expl_radius <= 0 {rt.expl_radius = 5.5; rt.expl_damage = max(rt.damage, 65.0)}
			case strings.contains(low, "rifle") || strings.contains(low, "shotgun") || strings.contains(low, "submachine") || strings.contains(low, "minigun"):
				rt.category = .Rifle
			case:
				rt.category = .Pistol
			}
		}
	}
	cache.weapon_rt = rt
}

@(private="package")
combat_ensure_materials :: proc(cache: ^F4_Cache, assets: ^host.Assets) {
	if cache == nil || assets == nil {return}
	if cache.proj_mat == {} {
		info := asset.MATERIAL_DEFAULTS
		info.base_color = {1.0, 0.85, 0.25}
		info.emission = {3.5, 2.6, 0.6}
		info.roughness = 0.2
		if m, ok := host.assets_material_generate(assets, info); ok {cache.proj_mat = m}
	}
	if cache.laser_mat == {} {
		info := asset.MATERIAL_DEFAULTS
		info.base_color = {1.0, 0.15, 0.1}
		info.emission = {6.0, 0.5, 0.2}
		info.roughness = 0.1
		if m, ok := host.assets_material_generate(assets, info); ok {cache.laser_mat = m}
	}
	if cache.grenade_mat == {} {
		info := asset.MATERIAL_DEFAULTS
		info.base_color = {0.22, 0.30, 0.18}
		info.roughness = 0.55
		info.metallic = 0.5
		if m, ok := host.assets_material_generate(assets, info); ok {cache.grenade_mat = m}
	}
}

@(private="package")
combat_ensure_sfx :: proc(cache: ^F4_Cache, m: ^mixer.Mixer) {
	if cache == nil || m == nil || len(cache.vfs.index) == 0 {return}
	load_sfx :: proc(cache: ^F4_Cache, m: ^mixer.Mixer, req1: string, req2 := "", avoid1 := "", avoid2 := "") -> mixer.Sound {
		for path, _ in cache.vfs.index {
			if !strings.contains(path, req1) {continue}
			if req2 != "" && !strings.contains(path, req2) {continue}
			if avoid1 != "" && strings.contains(path, avoid1) {continue}
			if avoid2 != "" && strings.contains(path, avoid2) {continue}
			if !strings.has_suffix(path, ".wav") && !strings.has_suffix(path, ".xwm") {continue}
			raw, rok := port.vfs_read(&cache.vfs, path, context.temp_allocator)
			if !rok {continue}
			pcm, ch, sr, dok := port.audio_decode_pcm(raw, context.temp_allocator)
			if !dok || len(pcm) == 0 {continue}
			if snd, err := mixer.sound_create(m, pcm, ch, sr); err == .None {return snd}
		}
		return {}
	}
	if cache.sound_fire_pistol == {} {
		cache.sound_fire_pistol = load_sfx(cache, m, "sound/fx/wpn/pistol", "_fire_2d", "tail", "dist")
		if cache.sound_fire_pistol == {} {cache.sound_fire_pistol = cache.sound_fire}
	}
	if cache.sound_fire_rifle == {} {
		cache.sound_fire_rifle = load_sfx(cache, m, "sound/fx/wpn/rifle", "_fire_2d", "tail", "dist")
		if cache.sound_fire_rifle == {} {cache.sound_fire_rifle = cache.sound_fire}
	}
	if cache.sound_fire_laser == {} {
		cache.sound_fire_laser = load_sfx(cache, m, "sound/fx/wpn/laser", "fire", "tail", "dist")
		if cache.sound_fire_laser == {} {cache.sound_fire_laser = cache.sound_fire}
	}
	if cache.sound_reload == {} {
		cache.sound_reload = load_sfx(cache, m, "sound/fx/wpn/", "reload", "npc", "tail")
		if cache.sound_reload == {} {cache.sound_reload = cache.sound_ui}
	}
	if cache.sound_impact == {} {
		cache.sound_impact = load_sfx(cache, m, "sound/fx/imp/", "flesh", "tail", "dist")
		if cache.sound_impact == {} {cache.sound_impact = load_sfx(cache, m, "sound/fx/phy/", "impact")}
	}
	if cache.sound_explosion == {} {
		cache.sound_explosion = load_sfx(cache, m, "sound/fx/wpn/", "explosion", "dist", "tail")
		if cache.sound_explosion == {} {cache.sound_explosion = cache.sound_fire}
	}
	if cache.sound_footstep == {} {
		cache.sound_footstep = load_sfx(cache, m, "sound/fx/fst/", "dirt", "run", "powerarmor")
		if cache.sound_footstep == {} {cache.sound_footstep = load_sfx(cache, m, "sound/fx/fst/", "", "powerarmor")}
	}
	if cache.sound_melee == {} {
		cache.sound_melee = load_sfx(cache, m, "sound/fx/wpn/", "swing", "tail")
		if cache.sound_melee == {} {cache.sound_melee = cache.sound_impact}
	}
}

@(private="package")
combat_play_weapon_sfx :: proc(cache: ^F4_Cache, m: ^mixer.Mixer) {
	if cache == nil || m == nil {return}
	snd := cache.sound_fire
	switch cache.weapon_rt.category {
	case .Pistol:    if cache.sound_fire_pistol != {} {snd = cache.sound_fire_pistol}
	case .Rifle:     if cache.sound_fire_rifle != {} {snd = cache.sound_fire_rifle}
	case .Laser:     if cache.sound_fire_laser != {} {snd = cache.sound_fire_laser}
	case .Melee:     if cache.sound_melee != {} {snd = cache.sound_melee}
	case .Explosive: if cache.sound_explosion != {} {snd = cache.sound_explosion}
	}
	if snd != {} {mixer.voice_play(m, snd)}
}

@(private="package")
combat_damage_player :: proc(cache: ^F4_Cache, p: ^F4_Player, raw_dmg: f32, hud: ^F4_HUD, attacker_name: string) {
	if cache == nil || p == nil || raw_dmg <= 0 {return}
	dr := cache.rpg.initialized ? rpg_av_max(&cache.rpg, .DamageResist) : 0.0
	mitigated := raw_dmg * (100.0 / (100.0 + max(dr, 0.0)))
	if cache.rpg.initialized {
		cache.rpg.avs[.Health].damage += mitigated
		p.health = rpg_av_current(&cache.rpg, .Health)
	} else {
		p.health = max(p.health - mitigated, 0)
	}
	cache.hit_react_anim = 0.28
	if hud != nil {
		if p.health <= 0 {
			base.text_set(hud.notification[:], fmt.tprintf("Killed by %s — respawned!", attacker_name))
			// Recover cleanly so demo stays playable
			if cache.rpg.initialized {cache.rpg.avs[.Health].damage = 0}
			p.health = p.max_health
		} else {
			base.text_set(hud.notification[:], fmt.tprintf("%s hit you (-%.0f HP)", attacker_name, mitigated))
		}
	}
}

@(private="package")
combat_damage_npc :: proc(
	cache: ^F4_Cache,
	p: ^F4_Player,
	npc: ^F4_NPC,
	raw_dmg: f32,
	part: F4_Body_Part,
	is_crit: bool,
	hud: ^F4_HUD,
	m: ^mixer.Mixer,
) {
	if cache == nil || npc == nil || !npc.alive {return}
	mult := combat_vats_part_mult(part) * rpg_damage_multiplier(&cache.rpg)
	if is_crit {mult *= max(cache.weapon_rt.crit_mult, 2.0)}
	dmg := raw_dmg * mult
	npc.health = max(npc.health - dmg, 0)
	npc.is_hostile = true
	npc.alert_level = 1.0
	npc.ai_state = .Chase
	if p != nil {p.hits += 1}
	if m != nil && cache.sound_impact != {} {mixer.voice_play(m, cache.sound_impact)}

	if npc.health <= 0 {
		npc.alive = false
		npc.ai_state = .Dead
		xp_gain := f32(25.0 + f32(max(npc.level, 1)) * 6.0)
		leveled := rpg_add_xp(&cache.rpg, xp_gain)
		if hud != nil {
			if leveled {
				base.text_set(hud.notification[:], fmt.tprintf("LEVEL UP! Level %d (+%.0f XP)", cache.rpg.level, xp_gain))
			} else {
				base.text_set(hud.notification[:], fmt.tprintf("Defeated %s (+%.0f XP)", base.text_get(npc.name[:]), xp_gain))
			}
		}
	} else if hud != nil {
		crit_tag := is_crit ? "CRITICAL! " : ""
		base.text_set(hud.notification[:], fmt.tprintf("%sHit %s [%s] -%.0f (%.0f HP)",
			crit_tag, base.text_get(npc.name[:]), combat_vats_part_name(part), dmg, npc.health))
	}
}

@(private="package")
combat_apply_explosion :: proc(
	cache: ^F4_Cache,
	center: [3]f32,
	radius, damage: f32,
	from_player: bool,
	p: ^F4_Player,
	player_pos: [3]f32,
	npcs: ^core.Table(F4_NPC),
	transforms: ^core.Table(core.Transform),
	hud: ^F4_HUD,
	m: ^mixer.Mixer,
) {
	if m != nil && cache.sound_explosion != {} {mixer.voice_play(m, cache.sound_explosion)}
	hits := 0
	nit := core.rows(npcs)
	for ne, _ in core.each(&nit) {
		npc := core.edit(npcs, ne)
		if npc == nil || !npc.alive {continue}
		ntr, tok := core.get(transforms, ne)
		if !tok {continue}
		d := linalg.distance(ntr.position + {0, 1.0, 0}, center)
		if d <= radius {
			falloff := clamp(1.0 - d / max(radius, 0.1), 0.2, 1.0)
			combat_damage_npc(cache, p, npc, damage * falloff, .Torso, false, hud, nil)
			hits += 1
		}
	}
	pd := linalg.distance(player_pos + {0, 1.0, 0}, center)
	if pd <= radius {
		falloff := clamp(1.0 - pd / max(radius, 0.1), 0.2, 1.0)
		combat_damage_player(cache, p, damage * falloff * (from_player ? 0.5 : 1.0), hud, "Explosion")
	} else if from_player && hits == 0 && hud != nil {
		base.text_set(hud.notification[:], "Explosion detonated")
	}
}

@(private="package")
combat_spawn_projectile :: proc(
	cache: ^F4_Cache,
	commands: core.Commands,
	origin, dir: [3]f32,
	speed, gravity, damage, expl_radius, expl_damage: f32,
	from_player, is_beam, is_crit: bool,
	part: F4_Body_Part,
	source: core.Entity,
) {
	if cache == nil || len(cache.projectiles) >= 64 {return}
	mat := is_beam ? cache.laser_mat : (expl_radius > 0 && gravity > 0 ? cache.grenade_mat : cache.proj_mat)
	if mat == {} {mat = cache.fallback_mat}

	scl := is_beam ? [3]f32{0.03, 0.03, 0.85} : (expl_radius > 0 && gravity > 0 ? [3]f32{0.11, 0.11, 0.11} : [3]f32{0.04, 0.04, 0.35})
	yaw := math.atan2(-dir.x, -dir.z)
	pitch := math.asin(clamp(dir.y, -0.99, 0.99))
	q := linalg.quaternion_angle_axis_f32(yaw, {0, 1, 0}) * linalg.quaternion_angle_axis_f32(pitch, {1, 0, 0})
	rot: mm.Quat
	rot.x, rot.y, rot.z, rot.w = q.x, q.y, q.z, q.w

	e := core.commands_create(commands)
	core.commands_add(commands, e, core.Transient{})
	core.commands_add(commands, e, core.Transform{
		position = origin,
		rotation = rot,
		scale    = scl,
	})
	core.commands_add(commands, e, render.Mesh_Renderer{
		shape    = .Sphere,
		material = mat,
		shadows  = false,
	})
	append(&cache.projectiles, F4_Projectile{
		entity      = e,
		pos         = origin,
		vel         = linalg.normalize0(dir) * max(speed, 8.0),
		gravity     = gravity,
		damage      = damage,
		expl_radius = expl_radius,
		expl_damage = expl_damage,
		life        = is_beam ? 0.16 : 3.2,
		from_player = from_player,
		is_beam     = is_beam,
		is_crit     = is_crit,
		body_part   = part,
		source      = source,
	})
}

@(private="package")
combat_tick_projectiles :: proc(
	cache: ^F4_Cache,
	commands: core.Commands,
	p: ^F4_Player,
	player_ent: core.Entity,
	player_pos: [3]f32,
	npcs: ^core.Table(F4_NPC),
	transforms: ^core.Table(core.Transform),
	physics: core.Ref(phys.Physics_State),
	hud: ^F4_HUD,
	m: ^mixer.Mixer,
	dt: f32,
) {
	if cache == nil || len(cache.projectiles) == 0 {return}
	for i := len(cache.projectiles) - 1; i >= 0; i -= 1 {
		pr := &cache.projectiles[i]
		pr.life -= dt
		if pr.life <= 0 {
			if pr.expl_radius > 0 {
				combat_apply_explosion(cache, pr.pos, pr.expl_radius, pr.expl_damage, pr.from_player, p, player_pos, npcs, transforms, hud, m)
			}
			core.commands_destroy(commands, pr.entity)
			unordered_remove(&cache.projectiles, i)
			continue
		}

		pr.vel.y -= pr.gravity * dt
		step := pr.vel * dt
		step_len := linalg.length(step)
		next_pos := pr.pos + step
		hit_something := false
		hit_pos := next_pos

		if step_len > 1e-4 && physics.ptr != nil {
			sdir := step / step_len
			if hit, hok := phys.raycast(physics, pr.pos, sdir, step_len + 0.15, ignore = pr.source); hok {
				hit_something = true
				hit_pos = pr.pos + sdir * hit.distance
				if pr.expl_radius > 0 {
					combat_apply_explosion(cache, hit_pos, pr.expl_radius, pr.expl_damage, pr.from_player, p, player_pos, npcs, transforms, hud, m)
				} else if pr.from_player {
					if npc := core.edit(npcs, hit.entity); npc != nil && npc.alive {
						combat_damage_npc(cache, p, npc, pr.damage, pr.body_part, pr.is_crit, hud, m)
					}
				} else if hit.entity == player_ent {
					combat_damage_player(cache, p, pr.damage, hud, "Enemy")
				}
			}
		}

		// Also check proximity to player for enemy projectiles (in case raycast misses thin capsule)
		if !hit_something && !pr.from_player {
			if linalg.distance(next_pos, player_pos + {0, 1.15, 0}) < 0.65 {
				hit_something = true
				combat_damage_player(cache, p, pr.damage, hud, "Enemy")
			}
		}

		if hit_something {
			core.commands_destroy(commands, pr.entity)
			unordered_remove(&cache.projectiles, i)
			continue
		}

		pr.pos = next_pos
		if tr := core.edit(transforms, pr.entity); tr != nil {
			tr.position = pr.pos
		}
	}
}

@(private="package")
combat_melee_bash :: proc(
	cache: ^F4_Cache,
	p: ^F4_Player,
	player_ent: core.Entity,
	eye, dir: [3]f32,
	npcs: ^core.Table(F4_NPC),
	physics: core.Ref(phys.Physics_State),
	hud: ^F4_HUD,
	m: ^mixer.Mixer,
) {
	if cache == nil || p == nil {return}
	cache.bash_anim = 0.30
	cache.fire_cooldown = 0.45
	if m != nil && cache.sound_melee != {} {mixer.voice_play(m, cache.sound_melee)}
	if cache.rpg.initialized {
		cache.rpg.avs[.ActionPoints].damage = min(cache.rpg.avs[.ActionPoints].damage + 12.0, p.max_ap)
	}
	if physics.ptr == nil {return}
	if hit, hok := phys.raycast(physics, eye, dir, 2.6, ignore = player_ent); hok {
		if npc := core.edit(npcs, hit.entity); npc != nil && npc.alive {
			str_v := cache.rpg.initialized ? rpg_av_max(&cache.rpg, .Strength) : 5.0
			dmg := (cache.weapon_rt.is_melee ? cache.weapon_rt.damage : 15.0) * (1.0 + str_v * 0.1)
			combat_damage_npc(cache, p, npc, dmg, .Torso, false, hud, m)
		}
	}
}

@(private="package")
combat_throw_grenade :: proc(
	cache: ^F4_Cache,
	commands: core.Commands,
	player_ent: core.Entity,
	eye, dir: [3]f32,
	hud: ^F4_HUD,
	m: ^mixer.Mixer,
) {
	if cache == nil {return}
	throw_dir := linalg.normalize0(dir + {0, 0.28, 0})
	combat_spawn_projectile(
		cache, commands,
		eye + dir * 0.6, throw_dir,
		18.0, 9.81, 0, 6.0, 85.0,
		from_player = true, is_beam = false, is_crit = false,
		part = .Torso, source = player_ent,
	)
	if m != nil && cache.sound_melee != {} {mixer.voice_play(m, cache.sound_melee)}
	if hud != nil {base.text_set(hud.notification[:], "Frag Grenade thrown!")}
}
