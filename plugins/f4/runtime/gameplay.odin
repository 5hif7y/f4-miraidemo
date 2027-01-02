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
import "mirai:std/base"
import mm "mirai:std/math"
import phys "plugins:physics/runtime"
import port "project:plugins/f4/runtime/port"

PLAYER_EYE_HEIGHT :: f32(1.65)
PLAYER_WALK_SPEED :: f32(5.2)
PLAYER_INTERACT_DIST :: f32(4.5)
PLAYER_FIRE_DIST :: f32(80.0)
PLAYER_MAG_SIZE :: i32(12)
NPC_MAX_ACTIVE :: 12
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
	form_id:      u32,
	base_id:      u32,
	health:       f32,
	max_health:   f32,
	patrol_angle: f32,
	home_pos:     [3]f32,
	alive:        bool,
	name:         [48]u8 `mirai:"text"`,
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
	ap_pct:            f32,
	ammo:              i32,
	hide_hud:          bool,
	pipboy_open:       bool,
	vats_active:       bool,
	npc_count:         i32,
	interact_prompt:   [64]u8  `mirai:"text"`,
	notification:      [96]u8  `mirai:"text"`,
	location:          [48]u8  `mirai:"text"`,
	compass:           [48]u8  `mirai:"text"`,
	inventory_summary: [128]u8 `mirai:"text"`,
}

// Frame-to-fixed bridge for game actions (Fire, Reload, Interact, PipBoy, Vats).
@(storage,life="transient",shared)
F4_Action_Queue :: struct {
	fire:          bool,
	reload:        bool,
	interact:      bool,
	pipboy:        bool,
	vats:          bool,
	camera_toggle: bool,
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

	cache.sound_fire, fire_path = load_matching(cache, m, "sound/fx/wpn/", "_fire_2d", "tail", "dist")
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

@(private="file")
spawn_pending_npcs :: proc(
	cache: ^F4_Cache,
	commands: core.Commands,
) {
	if !cache.world_ready || len(cache.pending_actors) == 0 || cache.npcs_spawned >= NPC_MAX_ACTIVE {return}
	ri := pop(&cache.pending_actors)
	ref := cache.esm.refs[ri]
	pos := fo4_to_mirai_pos(ref.pos, cache.origin_fo4)
	// Lift slightly above ground so character settles cleanly onto LAND mesh.
	pos.y += 1.0

	npc_name := "Settler"
	if base_rec, ok := port.esm_find_by_id(&cache.esm, ref.base_id); ok {
		npc_name = resolve_record_name(cache, base_rec)
	}

	e := core.commands_create(commands)
	core.commands_add(commands, e, core.Transient{})
	core.commands_add(commands, e, core.Transform{
		position = pos,
		rotation = transmute(mm.Quat)[4]f32{0, 0, 0, 1},
		scale    = {0.4, 0.9, 0.4},
	})
	core.commands_add(commands, e, render.Mesh_Renderer{
		shape    = .Capsule,
		material = cache.npc_mat,
		shadows  = true,
	})
	core.commands_add(commands, e, phys.character_default())
	core.commands_add(commands, e, phys.collider_character(0.35, 1.8))
	core.commands_add(commands, e, phys.Character_Move{})
	npc := F4_NPC{
		form_id    = ref.form_id,
		base_id    = ref.base_id,
		health     = 60,
		max_health = 60,
		home_pos   = pos,
		alive      = true,
	}
	base.text_set(npc.name[:], npc_name)
	core.commands_add(commands, e, npc)
	append(&cache.spawned_ents, e)
	cache.npcs_spawned += 1
}

@(step="fixed")
f4_gameplay_tick :: proc(
	cache: ^F4_Cache,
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
	hud: ^F4_HUD,
	m: ^mixer.Mixer,
	time: core.Time,
) {
	if time.resimulating || cache == nil || cache.missing || !cache.world_ready {return}

	ensure_f4_audio_cues(cache, m)
	spawn_player_if_needed(cache, commands, players)
	spawn_pending_npcs(cache, commands)

	dt := f32(time.dt)

	// While Main Menu, Pause Menu, or Pip-Boy is open, freeze gameplay simulation
	// (world streaming in f4_bootstrap continues so the Commonwealth loads live behind the Main Menu).
	ui_open := (menu.ptr != nil && menu.ptr.open) || (pipboy.ptr != nil && pipboy.ptr.open)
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

	// Consume queued game actions
	act: F4_Action_Queue
	if actions != nil {
		act = actions^
		actions^ = {}
	}

	// Update player controller, look, interact, combat, VATS, Pip-Boy, and camera sync
	pit := core.rows(players)
	for pe, _ in core.each(&pit) {
		p := core.edit(players, pe)
		if p == nil {continue}

		if act.pipboy {p.pipboy_open = !p.pipboy_open}
		if cache.rpg.initialized {
			p.max_health = rpg_av_max(&cache.rpg, .Health)
			p.health = rpg_av_current(&cache.rpg, .Health)
			p.max_ap = rpg_av_max(&cache.rpg, .ActionPoints)
		}
		if act.vats {
			if p.ap >= 15 || p.vats_active {p.vats_active = !p.vats_active}
		}
		if p.vats_active {
			if cache.rpg.initialized {
				cache.rpg.avs[.ActionPoints].damage = min(cache.rpg.avs[.ActionPoints].damage + 18.0 * dt, p.max_ap)
				p.ap = rpg_av_current(&cache.rpg, .ActionPoints)
			} else {
				p.ap = max(p.ap - 18.0 * dt, 0)
			}
			if p.ap <= 0 {p.vats_active = false}
		} else {
			if cache.rpg.initialized {
				cache.rpg.avs[.ActionPoints].damage = max(cache.rpg.avs[.ActionPoints].damage - 12.0 * dt, 0)
				p.ap = rpg_av_current(&cache.rpg, .ActionPoints)
			} else {
				p.ap = min(p.ap + 12.0 * dt, p.max_ap)
			}
		}

		// Mouse / stick look
		look := inp.vector(look_in, .Look)
		if !p.pipboy_open {
			p.yaw -= look.x * 0.0025
			p.pitch = clamp(p.pitch + look.y * 0.0025, -1.35, 1.35)
		}

		// Movement via Character_Move (with basic swimming buoyancy when below cell water plane)
		mv := inp.vector(move_in, .Move)
		fwd := [3]f32{-math.sin(p.yaw), 0, -math.cos(p.yaw)}
		right := [3]f32{math.cos(p.yaw), 0, -math.sin(p.yaw)}
		cur_pos := [3]f32{0, 0.05, 0}
		if tr, tok := core.get(transforms, pe); tok {cur_pos = tr.position}
		swimming := cache.has_water_level && cur_pos.y < cache.water_height_mirai - 0.75
		cache.player_swimming = swimming
		move_speed := swimming ? PLAYER_WALK_SPEED * 0.65 : PLAYER_WALK_SPEED
		wish := linalg.normalize0(fwd * mv.y + right * mv.x) * move_speed
		if p.pipboy_open {wish = {}}
		cache.player_speed = linalg.length(wish)

		if cm := core.edit(char_moves, pe); cm != nil {
			cm.value.ground = {velocity = wish, force = 1800}
			cm.value.air = {velocity = wish, force = swimming ? 1200 : 400}
			cm.value.yaw = p.yaw
			cm.value.pace = p.vats_active ? 0.25 : 1.0
			cm.value.launch = swimming ? [3]f32{0, 2.2, 0} : [3]f32{}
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
		if ((cache.has_fos && cache.fos.has_player_loc) || cache.has_pos_override) && mv == {0, 0} && !swimming {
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

		// Camera sync (3rd-person over-the-shoulder or 1st-person) + player character visual sync
		player_pos := [3]f32{0, 0.05, 0}
		if tr, ok := core.get(transforms, pe); ok {
			player_pos = tr.position
		}
		cache.player_world_pos = player_pos
		cache.player_world_yaw = p.yaw
		eye := player_pos + {0, PLAYER_EYE_HEIGHT, 0}
		dir := look_direction(p.yaw, p.pitch)
		cam_rot := look_quat(p.yaw, p.pitch)

		// Sync equipped character visual meshes with player feet & facing yaw
		if len(cache.player_visual_ents) > 0 {
			pyq := linalg.quaternion_angle_axis_f32(p.yaw, {0, 1, 0})
			prot: mm.Quat
			prot.x, prot.y, prot.z, prot.w = pyq.x, pyq.y, pyq.z, pyq.w
			vis_pos := player_pos + {0, 1.66, 0} // FO4 skinned meshes have neck origin at z=0 (~1.66m above feet)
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
			// Over-the-shoulder 3rd-person framing matching Fallout 4 default (character in lower-left third)
			cam_pos = player_pos + {0, 1.72, 0} - dir * 1.56 + right * 0.24
		}

		cit := core.rows(cameras)
		for ce, _ in core.each(&cit) {
			if ctr := core.edit(transforms, ce); ctr != nil {
				ctr.position = cam_pos
				ctr.rotation = cam_rot
			}
			break
		}

		// Hover interact prompt via physics raycast
		prompt := ""
		if physics.ptr != nil {
			if hit, hok := phys.raycast(physics, eye, dir, PLAYER_INTERACT_DIST, ignore = pe); hok {
				if tag, tok := core.get(ref_tags, hit.entity); tok {
					lbl := base.text_get(tag.label[:])
					if lbl != "" {
						if tag.has_xtel {
							verb := cache.in_interior ? "Exit" : "Enter"
							prompt = fmt.tprintf("[E] %s %s", verb, lbl)
						} else if tag.is_container {
							prompt = fmt.tprintf("[E] Loot %s", lbl)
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
						prompt = fmt.tprintf("[E] Loot %s", base.text_get(npc.name[:]))
					}
				}
			}
		}

		// Interact action (E): DOOR XTEL teleportation or Papyrus VM script activation
		if act.interact && physics.ptr != nil {
			if hit, hok := phys.raycast(physics, eye, dir, PLAYER_INTERACT_DIST, ignore = pe); hok {
				if tag := core.edit(ref_tags, hit.entity); tag != nil {
					if tag.has_xtel && tag.xtel_door_id != 0 {
						if dest_cell, dest_world, dok := port.esm_find_ref_cell(&cache.esm, tag.xtel_door_id); dok {
							cache.pending_teleport = true
							cache.tp_cell_id = dest_cell
							cache.tp_world_id = dest_world
							cache.tp_pos_fo4 = tag.xtel_pos
							cache.tp_yaw = -tag.xtel_rot.z
							delete(cache.tp_label)
							dest_lbl := base.text_get(tag.label[:])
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
						lbl := base.text_get(tag.label[:])
						if rpg_add_item(cache, tag.base_id, 1) {
							core.commands_destroy(commands, hit.entity)
							if hud != nil {base.text_set(hud.notification[:], fmt.tprintf("Took %s", lbl))}
							if m != nil && cache.sound_ui != {} {mixer.voice_play(m, cache.sound_ui)}
							continue
						}
					}
					if tag.is_container {
						lbl := base.text_get(tag.label[:])
						msg := rpg_loot_container(cache, tag.form_id, tag.base_id, lbl)
						if hud != nil {base.text_set(hud.notification[:], msg)}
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
						base.text_set(hud.notification[:], fmt.tprintf("Activated %s", base.text_get(tag.label[:])))
					}
					if m != nil && cache.sound_ui != {} {
						mixer.voice_play(m, cache.sound_ui)
					}
				} else if npc, nok := core.get(npcs, hit.entity); nok {
					p.interacted_count += 1
					if npc.alive {
						if hud != nil {
							base.text_set(hud.notification[:], fmt.tprintf("%s: Watch yourself out here.", base.text_get(npc.name[:])))
						}
					} else {
						msg := rpg_loot_container(cache, npc.form_id, npc.base_id, base.text_get(npc.name[:]))
						if hud != nil {base.text_set(hud.notification[:], msg)}
					}
					if m != nil && cache.sound_ui != {} {
						mixer.voice_play(m, cache.sound_ui)
					}
				}
			}
		}

		// Reload action (R) — pulls from real caliber ammo reserve in BGSInventoryList when available
		if act.reload {
			need := PLAYER_MAG_SIZE - p.ammo
			if need > 0 {
				eq_ammo_id := u32(0)
				for it in cache.rpg.items {
					if it.equipped && it.kind == port.TAG_WEAP {
						eq_ammo_id = it.ammo_id
						break
					}
				}
				if eq_ammo_id != 0 {
					avail := cache.rpg.ammo_counts[eq_ammo_id]
					take := min(need, avail)
					if take > 0 {
						p.ammo += take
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
					p.ammo = PLAYER_MAG_SIZE
					if hud != nil {base.text_set(hud.notification[:], "Reloaded weapon")}
				}
			}
		}

		// Fire action (LMB): raycast combat + real WEAP damage + Perk multiplier + XP on kill
		if act.fire && !p.pipboy_open {
			if p.ammo > 0 {
				p.ammo -= 1
				p.shots_fired += 1
				cache.fire_anim = 0.25
				if m != nil && cache.sound_fire != {} {
					mixer.voice_play(m, cache.sound_fire)
				}
				if physics.ptr != nil {
					if hit, hok := phys.raycast(physics, eye, dir, PLAYER_FIRE_DIST, ignore = pe); hok {
						if npc := core.edit(npcs, hit.entity); npc != nil && npc.alive {
							base_dmg := f32(20.0)
							for it in cache.rpg.items {
								if it.equipped && it.kind == port.TAG_WEAP && it.damage > 0 {
									base_dmg = it.damage
									break
								}
							}
							dmg := base_dmg * (p.vats_active ? f32(1.5) : f32(1.0)) * rpg_damage_multiplier(&cache.rpg)
							npc.health = max(npc.health - dmg, 0)
							p.hits += 1
							if npc.health <= 0 {
								npc.alive = false
								leveled := rpg_add_xp(&cache.rpg, 35.0)
								if hud != nil {
									if leveled {
										base.text_set(hud.notification[:], fmt.tprintf("LEVEL UP! Level %d (+35 XP)", cache.rpg.level))
									} else {
										base.text_set(hud.notification[:], fmt.tprintf("Defeated %s (+35 XP)", base.text_get(npc.name[:])))
									}
								}
							} else if hud != nil {
								base.text_set(hud.notification[:], fmt.tprintf("Hit %s (%.0f HP)", base.text_get(npc.name[:]), npc.health))
							}
						}
					}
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

		// Update HUD state
		if hud != nil {
			hud.health_pct = p.max_health > 0 ? p.health / p.max_health : 0
			hud.ap_pct = p.max_ap > 0 ? p.ap / p.max_ap : 0
			hud.ammo = p.ammo
			hud.pipboy_open = p.pipboy_open
			hud.vats_active = p.vats_active
			hud.npc_count = i32(core.count(npcs))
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

	// Update NPC patrol behavior
	nit := core.rows(npcs)
	for ne, _ in core.each(&nit) {
		npc := core.edit(npcs, ne)
		if npc == nil {continue}
		cm := core.edit(char_moves, ne)
		if cm == nil {continue}
		if !npc.alive {
			cm.value.ground = {}
			continue
		}
		npc.patrol_angle += dt * 0.45
		target := npc.home_pos + {math.cos(npc.patrol_angle) * NPC_PATROL_RADIUS, 0, math.sin(npc.patrol_angle) * NPC_PATROL_RADIUS}
		cur_pos := npc.home_pos
		if tr, ok := core.get(transforms, ne); ok {cur_pos = tr.position}
		delta := target - cur_pos
		delta.y = 0
		dir := linalg.normalize0(delta)
		cm.value.ground = {velocity = dir * NPC_PATROL_SPEED, force = 800}
		cm.value.yaw = math.atan2(-dir.x, -dir.z)
	}
	_ = char_states
}
