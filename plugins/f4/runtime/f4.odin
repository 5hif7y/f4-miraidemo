package f4

import "core:fmt"
import "core:os"
import mixer "mirai:audio"
import "mirai:core"
import "mirai:host"
import render "mirai:engine/render"
import "mirai:std/base"
import port "project:plugins/f4/runtime/port"

@(storage,life="machine")
F4_Game :: struct {
	folder: [260]u8 `mirai:"text"`,
}

@(component,shared)
F4_Cell_Target :: struct {
	cell_edid: [64]u8 `mirai:"text"`, // e.g. "SanctuaryExt" or "Vault111Cryo"
	radius:    i32,                   // exterior cell radius around target (default 1 => 3x3)
}

F4_LOD_Request :: struct {
	path:       string,
	base_fo4:   [3]f32,
	is_terrain: bool,
}

@(storage,life="world_host")
F4_Cache :: struct {
	initialized:   bool,
	missing:       bool,
	folder:        string,
	vfs:           port.VFS,
	strings:       port.Strings_Table,
	esm:           port.Form_Store,
	vm:            port.Pex_VM,
	has_fos:       bool,
	fos:           port.FOS_Save,
	rpg:           F4_RPG_State,
	modal_state:   F4_Modal_State,
	container_loot: map[u32][dynamic]F4_Inv_Entry,
	unlocked_refs: map[u32]bool,
	bobby_pins:    i32,
	// World streaming & GPU asset caches
	world_ready:         bool,
	in_frontend:         bool,
	ui_screens_created:  bool,
	player_spawned:      bool,
	player_visual_built: bool,
	third_person:        bool,
	sound_ready:         bool,
	hud_inv_built:       bool,
	origin_fo4:          [3]f32,
	world_id:            u32,
	current_cell_id:     u32,
	in_interior:         bool,
	target_cell_override: u32,
	target_pos_override: [3]f32,
	has_pos_override:    bool,
	pending_teleport:    bool,
	tp_cell_id:          u32,
	tp_world_id:         u32,
	tp_pos_fo4:          [3]f32,
	tp_yaw:              f32,
	tp_label:            string,
	center_gx:           i32,
	center_gy:           i32,
	stream_radius:       i32,
	persistent_cell_id:  u32,
	active_cells:        [dynamic]u32,
	active_cell_set:     map[u32]bool,
	loaded_land_cells:   map[u32]bool,
	active_navms:        [dynamic]port.NavMesh_Data,
	navms_loaded_for:    u32,
	cell_ents:           map[u32][dynamic]core.Entity,
	cell_colliders:      map[u32]i32,
	lod_ents:            [dynamic]core.Entity,
	pending_refs:        [dynamic]u32, // indices into esm.refs waiting to spawn
	pending_actors:      [dynamic]u32, // indices into esm.refs (ACHR) waiting to spawn
	pending_lands:       [dynamic]u32, // indices into esm.lands waiting to build
	pending_lods:        [dynamic]F4_LOD_Request, // distant .btr/.bto LOD chunks
	fos_disabled_refs:   map[u32]bool, // REFR FormIDs disabled/deleted in .fos ChangeForms
	spawned_ents:        [dynamic]core.Entity,
	rig_ents:            [dynamic]core.Entity,
	sun_ent:             core.Entity,
	sky_ent:             core.Entity,
	vol_ent:             core.Entity,
	game_hour:           f32,
	game_hour_init:      bool,
	env_sync_accum:      f32,
	weather_timer:       f32,
	active_weather_id:   u32,
	weather_is_rain:     bool,
	weather_cycle_idx:   i32,
	weather_ids:         [dynamic]u32,
	water_height_mirai:  f32,
	has_water_level:     bool,
	player_swimming:     bool,
	current_cell_light:  port.Cell_Lighting,
	player_visual_ents:  [dynamic]core.Entity,
	weapon_ents:         [dynamic]core.Entity,
	player_skins:        [dynamic]F4_Player_Skin_Entry,
	npc_skins:           [dynamic]F4_NPC_Skin_Entry,
	npc_visuals:         map[core.Entity][dynamic]core.Entity,
	npc_weapons:         map[core.Entity][dynamic]core.Entity,
	projectiles:         [dynamic]F4_Projectile,
	weapon_rt:           F4_Weapon_Runtime,
	vats:                F4_Vats_State,
	stealth_state:       i32, // 0=HIDDEN, 1=CAUTION, 2=DANGER
	last_player_shot_s:  f32,
	player_crouching:    bool,
	player_sprinting:    bool,
	player_aiming:       bool,
	player_grounded:     bool,
	player_cam_pos:      [3]f32,
	player_cam_pitch:    f32,
	fire_cooldown:       f32,
	reload_anim:         f32,
	bash_anim:           f32,
	hit_react_anim:      f32,
	footstep_accum:      f32,
	skeleton:            port.NIF_Skeleton,
	skeleton_loaded:     bool,
	weapon_bone_idx:     i32,
	hkx_skel:            port.HKX_Skeleton,
	nif_to_hkx:          []i32,
	anim_idle:           port.HKX_Animation,
	anim_walk:           port.HKX_Animation,
	anim_run:            port.HKX_Animation,
	anim_wpn_idle:       port.HKX_Animation,
	anim_wpn_walk:       port.HKX_Animation,
	anim_wpn_run:        port.HKX_Animation,
	anim_sneak_idle:     port.HKX_Animation,
	anim_sneak_walk:     port.HKX_Animation,
	anim_sprint:         port.HKX_Animation,
	anim_jump:           port.HKX_Animation,
	equipped_weapon_id:   u32,
	equipped_weapon_name: string,
	weapon_drawn:         bool,
	player_world_pos:     [3]f32,
	player_world_yaw:     f32,
	anim_time:            f32,
	walk_phase:           f32,
	player_speed:         f32,
	fire_anim:            f32,
	save_paths:           [5]string,
	save_thumbs:          [5]base.Asset_Id,
	bk2_player:           port.BK2_Video_Player,
	bk2_tex:              base.Asset_Id,
	bk2_active_kind:      i32, // 0=none, 1=GameIntro_V3_B.bk2, 2=MainMenuLoop.bk2
	mswp_cache:           map[u32][]port.Material_Swap_Entry,
	tex_ids:        map[string]base.Asset_Id,
	mat_ids:        map[string]base.Asset_Id,
	mesh_ids:       map[string]base.Asset_Id,
	fallback_mat:   base.Asset_Id,
	terrain_mat:    base.Asset_Id,
	npc_mat:        base.Asset_Id,
	water_mat:      base.Asset_Id,
	proj_mat:       base.Asset_Id,
	laser_mat:      base.Asset_Id,
	grenade_mat:    base.Asset_Id,
	sound_ui:              mixer.Sound,
	sound_fire:            mixer.Sound,
	sound_fire_pistol:     mixer.Sound,
	sound_fire_rifle:      mixer.Sound,
	sound_fire_laser:      mixer.Sound,
	sound_reload:          mixer.Sound,
	sound_impact:          mixer.Sound,
	sound_explosion:       mixer.Sound,
	sound_footstep:        mixer.Sound,
	sound_melee:           mixer.Sound,
	sound_intro:           mixer.Sound,
	sound_main_theme:      mixer.Sound,
	sound_radio_dcr:       mixer.Sound,
	sound_radio_classical: mixer.Sound,
	music_voice:           mixer.Voice,
	radio_voice:           mixer.Voice,
	meshes_built:    i32,
	refs_spawned:    i32,
	lands_built:     i32,
	lods_built:      i32,
	colliders_built: i32,
	lights_spawned:  i32,
	npcs_spawned:    i32,
}

f4_cache_free :: proc(cache: ^F4_Cache) {
	delete(cache.tp_label)
	delete(cache.active_cells)
	delete(cache.active_cell_set)
	delete(cache.loaded_land_cells)
	for &nm in cache.active_navms {port.navmesh_destroy(&nm)}
	delete(cache.active_navms)
	delete(cache.projectiles)
	f4_npc_skins_free(cache)
	for _, ents in cache.npc_visuals {delete(ents)}
	delete(cache.npc_visuals)
	for _, ents in cache.npc_weapons {delete(ents)}
	delete(cache.npc_weapons)
	for _, ents in cache.cell_ents {delete(ents)}
	delete(cache.cell_ents)
	delete(cache.cell_colliders)
	delete(cache.lod_ents)
	delete(cache.weather_ids)
	delete(cache.pending_refs)
	delete(cache.pending_actors)
	delete(cache.pending_lands)
	for lr in cache.pending_lods {delete(lr.path)}
	delete(cache.pending_lods)
	delete(cache.fos_disabled_refs)
	delete(cache.spawned_ents)
	delete(cache.rig_ents)
	delete(cache.player_visual_ents)
	delete(cache.weapon_ents)
	delete(cache.equipped_weapon_name)
	for _, ents in cache.mswp_cache {
		for e in ents {
			delete(e.original_path)
			delete(e.replacement_path)
		}
		delete(ents)
	}
	delete(cache.mswp_cache)
	f4_player_skins_free(cache)
	port.nif_skeleton_destroy(&cache.skeleton)
	port.hkx_skeleton_destroy(&cache.hkx_skel)
	delete(cache.nif_to_hkx)
	port.hkx_animation_destroy(&cache.anim_idle)
	port.hkx_animation_destroy(&cache.anim_walk)
	port.hkx_animation_destroy(&cache.anim_run)
	port.hkx_animation_destroy(&cache.anim_wpn_idle)
	port.hkx_animation_destroy(&cache.anim_wpn_walk)
	port.hkx_animation_destroy(&cache.anim_wpn_run)
	port.hkx_animation_destroy(&cache.anim_sneak_idle)
	port.hkx_animation_destroy(&cache.anim_sneak_walk)
	port.hkx_animation_destroy(&cache.anim_sprint)
	port.hkx_animation_destroy(&cache.anim_jump)
	for sp in cache.save_paths {delete(sp)}
	port.bk2_player_close(&cache.bk2_player)
	cache.bk2_active_kind = 0
	for k, _ in cache.tex_ids {delete(k)}
	delete(cache.tex_ids)
	for k, _ in cache.mat_ids {delete(k)}
	delete(cache.mat_ids)
	for k, _ in cache.mesh_ids {delete(k)}
	delete(cache.mesh_ids)
	port.fos_destroy(&cache.fos)
	rpg_destroy(&cache.rpg)
	modal_state_free(&cache.modal_state)
	for _, list in cache.container_loot {
		for it in list {delete(it.name)}
		delete(list)
	}
	delete(cache.container_loot)
	delete(cache.unlocked_refs)
	port.pex_vm_destroy(&cache.vm)
	port.esm_destroy(&cache.esm)
	port.strings_destroy(&cache.strings)
	port.vfs_destroy(&cache.vfs)
	delete(cache.folder)
	cache.sound_ui = {}
	cache.sound_fire = {}
	cache.sound_intro = {}
	cache.sound_main_theme = {}
	cache.sound_radio_dcr = {}
	cache.sound_radio_classical = {}
	cache.music_voice = {}
	cache.radio_voice = {}
	cache^ = {}
}

@(component,shared)
F4_Status :: struct {
	ready:         bool,
	missing:       bool,
	archive_count: i32,
	record_count:  i32,
	cell_count:    i32,
	ref_count:     i32,
	meshes_built:  i32,
	refs_spawned:  i32,
	lands_built:   i32,
	message:       [96]u8 `mirai:"text"`,
}

@(step="fixed")
f4_bootstrap :: proc(
	game_cfg: core.Ref(F4_Game),
	app: ^host.App,
	cache: ^F4_Cache,
	assets: ^host.Assets,
	commands: core.Commands,
	statuses: ^core.Table(F4_Status),
	targets: ^core.Table(F4_Cell_Target, .Read),
	players: ^core.Table(F4_Player),
	cameras: ^core.Table(render.Camera, .Read),
	suns: ^core.Table(render.Sun, .Read),
	hud: ^F4_HUD,
	time: core.Time,
) {
	if time.resimulating {return}

	if !cache.initialized {
		cache.initialized = true
		configured := ""
		if game_cfg.ptr != nil {
			configured = base.text_get(game_cfg.ptr.folder[:])
		}
		if configured == "" && app != nil && app.root != "" {
			local := fmt.tprintf("%s/%s", app.root, port.GAME_FOLDER_NAME)
			if port.install_valid(local) {configured = local}
		}
		found := port.install_find(configured)
		if found == "" {
			cache.missing = true
			fmt.println("[f4] Fallout 4 install not found (set F4_GAME, F4_Game.folder, or link 'Fallout 4/' in project root)")
		} else {
			cache.folder = found
			if vfs, vok := port.vfs_init(found); vok {
				cache.vfs = vfs
				cache.strings = port.strings_init()
				_ = port.strings_load_from_vfs(&cache.strings, &cache.vfs)
			}
			esm_path := fmt.tprintf("%s/Data/Fallout4.esm", found)
			if esm, eok := port.esm_load_file(esm_path, lazy_cells = true); eok {
				cache.esm = esm
			} else {
				fmt.printfln("[f4] failed to load %s", esm_path)
			}
			cache.vm = port.pex_vm_init()
			if save_path := os.get_env("F4_SAVE", context.temp_allocator); save_path != "" {
				if fos, fok := port.fos_load_file(save_path); fok {
					cache.fos = fos
					cache.has_fos = true
					fmt.printfln(
						"[f4] imported .fos save: player='%s' lv=%d loc='%s' world=0x%08x cell=(%d,%d) pos=(%.1f,%.1f,%.1f) rot=(%.2f,%.2f,%.2f) hour=%.2f changeforms=%d",
						fos.player_name, fos.player_level, fos.player_location,
						fos.worldspace_id, fos.cell_grid_x, fos.cell_grid_y,
						fos.player_pos.x, fos.player_pos.y, fos.player_pos.z,
						fos.player_rot.x, fos.player_rot.y, fos.player_rot.z,
						fos.game_hour, fos.change_form_count,
					)
				} else {
					fmt.printfln("[f4] failed to import .fos save: %s", save_path)
				}
			}
			fmt.printfln("[f4] mounted %s: %d BA2s, %d ESM records, assets=%v", found, len(cache.vfs.archives), len(cache.esm.records), assets != nil)
		}
	}

	if !cache.missing && len(cache.esm.records) > 0 && assets != nil {
		f4_world_tick(cache, assets, commands, targets, players, cameras, suns, hud, f32(time.dt))
	}

	for &status in core.writable(statuses) {
		status.missing = cache.missing
		status.ready = !cache.missing && len(cache.esm.records) > 0
		status.archive_count = i32(len(cache.vfs.archives))
		status.record_count = i32(len(cache.esm.records))
		status.cell_count = i32(len(cache.esm.cells))
		status.ref_count = i32(len(cache.esm.refs))
		status.meshes_built = cache.meshes_built
		status.refs_spawned = cache.refs_spawned
		status.lands_built = cache.lands_built
		if cache.missing {
			base.text_set(status.message[:], "Fallout 4 install not found (set F4_Game.folder or F4_GAME)")
		} else if status.ready {
			base.text_set(status.message[:], "Fallout 4 world streaming active")
		}
	}
}
