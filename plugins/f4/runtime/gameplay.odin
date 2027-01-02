package f4

import "core:fmt"
import "core:math"
import "core:math/linalg"
import "core:os"
import "core:strings"
import mixer "mirai:audio"
import "mirai:core"
import inp "mirai:engine/input"
import render "mirai:engine/render"
import "mirai:host"
import "mirai:std/base"
import mm "mirai:std/math"
import phys "plugins:physics/runtime"
import port "project:plugins/f4/runtime/port"

PLAYER_EYE_HEIGHT :: f32(1.65)
PLAYER_CROUCH_EYE_HEIGHT :: f32(1.15)
PLAYER_WALK_SPEED :: f32(5.2)
PLAYER_SPRINT_SPEED :: f32(8.0)
PLAYER_INTERACT_DIST :: f32(4.5)
PLAYER_FIRE_DIST :: f32(80.0)
PLAYER_MAG_SIZE :: i32(12)
NPC_MAX_ACTIVE :: 8
NPC_PATROL_SPEED :: f32(1.6)
NPC_PATROL_RADIUS :: f32(3.5)

@(component,shared)
F4_Player :: struct {
	yaw:              f32,
	pitch:            f32,
	health:           f32,
	max_health:       f32,
	ap:               f32,
	max_ap:           f32,
	ammo:             i32,
	pipboy_open:      bool,
	vats_active:      bool,
	interacted_count: i32,
	shots_fired:      i32,
	hits:             i32,
}

@(component,shared)
F4_NPC :: struct {
	form_id:       u32,
	base_id:       u32,
	health:        f32,
	max_health:    f32,
	level:         i32,
	is_female:     bool,
	is_hostile:    bool,
	alert_level:   f32,
	ai_state:      F4_NPC_AI_State,
	patrol_angle:  f32,
	home_pos:      [3]f32,
	alive:         bool,
	has_weapon:    bool,
	weapon_id:     u32,
	weapon_damage: f32,
	weapon_range:  f32,
	fire_cooldown: f32,
	path_timer:    f32,
	yaw:           f32,
	speed:         f32,
	anim_time:     f32,
	waypoints:     [8][3]f32,
	wp_count:      i32,
	wp_idx:        i32,
	name:          [48]u8 `mirai:"text"`,
}

@(component,shared)
F4_Ref_Tag :: struct {
	form_id:      u32,
	base_id:      u32,
	label:        [48]u8 `mirai:"text"`,
	script_name:  [48]u8 `mirai:"text"`,
	activated:    bool,
	has_xtel:     bool,
	xtel_door_id: u32,
	xtel_pos:     [3]f32,
	xtel_rot:     [3]f32,
	is_container: bool,
	is_pickup:    bool,
	is_terminal:  bool,
	lock_level:   u8,
}

F4_Inventory_Item :: struct {
	form_id: u32,
	count:   i32,
	name:    [40]u8 `mirai:"text"`,
	kind:    [8]u8  `mirai:"text"`,
}

@(component,shared)
F4_Inventory :: struct {
	count: i32,
	items: [16]F4_Inventory_Item,
}

// Live HUD & Pip-Boy state exposed to native Mirai UI bindings.
@(storage,life="transient",shared)
F4_HUD :: struct {
	health_pct:        f32,
	rad_pct:           f32,
	ap_pct:            f32,
	crit_pct:          f32,
	ammo:              i32,
	hide_hud:          bool,
	pipboy_open:       bool,
	vats_active:       bool,
	enemy_visible:     bool,
	enemy_hp_pct:      f32,
	ql_visible:        bool,
	npc_count:         i32,
	enemy_name:        [64]u8  `mirai:"text"`,
	ql_title:          [64]u8  `mirai:"text"`,
	ql_item0:          [64]u8  `mirai:"text"`,
	ql_item1:          [64]u8  `mirai:"text"`,
	ql_item2:          [64]u8  `mirai:"text"`,
	ql_item3:          [64]u8  `mirai:"text"`,
	subtitle:          [128]u8 `mirai:"text"`,
	ammo_text:         [32]u8  `mirai:"text"`,
	stealth_text:      [32]u8  `mirai:"text"`,
	vats_text:         [96]u8  `mirai:"text"`,
	interact_prompt:   [64]u8  `mirai:"text"`,
	notification:      [96]u8  `mirai:"text"`,
	location:          [48]u8  `mirai:"text"`,
	compass:           [48]u8  `mirai:"text"`,
	inventory_summary: [128]u8 `mirai:"text"`,
}

// Frame-to-fixed bridge for game actions (Fire, Reload, Interact, PipBoy, Vats, Combat, Modals).
@(storage,life="transient",shared)
F4_Action_Queue :: struct {
	fire:            bool,
	fire_held:       bool,
	aim_held:        bool,
	sprint_held:     bool,
	reload:          bool,
	interact:        bool,
	pipboy:          bool,
	vats:            bool,
	camera_toggle:   bool,
	jump:            bool,
	crouch:          bool,
	bash:            bool,
	grenade:         bool,
	vats_next_part:  bool,
	vats_exec:       bool,
	vats_crit:       bool,
	open_wait:       bool,
	open_favorites:  bool,
	open_perk_chart: bool,
}

@(private="file")
look_direction :: proc(yaw, pitch: f32) -> [3]f32 {
	cp := math.cos(pitch)
	sp := math.sin(pitch)
	cy := math.cos(yaw)
	sy := math.sin(yaw)
	// Mirai forward is -Z at yaw=0
	return linalg.normalize0([3]f32{-sy * cp, sp, -cy * cp})
}

@(private="file")
look_quat :: proc(yaw, pitch: f32) -> mm.Quat {
	q := linalg.quaternion_angle_axis_f32(yaw, {0, 1, 0}) * linalg.quaternion_angle_axis_f32(pitch, {1, 0, 0})
	out: mm.Quat
	out.x, out.y, out.z, out.w = q.x, q.y, q.z, q.w
	return out
}

@(private="file")
resolve_record_name :: proc(cache: ^F4_Cache, rec: port.Form_Record) -> string {
	if rec.full_id != 0 {
		if s, ok := port.strings_lookup(&cache.strings, rec.full_id); ok && s != "" {
			return s
		}
	}
	if rec.full_text != "" {return rec.full_text}
	if rec.edid != "" {return rec.edid}
	return "Object"
}

@(private="file")
populate_starter_inventory :: proc(cache: ^F4_Cache) -> F4_Inventory {
	inv: F4_Inventory
	add_kind :: proc(cache: ^F4_Cache, inv: ^F4_Inventory, want: port.FourCC, tag: string, max_add: int) {
		added := 0
		for rec in cache.esm.records {
			if rec.kind != want {continue}
			if int(inv.count) >= len(inv.items) || added >= max_add {break}
			name := resolve_record_name(cache, rec)
			if name == "" || name == "Object" {continue}
			slot := &inv.items[inv.count]
			slot.form_id = rec.form_id
			slot.count = want == port.TAG_ALCH ? 3 : 1
			base.text_set(slot.name[:], name)
			base.text_set(slot.kind[:], tag)
			inv.count += 1
			added += 1
		}
	}
	add_kind(cache, &inv, port.TAG_WEAP, "WEAP", 2)
	add_kind(cache, &inv, port.TAG_ARMO, "ARMO", 2)
	add_kind(cache, &inv, port.TAG_ALCH, "ALCH", 2)
	add_kind(cache, &inv, port.TAG_MISC, "MISC", 2)
	return inv
}

@(private="file")
ensure_f4_audio_cues :: proc(cache: ^F4_Cache, m: ^mixer.Mixer) {
	if m == nil || cache.sound_ready || len(cache.vfs.index) == 0 {return}
	cache.sound_ready = true

	// Prefer authentic UI and real gunshot weapon SFX from mounted Fallout 4 BA2 archives (.wav/.xwm/.fuz).
	load_matching :: proc(cache: ^F4_Cache, m: ^mixer.Mixer, req1: string, req2 := "", avoid1 := "", avoid2 := "") -> (mixer.Sound, string) {
		for path, _ in cache.vfs.index {
			if !strings.contains(path, req1) {continue}
			if req2 != "" && !strings.contains(path, req2) {continue}
			if avoid1 != "" && strings.contains(path, avoid1) {continue}
			if avoid2 != "" && strings.contains(path, avoid2) {continue}
			if !strings.has_suffix(path, ".wav") && !strings.has_suffix(path, ".xwm") && !strings.has_suffix(path, ".fuz") {continue}
			raw, rok := port.vfs_read(&cache.vfs, path, context.temp_allocator)
			if !rok {continue}
			pcm, ch, sr, dok := port.audio_decode_pcm(raw, context.temp_allocator)
			if !dok || len(pcm) == 0 {continue}
			snd, err := mixer.sound_create(m, pcm, ch, sr)
			if err == .None {return snd, path}
		}
		return {}, ""
	}

	ui_path, fire_path: string
	cache.sound_ui, ui_path = load_matching(cache, m, "sound/fx/ui/", "ui_menu_ok")
	if cache.sound_ui == {} {cache.sound_ui, ui_path = load_matching(cache, m, "sound/fx/ui/", "_ok", "cooking", "meat")}
	if cache.sound_ui == {} {cache.sound_ui, ui_path = load_matching(cache, m, "sound/fx/ui/", "", "cooking", "meat")}
	if cache.sound_ui == {} {cache.sound_ui, ui_path = load_matching(cache, m, ".wav")}

	cache.sound_fire, fire_path = load_matching(cache, m, "sound/fx/wpn/pistol", "_fire_2d", "tail", "lpm")
	if cache.sound_fire == {} {cache.sound_fire, fire_path = load_matching(cache, m, "sound/fx/wpn/", "_fire_2d", "flamer", "lpm")}
	if cache.sound_fire == {} {cache.sound_fire, fire_path = load_matching(cache, m, "sound/fx/wpn/", "fire", "tail", "dist")}
	if cache.sound_fire == {} {cache.sound_fire, fire_path = load_matching(cache, m, "sound/fx/wpn/")}
	if cache.sound_fire == {} {cache.sound_fire = cache.sound_ui}
	fmt.printfln("[f4] SFX loaded: ui='%s' fire='%s'", ui_path, fire_path)
}

@(private="file")
spawn_player_if_needed :: proc(
	cache: ^F4_Cache,
	commands: core.Commands,
	players: ^core.Table(F4_Player),
) {
	if !cache.world_ready || cache.player_spawned {return}
	if players != nil && core.count(players) > 0 {
		cache.player_spawned = true
		return
	}
	cache.player_spawned = true

	spawn_pos := [3]f32{0, 2.5, 8.0}
	spawn_yaw := f32(0.0)
	spawn_pitch := f32(-0.05)
	if cache.has_fos && cache.fos.has_player_loc {
		spawn_pos = {0, 0.05, 0} // floating origin is centered directly on saved player_pos
	}
	if cache.has_fos && cache.fos.has_player_rot {
		spawn_yaw = -cache.fos.player_rot.z
		spawn_pitch = clamp(-cache.fos.player_rot.x, -1.35, 1.35)
	}
	cam_env := strings.to_lower(os.get_env("F4_CAMERA", context.temp_allocator), context.temp_allocator)
	if cam_env == "1st" {
		cache.third_person = false
	} else if cam_env == "3rd" || cache.has_fos {
		cache.third_person = true
	}
	e := core.commands_create(commands)
	core.commands_add(commands, e, core.Transform{
		position = spawn_pos,
		rotation = transmute(mm.Quat)[4]f32{0, 0, 0, 1},
		scale    = {1, 1, 1},
	})
	core.commands_add(commands, e, phys.character_default())
	core.commands_add(commands, e, phys.collider_character(0.35, 1.8))
	core.commands_add(commands, e, phys.Character_Move{})
	core.commands_add(commands, e, F4_Player{
		yaw        = spawn_yaw,
		pitch      = spawn_pitch,
		health     = 100,
		max_health = 100,
		ap         = 100,
		max_ap     = 100,
		ammo       = PLAYER_MAG_SIZE,
	})
	core.commands_add(commands, e, populate_starter_inventory(cache))
}

@(step="fixed")
f4_gameplay_tick :: proc(
	cache: ^F4_Cache,
	assets: ^host.Assets,
	commands: core.Commands,
	players: ^core.Table(F4_Player),
	npcs: ^core.Table(F4_NPC),
	inventories: ^core.Table(F4_Inventory, .Read),
	ref_tags: ^core.Table(F4_Ref_Tag),
	transforms: ^core.Table(core.Transform),
	char_moves: ^core.Table(phys.Character_Move),
	char_states: ^core.Table(phys.Character_State, .Read),
	cameras: ^core.Table(render.Camera, .Read),
	physics: core.Ref(phys.Physics_State),
	move_in: inp.Input_Of(inp.Move_Action),
	look_in: inp.Input_Of(inp.Look_Action),
	actions: ^F4_Action_Queue,
	menu: core.Ref(F4_Menu),
	pipboy: core.Ref(F4_PipBoy),
	modal: ^F4_Modal,
	hud: ^F4_HUD,
	m: ^mixer.Mixer,
	time: core.Time,
) {
	if time.resimulating || cache == nil || cache.missing || !cache.world_ready {return}

	ensure_f4_audio_cues(cache, m)
	combat_ensure_materials(cache, assets)
	combat_ensure_sfx(cache, m)
	combat_sync_weapon_stats(cache)
	spawn_player_if_needed(cache, commands, players)
	npc_spawn_pending(cache, assets, commands)

	dt := f32(time.dt)

	// While Main Menu, Pause Menu, Pip-Boy, or an in-game modal is open, freeze gameplay simulation
	// (world streaming in f4_bootstrap continues so the Commonwealth loads live behind the Main Menu).
	ui_open := (menu.ptr != nil && menu.ptr.open) || (pipboy.ptr != nil && pipboy.ptr.open) || (modal != nil && modal.open)
	if ui_open {
		if actions != nil {actions^ = {}}
		if cache.in_frontend && cameras != nil {
			// Gentle cinematic orbit over the live Commonwealth behind the Intro / Main Menu
			cache.anim_time += dt
			angle := cache.anim_time * 0.08
			cam_pos := [3]f32{math.sin(angle) * 14.0, 5.5, math.cos(angle) * 14.0}
			yaw := angle
			pitch := f32(-0.18)
			cam_rot := look_quat(yaw, pitch)
			cit := core.rows(cameras)
			for ce, _ in core.each(&cit) {
				if ctr := core.edit(transforms, ce); ctr != nil {
					ctr.position = cam_pos
					ctr.rotation = cam_rot
				}
				break
			}
		}
		return
	}

	// Advance live GameHour at authentic Fallout 4 timescale (20x real time = 20 game-seconds per real second)
	if cache.game_hour_init {
		cache.game_hour = math.mod(cache.game_hour + dt * (20.0 / 3600.0), 24.0)
		if cache.game_hour < 0 {cache.game_hour += 24.0}
	}
	rpg_tick_effects(&cache.rpg, dt)

	// Consume queued game actions (preserve held booleans)
	act: F4_Action_Queue
	if actions != nil {
		act = actions^
		actions.fire = false
		actions.reload = false
		actions.interact = false
		actions.pipboy = false
		actions.vats = false
		actions.camera_toggle = false
		actions.jump = false
		actions.crouch = false
		actions.bash = false
		actions.grenade = false
		actions.vats_next_part = false
		actions.vats_exec = false
		actions.vats_crit = false
	}
	cache.last_player_shot_s += dt
	if cache.fire_cooldown > 0 {cache.fire_cooldown = max(cache.fire_cooldown - dt, 0)}

	// Update player controller, look, movement (crouch/sprint/jump), VATS, combat, interact, and camera sync
	active_player: ^F4_Player
	active_player_ent: core.Entity
	active_player_pos: [3]f32

	pit := core.rows(players)
	for pe, _ in core.each(&pit) {
		p := core.edit(players, pe)
		if p == nil {continue}
		active_player = p
		active_player_ent = pe

		if act.pipboy {p.pipboy_open = !p.pipboy_open}
		if act.crouch && !p.pipboy_open {cache.player_crouching = !cache.player_crouching}
		cache.player_aiming = act.aim_held && !p.pipboy_open && !cache.vats.active
		if cache.rpg.initialized {
			p.max_health = rpg_av_max(&cache.rpg, .Health)
			p.health = rpg_av_current(&cache.rpg, .Health)
			p.max_ap = rpg_av_max(&cache.rpg, .ActionPoints)
			p.ap = rpg_av_current(&cache.rpg, .ActionPoints)
		}

		// Mouse / stick look
		look := inp.vector(look_in, .Look)
		if !p.pipboy_open && !cache.vats.active {
			sens := cache.player_aiming ? f32(0.0015) : f32(0.0025)
			p.yaw -= look.x * sens
			p.pitch = clamp(p.pitch + look.y * sens, -1.35, 1.35)
		}

		// Movement via Character_Move (crouch, sprint, jump, and swimming buoyancy)
		mv := inp.vector(move_in, .Move)
		fwd := [3]f32{-math.sin(p.yaw), 0, -math.cos(p.yaw)}
		right := [3]f32{math.cos(p.yaw), 0, -math.sin(p.yaw)}
		cur_pos := [3]f32{0, 0.05, 0}
		if tr, tok := core.get(transforms, pe); tok {cur_pos = tr.position}
		grounded := true
		if cs, csok := core.get(char_states, pe); csok {grounded = cs.standing}
		cache.player_grounded = grounded
		swimming := cache.has_water_level && cur_pos.y < cache.water_height_mirai - 0.75
		cache.player_swimming = swimming

		sprinting := act.sprint_held && mv.y > 0.2 && !cache.player_crouching && !swimming && !cache.vats.active && p.ap > 4.0
		cache.player_sprinting = sprinting
		move_speed := PLAYER_WALK_SPEED
		if swimming {
			move_speed = PLAYER_WALK_SPEED * 0.65
		} else if cache.player_crouching {
			move_speed = PLAYER_WALK_SPEED * 0.55
		} else if sprinting {
			move_speed = PLAYER_SPRINT_SPEED
		}

		// AP drain (sprint) or regen (out of VATS & not sprinting)
		if sprinting {
			if cache.rpg.initialized {
				cache.rpg.avs[.ActionPoints].damage = min(cache.rpg.avs[.ActionPoints].damage + 16.0 * dt, p.max_ap)
				p.ap = rpg_av_current(&cache.rpg, .ActionPoints)
			} else {
				p.ap = max(p.ap - 16.0 * dt, 0)
			}
		} else if !cache.vats.active {
			if cache.rpg.initialized {
				cache.rpg.avs[.ActionPoints].damage = max(cache.rpg.avs[.ActionPoints].damage - 14.0 * dt, 0)
				p.ap = rpg_av_current(&cache.rpg, .ActionPoints)
			} else {
				p.ap = min(p.ap + 14.0 * dt, p.max_ap)
			}
		}

		wish := linalg.normalize0(fwd * mv.y + right * mv.x) * move_speed
		if p.pipboy_open || cache.vats.active {wish = {}}
		cache.player_speed = linalg.length(wish)

		// Footstep SFX cadence when walking/sprinting on ground
		if grounded && !swimming && cache.player_speed > 0.8 {
			cache.footstep_accum += dt * (sprinting ? 1.5 : (cache.player_crouching ? 0.55 : 1.0))
			if cache.footstep_accum >= 0.44 {
				cache.footstep_accum = 0
				if m != nil && cache.sound_footstep != {} {mixer.voice_play(m, cache.sound_footstep)}
			}
		}

		launch_vel := [3]f32{}
		if swimming {
			launch_vel = {0, 2.2, 0}
		} else if act.jump && grounded && !p.pipboy_open && !cache.vats.active {
			launch_vel = {0, 5.4, 0}
		}

		if cm := core.edit(char_moves, pe); cm != nil {
			cm.value.ground = {velocity = wish, force = 1800}
			cm.value.air = {velocity = wish, force = swimming ? 1200 : 450}
			cm.value.yaw = p.yaw
			cm.value.pace = cache.vats.active ? 0.15 : 1.0
			cm.value.launch = launch_vel
		}
		if swimming {
			if tr := core.edit(transforms, pe); tr != nil {
				surface_y := cache.water_height_mirai - 1.15
				if tr.position.y < surface_y {
					tr.position.y = math.lerp(tr.position.y, surface_y, clamp(dt * 6.0, 0.0, 1.0))
				}
			}
		}

		// Hold player at exact saved/teleported floor until solid floor collider exists under feet (or player moves)
		if ((cache.has_fos && cache.fos.has_player_loc) || cache.has_pos_override) && mv == {0, 0} && !swimming && !act.jump {
			has_floor := false
			if physics.ptr != nil && (cache.refs_spawned >= 160 || len(cache.pending_refs) == 0) {
				if _, hok := phys.raycast(physics, {0, 0.5, 0}, {0, -1, 0}, 2.2, ignore = pe); hok {
					has_floor = true
				}
			}
			if !has_floor {
				if tr := core.edit(transforms, pe); tr != nil {
					tr.position = {0, 0.05, 0}
				}
			}
		}

		player_pos := [3]f32{0, 0.05, 0}
		if tr, ok := core.get(transforms, pe); ok {player_pos = tr.position}
		active_player_pos = player_pos
		cache.player_world_pos = player_pos
		cache.player_world_yaw = p.yaw
		cache.player_cam_pitch = p.pitch

		eye_h := cache.player_crouching ? PLAYER_CROUCH_EYE_HEIGHT : PLAYER_EYE_HEIGHT
		eye := player_pos + {0, eye_h, 0}
		dir := look_direction(p.yaw, p.pitch)
		cam_rot := look_quat(p.yaw, p.pitch)

		// V.A.T.S. Toggle (Q) & Body-Part Target Lock + Shot Queue + Critical Execution
		if act.vats && !p.pipboy_open {
			if cache.vats.active {
				cache.vats.active = false
				cache.vats.executing = false
				cache.vats.queued_count = 0
				p.vats_active = false
			} else {
				// Find nearest living NPC inside front view cone (<= 45m)
				best_e: core.Entity
				best_d := f32(45.0)
				nit := core.rows(npcs)
				for ne, _ in core.each(&nit) {
					npc, nok := core.get(npcs, ne)
					if !nok || !npc.alive {continue}
					ntr, tok := core.get(transforms, ne)
					if !tok {continue}
					to_n := (ntr.position + {0, 1.1, 0}) - eye
					d := linalg.length(to_n)
					if d > best_d || d < 0.5 {continue}
					if linalg.dot(to_n / d, dir) < 0.35 {continue}
					best_d = d
					best_e = ne
				}
				if best_e != {} {
					cache.vats.active = true
					cache.vats.target = best_e
					cache.vats.part = .Torso
					cache.vats.queued_count = 0
					cache.vats.executing = false
					cache.vats.use_crit_next = false
					p.vats_active = true
					if m != nil && cache.sound_ui != {} {mixer.voice_play(m, cache.sound_ui)}
				} else if hud != nil {
					base.text_set(hud.notification[:], "V.A.T.S.: No valid targets in sight")
				}
			}
		}

		// Handle V.A.T.S. targeting, queuing, criticals, and burst execution
		if cache.vats.active {
			t_npc, tok := core.get(npcs, cache.vats.target)
			t_tr, ttr_ok := core.get(transforms, cache.vats.target)
			if !tok || !ttr_ok || !t_npc.alive {
				cache.vats.active = false
				cache.vats.executing = false
				cache.vats.queued_count = 0
				p.vats_active = false
			} else {
				// Smoothly aim camera toward selected body part
				aim_pt := t_tr.position + {0, combat_vats_part_height_offset(cache.vats.part), 0}
				to_t := linalg.normalize0(aim_pt - eye)
				p.yaw = math.atan2(-to_t.x, -to_t.z)
				p.pitch = clamp(math.asin(clamp(to_t.y, -0.95, 0.95)), -1.2, 1.2)
				dir = look_direction(p.yaw, p.pitch)
				cam_rot = look_quat(p.yaw, p.pitch)

				if !cache.vats.executing {
					if act.vats_next_part {
						cache.vats.part = F4_Body_Part((int(cache.vats.part) + 1) % 6)
						if m != nil && cache.sound_ui != {} {mixer.voice_play(m, cache.sound_ui)}
					}
					if act.vats_crit && cache.vats.crit_meter >= 1.0 {
						cache.vats.use_crit_next = true
						if hud != nil {base.text_set(hud.notification[:], "CRITICAL HIT ARMED (100% HIT, 2x DMG)")}
					}
					if act.fire && int(cache.vats.queued_count) < len(cache.vats.queued) {
						cost := cache.weapon_rt.ap_cost
						if p.ap >= cost {
							cache.vats.queued[cache.vats.queued_count] = cache.vats.part
							cache.vats.queued_count += 1
							if cache.rpg.initialized {
								cache.rpg.avs[.ActionPoints].damage = min(cache.rpg.avs[.ActionPoints].damage + cost, p.max_ap)
								p.ap = rpg_av_current(&cache.rpg, .ActionPoints)
							} else {
								p.ap = max(p.ap - cost, 0)
							}
							if m != nil && cache.sound_ui != {} {mixer.voice_play(m, cache.sound_ui)}
						}
					}
					if act.vats_exec {
						if cache.vats.queued_count == 0 && p.ap >= cache.weapon_rt.ap_cost {
							cache.vats.queued[0] = cache.vats.part
							cache.vats.queued_count = 1
							if cache.rpg.initialized {
								cache.rpg.avs[.ActionPoints].damage = min(cache.rpg.avs[.ActionPoints].damage + cache.weapon_rt.ap_cost, p.max_ap)
								p.ap = rpg_av_current(&cache.rpg, .ActionPoints)
							}
						}
						if cache.vats.queued_count > 0 {
							cache.vats.executing = true
							cache.vats.exec_timer = 0
						}
					}
				} else {
					cache.vats.exec_timer -= dt
					if cache.vats.exec_timer <= 0 && cache.vats.queued_count > 0 {
						cache.vats.exec_timer = 0.24
						part := cache.vats.queued[0]
						for qi in 1 ..< int(cache.vats.queued_count) {
							cache.vats.queued[qi - 1] = cache.vats.queued[qi]
						}
						cache.vats.queued_count -= 1
						is_crit := cache.vats.use_crit_next
						if is_crit {
							cache.vats.use_crit_next = false
							cache.vats.crit_meter = 0
						}
						if p.ammo > 0 || cache.weapon_rt.is_melee {
							if !cache.weapon_rt.is_melee {p.ammo -= 1}
							p.shots_fired += 1
							cache.fire_anim = 0.22
							cache.last_player_shot_s = 0
							combat_play_weapon_sfx(cache, m)
							per := cache.rpg.initialized ? rpg_av_max(&cache.rpg, .Perception) : 5.0
							lck := cache.rpg.initialized ? rpg_av_max(&cache.rpg, .Luck) : 4.0
							dist := linalg.distance(t_tr.position, player_pos)
							chance := is_crit ? i32(100) : combat_vats_hit_chance(dist, per, part, cache.player_crouching)
							roll := i32((u32(p.shots_fired) * 37 + u32(cache.anim_time * 100.0)) % 100)
							if roll < chance {
								if npc_mut := core.edit(npcs, cache.vats.target); npc_mut != nil {
									combat_damage_npc(cache, p, npc_mut, cache.weapon_rt.damage, part, is_crit, hud, m)
									if !is_crit {
										cache.vats.crit_meter = min(cache.vats.crit_meter + 0.22 + lck * 0.025, 1.0)
									}
								}
							} else if hud != nil {
								base.text_set(hud.notification[:], fmt.tprintf("V.A.T.S. [%s] Missed (%d%%)", combat_vats_part_name(part), chance))
							}
							combat_spawn_projectile(
								cache, commands, eye + dir * 0.5, dir,
								cache.weapon_rt.proj_speed, 0, 0, 0, 0,
								true, cache.weapon_rt.is_beam, is_crit, part, pe,
							)
						}
						if cache.vats.queued_count == 0 {
							cache.vats.executing = false
							cache.vats.active = false
							p.vats_active = false
						}
					}
				}
			}
		}

		// Sync equipped character visual meshes with player feet & facing yaw
		if len(cache.player_visual_ents) > 0 {
			pyq := linalg.quaternion_angle_axis_f32(p.yaw, {0, 1, 0})
			prot: mm.Quat
			prot.x, prot.y, prot.z, prot.w = pyq.x, pyq.y, pyq.z, pyq.w
			vis_pos := player_pos + {0, cache.player_crouching ? 1.38 : 1.66, 0}
			vis_scale := cache.third_person ? [3]f32{1, 1, 1} : [3]f32{0, 0, 0}
			for ve in cache.player_visual_ents {
				if vtr := core.edit(transforms, ve); vtr != nil {
					vtr.position = vis_pos
					vtr.rotation = prot
					vtr.scale = vis_scale
				}
			}
		}

		cam_pos := eye
		if cache.third_person {
			cam_dist := cache.player_aiming ? f32(1.15) : f32(1.56)
			cam_pos = player_pos + {0, eye_h + 0.07, 0} - dir * cam_dist + right * 0.24
		}
		cache.player_cam_pos = cam_pos

		cit := core.rows(cameras)
		for ce, _ in core.each(&cit) {
			if ctr := core.edit(transforms, ce); ctr != nil {
				ctr.position = cam_pos
				ctr.rotation = cam_rot
			}
			break
		}

		// Hover interact prompt, Enemy HP bar & HUDQuickContainer Quick-Loot preview
		prompt := ""
		enemy_vis := false
		ql_vis := false
		hover_cont_ref := u32(0)
		hover_cont_base := u32(0)
		hover_cont_lbl := ""
		if physics.ptr != nil {
			// Long-range raycast for Enemy HP bar (up to 35m)
			if ehit, ehok := phys.raycast(physics, eye, dir, 35.0, ignore = pe); ehok {
				if npc, nok := core.get(npcs, ehit.entity); nok && npc.alive && hud != nil {
					enemy_vis = true
					hostile_tag := npc.is_hostile ? "[HOSTILE] " : ""
					base.text_set(hud.enemy_name[:], fmt.tprintf("%s%s  (LV %d)", hostile_tag, base.text_get(npc.name[:]), npc.level))
					hud.enemy_hp_pct = npc.max_health > 0 ? clamp(npc.health / npc.max_health, 0, 1) : 0
				}
			}
			// Interact-range raycast for prompts & Quick-Loot
			if hit, hok := phys.raycast(physics, eye, dir, PLAYER_INTERACT_DIST, ignore = pe); hok {
				if tag, tok := core.get(ref_tags, hit.entity); tok {
					lbl := base.text_get(tag.label[:])
					locked := tag.lock_level > 0 && !cache.unlocked_refs[tag.form_id]
					if lbl != "" {
						if locked {
							prompt = fmt.tprintf("[E] Pick Lock (%s)", lbl)
						} else if tag.is_terminal {
							prompt = fmt.tprintf("[E] Use Terminal (%s)", lbl)
						} else if tag.has_xtel {
							verb := cache.in_interior ? "Exit" : "Enter"
							prompt = fmt.tprintf("[E] %s %s", verb, lbl)
						} else if tag.is_container {
							prompt = fmt.tprintf("[E] Take All / [R] Transfer %s", lbl)
							hover_cont_ref = tag.form_id
							hover_cont_base = tag.base_id
							hover_cont_lbl = lbl
						} else if tag.is_pickup {
							prompt = fmt.tprintf("[E] Take %s", lbl)
						} else {
							prompt = fmt.tprintf("[E] Activate %s", lbl)
						}
					}
				} else if npc, nok := core.get(npcs, hit.entity); nok {
					if npc.alive {
						prompt = fmt.tprintf("[E] Talk to %s", base.text_get(npc.name[:]))
					} else {
						nm := base.text_get(npc.name[:])
						prompt = fmt.tprintf("[E] Loot / [R] Transfer %s", nm)
						hover_cont_ref = npc.form_id
						hover_cont_base = npc.base_id
						hover_cont_lbl = nm
					}
				}
			}
		}
		if hud != nil {
			hud.enemy_visible = enemy_vis
			if hover_cont_ref != 0 {
				if items := modal_get_or_populate_container(cache, hover_cont_ref, hover_cont_base); items != nil {
					ql_vis = true
					base.text_set(hud.ql_title[:], strings.to_upper(hover_cont_lbl, context.temp_allocator))
					qslots := [4]^[64]u8{&hud.ql_item0, &hud.ql_item1, &hud.ql_item2, &hud.ql_item3}
					for qi in 0 ..< 4 {
						if qi < len(items^) {
							base.text_set(qslots[qi][:], fmt.tprintf("  %s (x%d)", items^[qi].name, items^[qi].count))
						} else if qi == 0 && len(items^) == 0 {
							base.text_set(qslots[qi][:], "  (Empty)")
						} else {
							base.text_set(qslots[qi][:], "")
						}
					}
				}
			}
			hud.ql_visible = ql_vis
		}

		// [R] while looking at a container/corpse opens full double-column ContainerMenu Transfer
		if act.reload && hover_cont_ref != 0 && modal != nil {
			modal_open_container(cache, modal, hover_cont_ref, hover_cont_base, hover_cont_lbl, is_barter = false)
			if m != nil && cache.sound_ui != {} {mixer.voice_play(m, cache.sound_ui)}
			act.reload = false
		}

		// Interact action (E): Lockpick, Terminal, XTEL Door, Pickup, Quick-Loot, Dialogue, or Papyrus VM
		if act.interact && physics.ptr != nil {
			if hit, hok := phys.raycast(physics, eye, dir, PLAYER_INTERACT_DIST, ignore = pe); hok {
				if tag := core.edit(ref_tags, hit.entity); tag != nil {
					lbl := base.text_get(tag.label[:])
					locked := tag.lock_level > 0 && !cache.unlocked_refs[tag.form_id]
					if locked && modal != nil {
						if tag.is_terminal {
							modal_open_terminal(cache, modal, tag.form_id, tag.base_id, tag.lock_level)
						} else {
							modal_open_lockpick(cache, modal, tag.form_id, tag.lock_level, lbl)
						}
						if m != nil && cache.sound_ui != {} {mixer.voice_play(m, cache.sound_ui)}
						continue
					}
					if tag.is_terminal && modal != nil {
						modal_open_terminal(cache, modal, tag.form_id, tag.base_id, 0)
						if m != nil && cache.sound_ui != {} {mixer.voice_play(m, cache.sound_ui)}
						continue
					}
					if tag.has_xtel && tag.xtel_door_id != 0 {
						if dest_cell, dest_world, dok := port.esm_find_ref_cell(&cache.esm, tag.xtel_door_id); dok {
							cache.pending_teleport = true
							cache.tp_cell_id = dest_cell
							cache.tp_world_id = dest_world
							cache.tp_pos_fo4 = tag.xtel_pos
							cache.tp_yaw = -tag.xtel_rot.z
							delete(cache.tp_label)
							dest_lbl := lbl
							if crec, crok := port.esm_find_by_id(&cache.esm, dest_cell); crok {
								dest_lbl = resolve_record_name(cache, crec)
							}
							cache.tp_label = strings.clone(dest_lbl)
							if hud != nil {
								base.text_set(hud.notification[:], fmt.tprintf("Entering %s...", dest_lbl))
							}
							if m != nil && cache.sound_ui != {} {
								mixer.voice_play(m, cache.sound_ui)
							}
							continue
						}
					}
					if tag.is_pickup {
						if rpg_add_item(cache, tag.base_id, 1) {
							core.commands_destroy(commands, hit.entity)
							if hud != nil {base.text_set(hud.notification[:], fmt.tprintf("Took %s", lbl))}
							if m != nil && cache.sound_ui != {} {mixer.voice_play(m, cache.sound_ui)}
							continue
						}
					}
					if tag.is_container {
						if items := modal_get_or_populate_container(cache, tag.form_id, tag.base_id); items != nil {
							taken := 0
							for it in items^ {
								if rpg_add_item(cache, it.form_id, it.count, false) {taken += 1}
								delete(it.name)
							}
							clear(items)
							if hud != nil {
								msg := taken > 0 ? fmt.tprintf("Looted %s (+%d items)", lbl, taken) : fmt.tprintf("%s (Empty)", lbl)
								base.text_set(hud.notification[:], msg)
							}
						}
						if m != nil && cache.sound_ui != {} {mixer.voice_play(m, cache.sound_ui)}
						continue
					}
					tag.activated = !tag.activated
					p.interacted_count += 1
					sname := base.text_get(tag.script_name[:])
					if sname != "" && port.pex_vm_load_from_vfs(&cache.vm, &cache.vfs, sname) {
						_, _ = port.pex_vm_call(&cache.vm, sname, "OnActivate", tag.form_id)
					}
					if hud != nil {
						base.text_set(hud.notification[:], fmt.tprintf("Activated %s", lbl))
					}
					if m != nil && cache.sound_ui != {} {
						mixer.voice_play(m, cache.sound_ui)
					}
				} else if npc, nok := core.get(npcs, hit.entity); nok {
					p.interacted_count += 1
					nm := base.text_get(npc.name[:])
					if npc.alive && !npc.is_hostile && modal != nil {
						modal_open_dialogue(cache, modal, npc.form_id, npc.base_id, nm)
					} else if !npc.alive {
						if items := modal_get_or_populate_container(cache, npc.form_id, npc.base_id); items != nil {
							taken := 0
							for it in items^ {
								if rpg_add_item(cache, it.form_id, it.count, false) {taken += 1}
								delete(it.name)
							}
							clear(items)
							if hud != nil {
								msg := taken > 0 ? fmt.tprintf("Looted %s (+%d items)", nm, taken) : fmt.tprintf("%s (Empty)", nm)
								base.text_set(hud.notification[:], msg)
							}
						}
					}
					if m != nil && cache.sound_ui != {} {
						mixer.voice_play(m, cache.sound_ui)
					}
				}
			}
		}

		// Reload action (R) — uses real WEAP mag capacity + reserve ammo + reload SFX
		if act.reload && !cache.vats.active {
			mag_cap := max(cache.weapon_rt.mag_size, 1)
			need := mag_cap - p.ammo
			if need > 0 {
				eq_ammo_id := cache.weapon_rt.ammo_id
				if eq_ammo_id != 0 {
					avail := cache.rpg.ammo_counts[eq_ammo_id]
					take := min(need, avail)
					if take > 0 {
						p.ammo += take
						cache.reload_anim = 1.1
						if m != nil && cache.sound_reload != {} {mixer.voice_play(m, cache.sound_reload)}
						for it, idx in cache.rpg.items {
							if it.form_id == eq_ammo_id {
								rpg_remove_item(cache, idx, take)
								break
							}
						}
						if hud != nil {base.text_set(hud.notification[:], fmt.tprintf("Reloaded (%d reserve)", cache.rpg.ammo_counts[eq_ammo_id]))}
					} else if hud != nil {
						base.text_set(hud.notification[:], "No reserve ammo for equipped weapon")
					}
				} else {
					p.ammo = mag_cap
					cache.reload_anim = 1.1
					if m != nil && cache.sound_reload != {} {mixer.voice_play(m, cache.sound_reload)}
					if hud != nil {base.text_set(hud.notification[:], "Reloaded weapon")}
				}
			}
		}

		// Melee Bash (F) & Frag Grenade (G)
		if act.bash && !p.pipboy_open && !cache.vats.active && cache.fire_cooldown <= 0 {
			combat_melee_bash(cache, p, pe, eye, dir, npcs, physics, hud, m)
		}
		if act.grenade && !p.pipboy_open && !cache.vats.active {
			combat_throw_grenade(cache, commands, pe, eye, dir, hud, m)
		}

		// Fire action (LMB): real WEAP+OMOD fire rate, projectiles (ballistic/beam/explosive), recoil & melee
		want_fire := act.fire || (cache.weapon_rt.is_auto && act.fire_held)
		if want_fire && !p.pipboy_open && !cache.vats.active && cache.fire_cooldown <= 0 {
			if cache.weapon_rt.is_melee {
				combat_melee_bash(cache, p, pe, eye, dir, npcs, physics, hud, m)
			} else if p.ammo > 0 {
				p.ammo -= 1
				p.shots_fired += 1
				cache.fire_anim = 0.22
				cache.fire_cooldown = cache.weapon_rt.fire_delay
				cache.last_player_shot_s = 0
				combat_play_weapon_sfx(cache, m)

				// Mild authentic recoil kick on camera pitch
				p.pitch = clamp(p.pitch + (cache.player_aiming ? 0.012 : 0.024), -1.35, 1.35)

				if cache.weapon_rt.is_beam {
					// Energy beam: hitscan + visible laser bolt
					if physics.ptr != nil {
						if hit, hok := phys.raycast(physics, eye, dir, cache.weapon_rt.max_range, ignore = pe); hok {
							if npc := core.edit(npcs, hit.entity); npc != nil && npc.alive {
								combat_damage_npc(cache, p, npc, cache.weapon_rt.damage, .Torso, false, hud, m)
							}
						}
					}
					combat_spawn_projectile(
						cache, commands, eye + dir * 0.6, dir,
						120.0, 0, 0, 0, 0,
						true, true, false, .Torso, pe,
					)
				} else {
					combat_spawn_projectile(
						cache, commands, eye + dir * 0.6, dir,
						cache.weapon_rt.proj_speed, cache.weapon_rt.proj_gravity,
						cache.weapon_rt.damage, cache.weapon_rt.expl_radius, cache.weapon_rt.expl_damage,
						true, false, false, .Torso, pe,
					)
				}
			} else if hud != nil {
				base.text_set(hud.notification[:], "Out of ammo — press R to reload")
			}
		}

		// Drain Papyrus VM native notifications into HUD
		if len(cache.vm.events) > 0 {
			if hud != nil {
				last := cache.vm.events[len(cache.vm.events)-1]
				if last.message != "" {base.text_set(hud.notification[:], last.message)}
			}
			port.pex_vm_clear_events(&cache.vm)
		}

		// Update HUD state (HP, Rads, AP, Crit, Ammo+Reserve, Stealth, V.A.T.S. body-part readout)
		if hud != nil {
			hud.health_pct = p.max_health > 0 ? p.health / p.max_health : 0
			hud.rad_pct = cache.rpg.initialized ? clamp(rpg_av_max(&cache.rpg, .Rads) / 1000.0, 0, 1) : 0
			hud.ap_pct = p.max_ap > 0 ? p.ap / p.max_ap : 0
			hud.crit_pct = clamp(cache.vats.crit_meter, 0.0, 1.0)
			hud.ammo = p.ammo
			hud.pipboy_open = p.pipboy_open
			hud.vats_active = cache.vats.active
			hud.npc_count = i32(core.count(npcs))
			res_ammo := cache.weapon_rt.ammo_id != 0 ? cache.rpg.ammo_counts[cache.weapon_rt.ammo_id] : 0
			if cache.weapon_rt.is_melee {
				base.text_set(hud.ammo_text[:], "MELEE")
			} else {
				base.text_set(hud.ammo_text[:], fmt.tprintf("AMMO %d / %d", p.ammo, res_ammo))
			}
			if cache.player_crouching || cache.stealth_state > 0 {
				switch cache.stealth_state {
				case 0:  base.text_set(hud.stealth_text[:], "[ HIDDEN ]")
				case 1:  base.text_set(hud.stealth_text[:], "[ CAUTION ]")
				case:    base.text_set(hud.stealth_text[:], "[ DANGER ]")
				}
			} else {
				base.text_set(hud.stealth_text[:], "")
			}
			if cache.vats.active {
				if t_npc, tok := core.get(npcs, cache.vats.target); tok {
					dist := f32(10.0)
					if ttr, ttok := core.get(transforms, cache.vats.target); ttok {
						dist = linalg.distance(ttr.position, player_pos)
					}
					per := cache.rpg.initialized ? rpg_av_max(&cache.rpg, .Perception) : 5.0
					pct := combat_vats_hit_chance(dist, per, cache.vats.part, cache.player_crouching)
					crit_str := cache.vats.crit_meter >= 1.0 ? " [X CRIT]" : ""
					base.text_set(hud.vats_text[:], fmt.tprintf("V.A.T.S. %s (%d HP) | %s %d%% | Q:%d [-> Part / LMB Queue / Enter Fire]%s",
						base.text_get(t_npc.name[:]), i32(t_npc.health),
						combat_vats_part_name(cache.vats.part), pct, cache.vats.queued_count, crit_str))
				}
			}
			base.text_set(hud.interact_prompt[:], prompt)
			loc_name := "Sanctuary Hills"
			if cache.has_fos && cache.fos.player_location != "" {
				loc_name = cache.fos.player_location
			}
			base.text_set(hud.location[:], loc_name)
			base.text_set(hud.compass[:], compass_string(p.yaw))
			if !cache.hud_inv_built {
				if inv, iok := core.get(inventories, pe); iok {
					sb := strings.builder_make(context.temp_allocator)
					for i in 0..<int(inv.count) {
						if i > 0 {strings.write_string(&sb, ", ")}
						strings.write_string(&sb, base.text_get(inv.items[i].name[:]))
					}
					base.text_set(hud.inventory_summary[:], strings.to_string(sb))
					cache.hud_inv_built = true
				}
			}
		}
		break
	}

	// Tick active projectiles and NPC NavMesh A* / faction / combat AI
	combat_tick_projectiles(cache, commands, active_player, active_player_ent, active_player_pos, npcs, transforms, physics, hud, m, dt)
	npc_tick_ai(cache, commands, active_player, active_player_ent, active_player_pos, npcs, transforms, char_moves, m, dt)
}
