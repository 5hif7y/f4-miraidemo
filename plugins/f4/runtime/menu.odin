package f4

import "core:fmt"
import "core:os"
import "core:path/filepath"
import "core:sort"
import "core:strings"
import otime "core:time"
import mixer "mirai:audio"
import "mirai:core"
import gui "mirai:engine/gui"
import render "mirai:engine/render"
import "mirai:host"
import "mirai:platform"
import "mirai:rhi"
import "mirai:std/base"
import port "project:plugins/f4/runtime/port"

F4_MENU_UI_HEX   :: "f4000000000000000000000000000002"
F4_PIPBOY_UI_HEX :: "f4000000000000000000000000000003"

F4_Menu_Page :: enum u8 {
	Home,
	Load,
	Settings,
	Controls,
}

F4_Menu_Action :: enum u8 {
	None,
	SkipIntro,
	Continue,
	NewGame,
	ReturnToMainMenu,
	Resume,
	Load0,
	Load1,
	Load2,
	Load3,
	Load4,
	PresetLow,
	PresetMed,
	PresetHigh,
	PresetUltra,
	ToggleVsync,
	ToggleCamera,
	Quit,
}

F4_PipBoy_Tab :: enum u8 {
	STAT,
	INV,
	DATA,
	MAP,
	RADIO,
}

F4_PipBoy_Action :: enum u8 {
	None,
	Close,
	UseStimpak,
	OpenPerkChart,
	UseItem0,
	UseItem1,
	UseItem2,
	UseItem3,
	UseItem4,
	UseItem5,
	InvPrevPage,
	InvNextPage,
	InvFilterAll,
	InvFilterWeap,
	InvFilterArmo,
	InvFilterAid,
	InvFilterMisc,
	InvFilterAmmo,
	TravelCorvega,
	TravelSanctuary,
	TravelRedRocket,
	TravelConcord,
	TravelDiamondCity,
	TravelVault111,
	RadioDCR,
	RadioClassical,
	RadioOff,
}

@(storage,life="transient",shared)
F4_Menu :: struct {
	open:         bool,
	mode:         i32, // 0=Intro, 1=MainMenu, 2=PauseMenu
	intro_phase:  i32, // 0=Bethesda Game Studios, 1=Fallout 4 / Please Stand By
	page:         i32, // 0=Home, 1=Load, 2=Settings, 3=Controls
	action:       F4_Menu_Action,
	save_count:   i32,
	has_video:    bool,
	video_tex:    base.Asset_Id,
	load_thumb:   base.Asset_Id,
	continue_sub: [80]u8 `mirai:"text"`,
	title_sub:    [64]u8 `mirai:"text"`,
	preset_label: [32]u8 `mirai:"text"`,
	vsync_label:  [16]u8 `mirai:"text"`,
	camera_label: [16]u8 `mirai:"text"`,
	fps_label:    [32]u8 `mirai:"text"`,
	save0:        [80]u8 `mirai:"text"`,
	save1:        [80]u8 `mirai:"text"`,
	save2:        [80]u8 `mirai:"text"`,
	save3:        [80]u8 `mirai:"text"`,
	save4:        [80]u8 `mirai:"text"`,
}

@(storage,life="transient",shared)
F4_PipBoy :: struct {
	open:         bool,
	tab:          i32, // 0=STAT, 1=INV, 2=DATA, 3=MAP, 4=RADIO
	action:       F4_PipBoy_Action,
	inv_count:    i32,
	player_name:  [48]u8  `mirai:"text"`,
	level_text:   [48]u8  `mirai:"text"`,
	loc_text:     [48]u8  `mirai:"text"`,
	time_text:    [32]u8  `mirai:"text"`,
	special_text: [80]u8  `mirai:"text"`,
	limbs_text:   [96]u8  `mirai:"text"`,
	perks_text:   [96]u8  `mirai:"text"`,
	gear_summary: [96]u8  `mirai:"text"`,
	hp_text:      [24]u8  `mirai:"text"`,
	ap_text:      [24]u8  `mirai:"text"`,
	status_msg:   [64]u8  `mirai:"text"`,
	stats_text:   [96]u8  `mirai:"text"`,
	world_stats:  [96]u8  `mirai:"text"`,
	coords_text:  [64]u8  `mirai:"text"`,
	cell_text:    [64]u8  `mirai:"text"`,
	radio_status: [48]u8  `mirai:"text"`,
	inv_summary:  [80]u8  `mirai:"text"`,
	inv0:         [64]u8  `mirai:"text"`,
	inv1:         [64]u8  `mirai:"text"`,
	inv2:         [64]u8  `mirai:"text"`,
	inv3:         [64]u8  `mirai:"text"`,
	inv4:         [64]u8  `mirai:"text"`,
	inv5:         [64]u8  `mirai:"text"`,
}

@(private="file")
g_saves_scanned: bool
@(private="file")
g_ui_env_applied: bool
@(private="file")
g_frontend_booted: bool
@(private="file")
g_intro_start_tick: otime.Tick
@(private="file")
g_bk2_last_tick: otime.Tick
@(private="file")
g_bk2_accum_s: f32
@(private="file")
g_intro_audio_started: bool
@(private="file")
g_main_theme_started: bool
@(private="file")
g_vsync_on: bool
@(private="file")
g_radio_channel: int // 0=off, 1=DCR, 2=Classical

@(private="file")
scan_fos_saves :: proc(cache: ^F4_Cache, menu: ^F4_Menu, assets: ^host.Assets) {
	if g_saves_scanned || cache == nil || menu == nil {return}
	g_saves_scanned = true

	dirs := make([dynamic]string, 0, 4, context.temp_allocator)
	if env_dir := os.get_env("F4_SAVES_DIR", context.temp_allocator); env_dir != "" {
		append(&dirs, env_dir)
	}
	if env_save := os.get_env("F4_SAVE", context.temp_allocator); env_save != "" {
		append(&dirs, filepath.dir(env_save))
	}
	if home := os.get_env("HOME", context.temp_allocator); home != "" {
		append(&dirs, fmt.tprintf("%s/.local/share/Steam/steamapps/compatdata/377160/pfx/drive_c/users/steamuser/Documents/My Games/Fallout4/Saves", home))
	}

	found := make([dynamic]string, 0, 16, context.temp_allocator)
	seen := make(map[string]bool, 16, context.temp_allocator)
	for d in dirs {
		if d == "" || !os.exists(d) {continue}
		dh, err := os.open(d)
		if err != nil {continue}
		entries, rerr := os.read_dir(dh, 128, context.temp_allocator)
		os.close(dh)
		if rerr != nil {continue}
		for e in entries {
			if e.type == .Directory {continue}
			if !strings.has_suffix(strings.to_lower(e.name, context.temp_allocator), ".fos") {continue}
			full := fmt.tprintf("%s/%s", d, e.name)
			if seen[full] {continue}
			seen[full] = true
			append(&found, full)
		}
		if len(found) > 0 {break}
	}

	sort.quick_sort_proc(found[:], proc(a, b: string) -> int {
		return strings.compare(b, a) // newest / highest save number first
	})

	slots := [5]^[80]u8{&menu.save0, &menu.save1, &menu.save2, &menu.save3, &menu.save4}
	count: i32 = 0
	for path in found {
		if int(count) >= len(slots) {break}
		lbl := filepath.base(path)
		if fos, ok := port.fos_load_file(path); ok {
			if fos.game_date != "" {
				lbl = fmt.tprintf("LV %d  %s  —  %s  [%s]", fos.player_level, fos.player_name, fos.player_location, fos.game_date)
			} else {
				lbl = fmt.tprintf("LV %d  %s  —  %s", fos.player_level, fos.player_name, fos.player_location)
			}
			if assets != nil && len(fos.screenshot_rgba) > 0 && fos.screenshot_w > 0 && fos.screenshot_h > 0 {
				tkey := fmt.tprintf("fos_thumb_%d", count)
				if tid, tok := host.assets_texture_generate(assets, fos.screenshot_rgba, int(fos.screenshot_w), int(fos.screenshot_h), true, tkey); tok {
					cache.save_thumbs[count] = tid
				}
			}
			port.fos_destroy(&fos)
		}
		base.text_set(slots[count][:], lbl)
		if cache.save_paths[count] != "" {delete(cache.save_paths[count])}
		cache.save_paths[count] = strings.clone(path)
		count += 1
	}
	menu.save_count = count
	if count > 0 {
		menu.load_thumb = cache.save_thumbs[0]
		base.text_set(menu.continue_sub[:], base.text_get(menu.save0[:]))
	} else {
		base.text_set(menu.continue_sub[:], "SANCTUARY HILLS")
	}
}

@(private="file")
preset_name :: proc(q: render.Graphics_Quality) -> string {
	switch q {
	case .Low:    return "LOW"
	case .Medium: return "MEDIUM"
	case .High:   return "HIGH"
	case .Ultra:  return "ULTRA"
	case .Custom: return "CUSTOM"
	}
	return "CUSTOM"
}

@(private="file")
reload_world_at_target :: proc(cache: ^F4_Cache, commands: core.Commands, players: ^core.Table(F4_Player)) {
	cache.target_cell_override = 0
	cache.has_pos_override = false
	cache.game_hour_init = false
	cache.rpg.initialized = false
	f4_clear_world_state(cache, commands, players)
}

@(private="file")
load_fos_slot :: proc(cache: ^F4_Cache, commands: core.Commands, players: ^core.Table(F4_Player), idx: int, hud: ^F4_HUD) {
	if idx < 0 || idx >= len(cache.save_paths) || cache.save_paths[idx] == "" {return}
	if fos, ok := port.fos_load_file(cache.save_paths[idx]); ok {
		port.fos_destroy(&cache.fos)
		cache.fos = fos
		cache.has_fos = true
		reload_world_at_target(cache, commands, players)
		if hud != nil {
			base.text_set(hud.notification[:], fmt.tprintf("Loaded %s (%s)", fos.player_name, fos.player_location))
		}
	}
}

@(private="file")
fast_travel_to :: proc(cache: ^F4_Cache, commands: core.Commands, players: ^core.Table(F4_Player), loc_name: string, pos: [3]f32, gx, gy: i32, hud: ^F4_HUD) {
	cache.has_fos = true
	cache.fos.has_player_loc = true
	cache.fos.worldspace_id = 0x0000003c // Commonwealth
	cache.fos.player_pos = pos
	cache.fos.cell_grid_x = gx
	cache.fos.cell_grid_y = gy
	delete(cache.fos.player_location)
	cache.fos.player_location = strings.clone(loc_name)
	reload_world_at_target(cache, commands, players)
	if hud != nil {
		base.text_set(hud.notification[:], fmt.tprintf("Fast Traveled to %s", loc_name))
	}
}

@(private="file")
play_radio_channel :: proc(cache: ^F4_Cache, m: ^mixer.Mixer, channel: int) {
	if cache == nil || m == nil {return}
	if cache.radio_voice != {} {
		mixer.voice_stop(m, cache.radio_voice)
		cache.radio_voice = {}
	}
	if channel == 0 {return}
	snd: mixer.Sound
	if channel == 1 {
		if cache.sound_radio_dcr == {} {
			for path, _ in cache.vfs.index {
				if !strings.has_suffix(path, ".xwm") && !strings.has_suffix(path, ".wav") {continue}
				if !strings.contains(path, "radio") {continue}
				if strings.contains(path, "classical") {continue}
				if raw, rok := port.vfs_read(&cache.vfs, path, context.temp_allocator); rok {
					if pcm, ch, sr, dok := port.audio_decode_pcm(raw, context.temp_allocator); dok && len(pcm) > 0 {
						if s, err := mixer.sound_create(m, pcm, ch, sr); err == .None {
							cache.sound_radio_dcr = s
							fmt.printfln("[f4] Pip-Boy Radio (DCR) loaded: %s (%dHz, %dch)", path, sr, ch)
							break
						}
					}
				}
			}
		}
		snd = cache.sound_radio_dcr
	} else if channel == 2 {
		if cache.sound_radio_classical == {} {
			for path, _ in cache.vfs.index {
				if !strings.has_suffix(path, ".xwm") && !strings.has_suffix(path, ".wav") {continue}
				if !strings.contains(path, "classical") {continue}
				if raw, rok := port.vfs_read(&cache.vfs, path, context.temp_allocator); rok {
					if pcm, ch, sr, dok := port.audio_decode_pcm(raw, context.temp_allocator); dok && len(pcm) > 0 {
						if s, err := mixer.sound_create(m, pcm, ch, sr); err == .None {
							cache.sound_radio_classical = s
							fmt.printfln("[f4] Pip-Boy Radio (Classical) loaded: %s (%dHz, %dch)", path, sr, ch)
							break
						}
					}
				}
			}
		}
		snd = cache.sound_radio_classical
	}
	if snd != {} {
		cache.radio_voice = mixer.voice_play(m, snd)
	}
}

@(private="file")
stop_frontend_music :: proc(cache: ^F4_Cache, m: ^mixer.Mixer) {
	if cache == nil || m == nil {return}
	if cache.music_voice != {} {
		mixer.voice_stop(m, cache.music_voice)
		cache.music_voice = {}
	}
}

@(private="file")
switch_frontend_video :: proc(cache: ^F4_Cache, menu: ^F4_Menu, assets: ^host.Assets, kind: i32) {
	if cache == nil || menu == nil {return}
	if cache.bk2_active_kind == kind {return}
	port.bk2_player_close(&cache.bk2_player)
	cache.bk2_active_kind = 0
	menu.has_video = false
	g_bk2_accum_s = 0
	g_bk2_last_tick = otime.tick_now()

	if kind == 0 || cache.folder == "" || assets == nil {return}
	filename := kind == 1 ? "GameIntro_V3_B.bk2" : "MainMenuLoop.bk2"
	loop := kind == 2
	path := fmt.tprintf("%s/Data/Video/%s", cache.folder, filename)
	if p, ok := port.bk2_player_open(path, loop = loop, half_res = true); ok {
		cache.bk2_player = p
		cache.bk2_active_kind = kind
		if port.bk2_player_step_frame(&cache.bk2_player) {
			if cache.bk2_tex == {} {
				if tid, tok := host.assets_texture_generate(assets, cache.bk2_player.rgba_buf, cache.bk2_player.out_w, cache.bk2_player.out_h, true, "f4_bk2_video"); tok {
					cache.bk2_tex = tid
				}
			} else {
				_ = host.assets_texture_regenerate(assets, cache.bk2_tex, cache.bk2_player.rgba_buf, cache.bk2_player.out_w, cache.bk2_player.out_h, true, "f4_bk2_video")
			}
			if cache.bk2_tex != {} {
				menu.video_tex = cache.bk2_tex
				menu.has_video = true
			}
		}
		fmt.printfln("[f4] BK2 video started: %s (%dx%d -> %dx%d @ %.1f fps, %d frames)",
			filename, cache.bk2_player.bk.width, cache.bk2_player.bk.height,
			cache.bk2_player.out_w, cache.bk2_player.out_h, cache.bk2_player.fps, len(cache.bk2_player.bk.frames))
	}
}

@(private="file")
tick_frontend_video :: proc(cache: ^F4_Cache, menu: ^F4_Menu, assets: ^host.Assets) {
	if cache == nil || menu == nil || assets == nil || !cache.bk2_player.open || cache.bk2_tex == {} {return}
	now := otime.tick_now()
	dt := f32(otime.duration_seconds(otime.tick_diff(g_bk2_last_tick, now)))
	g_bk2_last_tick = now
	if dt < 0 || dt > 0.25 {dt = 1.0 / 30.0}
	g_bk2_accum_s += dt
	frame_dur := cache.bk2_player.fps > 1.0 ? (1.0 / cache.bk2_player.fps) : (1.0 / 30.0)
	if g_bk2_accum_s >= frame_dur {
		g_bk2_accum_s -= frame_dur
		if g_bk2_accum_s > frame_dur * 2.0 {g_bk2_accum_s = 0}
		if port.bk2_player_step_frame(&cache.bk2_player) {
			_ = host.assets_texture_regenerate(assets, cache.bk2_tex, cache.bk2_player.rgba_buf, cache.bk2_player.out_w, cache.bk2_player.out_h, true, "f4_bk2_video")
			menu.video_tex = cache.bk2_tex
			menu.has_video = true
		}
	}
}

@(private="file")
start_intro_audio :: proc(cache: ^F4_Cache, m: ^mixer.Mixer) {
	if cache == nil || m == nil || g_intro_audio_started {return}
	g_intro_audio_started = true
	if cache.sound_intro == {} && cache.folder != "" {
		bk2_path := fmt.tprintf("%s/Data/Video/GameIntro_V3_B.bk2", cache.folder)
		if os.exists(bk2_path) {
			sr := 48000
			ch := 2
			if bk, bok := port.bk2_load_file(bk2_path, context.temp_allocator); bok {
				if len(bk.audio_tracks) > 0 {
					if bk.audio_tracks[0].sample_rate > 0 {sr = int(bk.audio_tracks[0].sample_rate)}
					if bk.audio_tracks[0].channels > 0 {ch = bk.audio_tracks[0].channels}
				}
				port.bk2_destroy(&bk, context.temp_allocator)
			}
			if pcm, ok := port.bk2_decode_audio_track_pcm(bk2_path, 0, 11.0, context.temp_allocator); ok && len(pcm) > 0 {
				if s, err := mixer.sound_create(m, pcm, ch, sr); err == .None {
					cache.sound_intro = s
					fmt.printfln("[f4] Intro BK2 audio loaded: %s (%dHz, %dch)", bk2_path, sr, ch)
				}
			}
		}
	}
	if cache.sound_intro != {} {
		stop_frontend_music(cache, m)
		cache.music_voice = mixer.voice_play(m, cache.sound_intro)
	}
}

@(private="file")
start_main_theme :: proc(cache: ^F4_Cache, m: ^mixer.Mixer) {
	if cache == nil || m == nil || g_main_theme_started {return}
	g_main_theme_started = true
	if cache.sound_main_theme == {} {
		if raw, rok := port.vfs_read(&cache.vfs, "music/special/mus_maintheme.xwm", context.temp_allocator); rok {
			if pcm, ch, sr, dok := port.audio_decode_pcm(raw, context.temp_allocator); dok && len(pcm) > 0 {
				if s, err := mixer.sound_create(m, pcm, ch, sr); err == .None {
					cache.sound_main_theme = s
					fmt.printfln("[f4] Main Menu theme loaded: music/special/mus_maintheme.xwm (%dHz, %dch)", sr, ch)
				}
			}
		}
	}
	if cache.sound_main_theme != {} {
		stop_frontend_music(cache, m)
		cache.music_voice = mixer.voice_play(m, cache.sound_main_theme)
	}
}

// Frame-rate UI controller for Intro, Main Menu, Pause Menu & Pip-Boy 3000.
@(step="frame")
f4_ui_controller :: proc(
	app: ^host.App,
	cache: ^F4_Cache,
	assets: ^host.Assets,
	commands: core.Commands,
	events: core.Ref(gui.UI_Events),
	settings: ^render.Graphics_Settings,
	menu: ^F4_Menu,
	pipboy: ^F4_PipBoy,
	modal: ^F4_Modal,
	hud: ^F4_HUD,
	actions: ^F4_Action_Queue,
	players: ^core.Table(F4_Player),
	inventories: ^core.Table(F4_Inventory, .Read),
	m: ^mixer.Mixer,
	time: core.Time,
) {
	if cache == nil || menu == nil || pipboy == nil {return}

	scan_fos_saves(cache, menu, assets)

	// Authentic Fallout 4 startup flow: Intro Logos (with GameIntro_V3_B.bk2 audio) -> Main Menu (with mus_maintheme.xwm).
	// Skipped automatically when launching automated captures (F4_SKIP_INTRO=1, F4_SAVE, F4_OPEN_MENU, F4_OPEN_PIPBOY).
	if !g_frontend_booted && cache.initialized && !cache.missing {
		g_frontend_booted = true
		skip := os.get_env("F4_SKIP_INTRO", context.temp_allocator) == "1" ||
			os.get_env("F4_SAVE", context.temp_allocator) != "" ||
			os.get_env("F4_OPEN_MENU", context.temp_allocator) == "1" ||
			os.get_env("F4_OPEN_PIPBOY", context.temp_allocator) == "1"
		if skip {
			cache.in_frontend = false
			menu.mode = 2
		} else {
			cache.in_frontend = true
			menu.open = true
			menu.mode = 0 // Intro
			menu.intro_phase = 0
			menu.page = 0
			g_intro_start_tick = otime.tick_now()
			switch_frontend_video(cache, menu, assets, 1) // GameIntro_V3_B.bk2
			start_intro_audio(cache, m)
		}
	}

	// Stream active Bink 2 video frames for Intro (GameIntro_V3_B.bk2) and Main Menu (MainMenuLoop.bk2)
	if menu.open && (menu.mode == 0 || menu.mode == 1) {
		tick_frontend_video(cache, menu, assets)
	}

	// Advance Intro sequence (real GameIntro_V3_B.bk2 playback -> MainMenuLoop.bk2 + mus_maintheme.xwm)
	if menu.open && menu.mode == 0 {
		elapsed := f32(otime.duration_seconds(otime.tick_since(g_intro_start_tick)))
		skip_now := false
		if app != nil && app.platform != nil {
			pf := platform.input_frame(app.platform)
			if .Enter in pf.keys_pressed || .Space in pf.keys_pressed || .Escape in pf.keys_pressed || .Left in pf.mouse_pressed {
				skip_now = true
			}
		}
		video_done := cache.bk2_active_kind == 1 && cache.bk2_player.finished
		fallback_done := cache.bk2_active_kind != 1 && elapsed >= 9.5
		if skip_now || video_done || fallback_done {
			menu.mode = 1
			menu.page = 0
			switch_frontend_video(cache, menu, assets, 2) // MainMenuLoop.bk2
			start_main_theme(cache, m)
		} else if elapsed < 4.5 {
			menu.intro_phase = 0
		} else {
			menu.intro_phase = 1
		}
	}

	// Optional env var overrides for automated UI captures (F4_OPEN_MENU=1, F4_OPEN_PIPBOY=1, F4_PIPBOY_TAB=INV)
	if !g_ui_env_applied && cache.world_ready && cache.refs_spawned >= 120 {
		g_ui_env_applied = true
		if os.get_env("F4_OPEN_MENU", context.temp_allocator) == "1" {
			menu.open = true
			menu.mode = 1
			menu.page = 0
			switch_frontend_video(cache, menu, assets, 2)
			start_main_theme(cache, m)
		} else if os.get_env("F4_OPEN_PIPBOY", context.temp_allocator) == "1" {
			pipboy.open = true
			switch strings.to_upper(os.get_env("F4_PIPBOY_TAB", context.temp_allocator), context.temp_allocator) {
			case "INV":   pipboy.tab = 1
			case "DATA":  pipboy.tab = 2
			case "MAP":   pipboy.tab = 3
			case "RADIO": pipboy.tab = 4
			case:         pipboy.tab = 0
			}
		}
	}

	// Escape / Menu toggle
	if gui.menu_pressed(events) {
		if menu.open && menu.mode == 0 {
			// Skip intro directly to Main Menu
			menu.mode = 1
			menu.page = 0
			switch_frontend_video(cache, menu, assets, 2)
			start_main_theme(cache, m)
		} else if modal != nil && modal.open {
			modal.open = false
			modal.kind = 0
			if m != nil && cache.sound_ui != {} {mixer.voice_play(m, cache.sound_ui)}
		} else if pipboy.open {
			pipboy.open = false
			if m != nil && cache.sound_ui != {} {mixer.voice_play(m, cache.sound_ui)}
		} else if menu.open {
			if menu.page != 0 {
				menu.page = 0
			} else if !cache.in_frontend {
				menu.open = false
			}
			if m != nil && cache.sound_ui != {} {mixer.voice_play(m, cache.sound_ui)}
		} else {
			menu.open = true
			menu.mode = 2 // PauseMenu
			menu.page = 0
			if m != nil && cache.sound_ui != {} {mixer.voice_play(m, cache.sound_ui)}
		}
	}

	// Tab toggles Pip-Boy (consume immediately in frame step so it works while paused!)
	if actions != nil && actions.pipboy {
		actions.pipboy = false
		if !menu.open && (modal == nil || !modal.open) {
			pipboy.open = !pipboy.open
			if m != nil && cache.sound_ui != {} {mixer.voice_play(m, cache.sound_ui)}
		}
	}

	// Quick modal hotkeys (T=Wait, B=Favorites, L=PerkChart)
	if actions != nil && !menu.open && !pipboy.open && modal != nil {
		if actions.open_wait {
			actions.open_wait = false
			if modal.open && modal.kind == i32(F4_Modal_Kind.Wait) {modal.open = false} else {modal_open_wait(cache, modal)}
			if m != nil && cache.sound_ui != {} {mixer.voice_play(m, cache.sound_ui)}
		} else if actions.open_favorites {
			actions.open_favorites = false
			if modal.open && modal.kind == i32(F4_Modal_Kind.Favorites) {modal.open = false} else {modal_open_favorites(cache, modal)}
			if m != nil && cache.sound_ui != {} {mixer.voice_play(m, cache.sound_ui)}
		} else if actions.open_perk_chart {
			actions.open_perk_chart = false
			if modal.open && modal.kind == i32(F4_Modal_Kind.LevelUp) {modal.open = false} else {modal_open_levelup(cache, modal)}
			if m != nil && cache.sound_ui != {} {mixer.voice_play(m, cache.sound_ui)}
		}
	}

	// V toggles 1st / 3rd person camera live
	if actions != nil && actions.camera_toggle {
		actions.camera_toggle = false
		cache.third_person = !cache.third_person
		if hud != nil {
			base.text_set(hud.notification[:], cache.third_person ? "Camera: 3rd Person" : "Camera: 1st Person")
		}
	}

	// Handle Menu actions
	if menu.action != .None {
		act := menu.action
		menu.action = .None
		if m != nil && cache.sound_ui != {} {mixer.voice_play(m, cache.sound_ui)}
		switch act {
		case .None:
		case .SkipIntro:
			menu.mode = 1
			menu.page = 0
			switch_frontend_video(cache, menu, assets, 2)
			start_main_theme(cache, m)
		case .Continue:
			stop_frontend_music(cache, m)
			switch_frontend_video(cache, menu, assets, 0)
			cache.in_frontend = false
			if menu.save_count > 0 {
				load_fos_slot(cache, commands, players, 0, hud)
			}
			menu.mode = 2
			menu.open = false
		case .NewGame:
			stop_frontend_music(cache, m)
			switch_frontend_video(cache, menu, assets, 0)
			cache.in_frontend = false
			fast_travel_to(cache, commands, players, "Sanctuary Hills", {-73000.0, 90000.0, 7400.0}, -18, 22, hud)
			menu.mode = 2
			menu.open = false
		case .ReturnToMainMenu:
			cache.in_frontend = true
			menu.mode = 1
			menu.page = 0
			switch_frontend_video(cache, menu, assets, 2)
			g_main_theme_started = false
			start_main_theme(cache, m)
		case .Resume:
			stop_frontend_music(cache, m)
			switch_frontend_video(cache, menu, assets, 0)
			cache.in_frontend = false
			menu.open = false
		case .Load0:
			stop_frontend_music(cache, m)
			switch_frontend_video(cache, menu, assets, 0)
			cache.in_frontend = false
			load_fos_slot(cache, commands, players, 0, hud)
			menu.mode = 2
			menu.open = false
		case .Load1:
			stop_frontend_music(cache, m)
			switch_frontend_video(cache, menu, assets, 0)
			cache.in_frontend = false
			load_fos_slot(cache, commands, players, 1, hud)
			menu.mode = 2
			menu.open = false
		case .Load2:
			stop_frontend_music(cache, m)
			switch_frontend_video(cache, menu, assets, 0)
			cache.in_frontend = false
			load_fos_slot(cache, commands, players, 2, hud)
			menu.mode = 2
			menu.open = false
		case .Load3:
			stop_frontend_music(cache, m)
			switch_frontend_video(cache, menu, assets, 0)
			cache.in_frontend = false
			load_fos_slot(cache, commands, players, 3, hud)
			menu.mode = 2
			menu.open = false
		case .Load4:
			stop_frontend_music(cache, m)
			switch_frontend_video(cache, menu, assets, 0)
			cache.in_frontend = false
			load_fos_slot(cache, commands, players, 4, hud)
			menu.mode = 2
			menu.open = false
		case .PresetLow:
			if settings != nil {render.graphics_preset_apply(settings, .Low)}
		case .PresetMed:
			if settings != nil {render.graphics_preset_apply(settings, .Medium)}
		case .PresetHigh:
			if settings != nil {render.graphics_preset_apply(settings, .High)}
		case .PresetUltra:
			if settings != nil {render.graphics_preset_apply(settings, .Ultra)}
		case .ToggleVsync:
			g_vsync_on = !g_vsync_on
			if app != nil && app.device != nil && app.platform != nil {
				app.paced = g_vsync_on
				rhi.swapchain_set_vsync(app.device, g_vsync_on)
				platform.set_pacing(app.platform, {limit = 0, vsync = g_vsync_on})
			}
		case .ToggleCamera:
			cache.third_person = !cache.third_person
		case .Quit:
			if app != nil {host.app_exit(app, 0)}
		}
	}

	// Handle Pip-Boy actions
	if pipboy.action != .None {
		pact := pipboy.action
		pipboy.action = .None
		if m != nil && cache.sound_ui != {} {mixer.voice_play(m, cache.sound_ui)}
		switch pact {
		case .None:
		case .Close:
			pipboy.open = false
		case .UseStimpak:
			msg := rpg_use_stimpak(cache)
			base.text_set(pipboy.status_msg[:], msg)
		case .OpenPerkChart:
			pipboy.open = false
			modal_open_levelup(cache, modal)
		case .UseItem0, .UseItem1, .UseItem2, .UseItem3, .UseItem4, .UseItem5:
			slot := int(pact) - int(F4_PipBoy_Action.UseItem0)
			if slot >= 0 && slot < 6 {
				idx := int(cache.rpg.visible_indices[slot])
				if idx >= 0 {
					msg := rpg_use_or_equip_item(cache, idx)
					base.text_set(pipboy.status_msg[:], msg)
				}
			}
		case .InvPrevPage:
			cache.rpg.inv_page = max(cache.rpg.inv_page - 1, 0)
		case .InvNextPage:
			cache.rpg.inv_page += 1
		case .InvFilterAll:
			cache.rpg.inv_filter = 0; cache.rpg.inv_page = 0
		case .InvFilterWeap:
			cache.rpg.inv_filter = 1; cache.rpg.inv_page = 0
		case .InvFilterArmo:
			cache.rpg.inv_filter = 2; cache.rpg.inv_page = 0
		case .InvFilterAid:
			cache.rpg.inv_filter = 3; cache.rpg.inv_page = 0
		case .InvFilterMisc:
			cache.rpg.inv_filter = 4; cache.rpg.inv_page = 0
		case .InvFilterAmmo:
			cache.rpg.inv_filter = 5; cache.rpg.inv_page = 0
		case .TravelCorvega:
			fast_travel_to(cache, commands, players, "Corvega Assembly Plant", {-33534.6, 33284.5, 4769.1}, -9, 8, hud)
			pipboy.open = false
		case .TravelSanctuary:
			fast_travel_to(cache, commands, players, "Sanctuary Hills", {-73000.0, 90000.0, 7400.0}, -18, 22, hud)
			pipboy.open = false
		case .TravelRedRocket:
			fast_travel_to(cache, commands, players, "Red Rocket Truck Stop", {-59400.0, 79500.0, 6250.0}, -15, 19, hud)
			pipboy.open = false
		case .TravelConcord:
			fast_travel_to(cache, commands, players, "Concord", {-47800.0, 65000.0, 5600.0}, -12, 15, hud)
			pipboy.open = false
		case .TravelDiamondCity:
			fast_travel_to(cache, commands, players, "Diamond City", {-18500.0, -25500.0, 2100.0}, -5, -7, hud)
			pipboy.open = false
		case .TravelVault111:
			fast_travel_to(cache, commands, players, "Vault 111 Exterior", {-84000.0, 95500.0, 9800.0}, -21, 23, hud)
			pipboy.open = false
		case .RadioDCR:
			g_radio_channel = 1
			play_radio_channel(cache, m, 1)
			base.text_set(pipboy.status_msg[:], "TUNED: DIAMOND CITY RADIO")
		case .RadioClassical:
			g_radio_channel = 2
			play_radio_channel(cache, m, 2)
			base.text_set(pipboy.status_msg[:], "TUNED: CLASSICAL RADIO")
		case .RadioOff:
			g_radio_channel = 0
			play_radio_channel(cache, m, 0)
			base.text_set(pipboy.status_msg[:], "RADIO OFF")
		}
	}

	// Sync Menu & Pip-Boy live readouts
	loc_name := cache.has_fos && cache.fos.player_location != "" ? cache.fos.player_location : "Sanctuary Hills"
	base.text_set(menu.title_sub[:], fmt.tprintf("COMMONWEALTH  —  %s", strings.to_upper(loc_name, context.temp_allocator)))
	if settings != nil {
		base.text_set(menu.preset_label[:], preset_name(render.graphics_quality_of(settings^)))
	}
	base.text_set(menu.vsync_label[:], g_vsync_on ? "ON" : "OFF")
	base.text_set(menu.camera_label[:], cache.third_person ? "3RD PERSON" : "1ST PERSON")
	if app != nil {
		base.text_set(menu.fps_label[:], fmt.tprintf("%.1f FPS", app.stats.fps))
	}

	if hud != nil {
		hud.hide_hud = menu.open || pipboy.open || (modal != nil && modal.open)
		hud.pipboy_open = pipboy.open
	}

	// Populate Pip-Boy readouts from live ActorValueStorage & BGSInventoryList
	pname := cache.has_fos && cache.fos.player_name != "" ? cache.fos.player_name : "Sole Survivor"
	plvl := cache.rpg.initialized ? cache.rpg.level : (cache.has_fos && cache.fos.player_level > 0 ? i32(cache.fos.player_level) : 1)
	ghour := cache.game_hour_init ? cache.game_hour : (cache.has_fos ? cache.fos.game_hour : f32(12.0))
	hh := int(ghour) % 24
	mm_min := int((ghour - f32(int(ghour))) * 60.0)
	base.text_set(pipboy.player_name[:], fmt.tprintf("PIP-BOY 3000 MK IV  —  %s", strings.to_upper(pname, context.temp_allocator)))
	base.text_set(pipboy.level_text[:], fmt.tprintf("LV %d (XP %.0f/%.0f)  |  DR %.0f  |  RADS %.0f  |  CAPS %d",
		plvl, cache.rpg.xp, cache.rpg.xp_next, rpg_av_max(&cache.rpg, .DamageResist), rpg_av_max(&cache.rpg, .Rads), cache.rpg.caps))
	base.text_set(pipboy.loc_text[:], strings.to_upper(loc_name, context.temp_allocator))
	base.text_set(pipboy.time_text[:], fmt.tprintf("%02d:%02d  (2287)", hh, mm_min))
	base.text_set(pipboy.special_text[:], fmt.tprintf("S %.0f   P %.0f   E %.0f   C %.0f   I %.0f   A %.0f   L %.0f",
		rpg_av_max(&cache.rpg, .Strength), rpg_av_max(&cache.rpg, .Perception), rpg_av_max(&cache.rpg, .Endurance),
		rpg_av_max(&cache.rpg, .Charisma), rpg_av_max(&cache.rpg, .Intelligence), rpg_av_max(&cache.rpg, .Agility), rpg_av_max(&cache.rpg, .Luck)))
	base.text_set(pipboy.limbs_text[:], fmt.tprintf("LIMBS: HD %.0f%%  TR %.0f%%  LA %.0f%%  RA %.0f%%  LL %.0f%%  RL %.0f%%",
		rpg_av_current(&cache.rpg, .LimbHead), rpg_av_current(&cache.rpg, .LimbTorso),
		rpg_av_current(&cache.rpg, .LimbLArm), rpg_av_current(&cache.rpg, .LimbRArm),
		rpg_av_current(&cache.rpg, .LimbLLeg), rpg_av_current(&cache.rpg, .LimbRLeg)))
	if len(cache.rpg.perks) > 0 {
		psb := strings.builder_make(context.temp_allocator)
		strings.write_string(&psb, "PERKS: ")
		for pk, pi in cache.rpg.perks {
			if pi > 0 {strings.write_string(&psb, ", ")}
			strings.write_string(&psb, pk.name)
		}
		base.text_set(pipboy.perks_text[:], strings.to_string(psb))
	} else {
		base.text_set(pipboy.perks_text[:], fmt.tprintf("PERKS: NONE  |  PERK POINTS AVAILABLE: %d  (PRESS L)", cache.rpg.perk_points))
	}
	wpn_lbl := cache.equipped_weapon_name != "" ? strings.to_upper(cache.equipped_weapon_name, context.temp_allocator) : "UNARMED"
	base.text_set(pipboy.gear_summary[:], fmt.tprintf("WEAPON: %s  |  WT %.1f/%.0f  |  FX %d",
		wpn_lbl, cache.rpg.total_weight, rpg_av_max(&cache.rpg, .CarryWeight), len(cache.rpg.effects)))
	pfo4 := mirai_to_fo4_pos(cache.player_world_pos, cache.origin_fo4)
	base.text_set(pipboy.coords_text[:], fmt.tprintf("FO4 POS: (%.0f, %.0f, %.0f)", pfo4.x, pfo4.y, pfo4.z))
	if cache.in_interior {
		base.text_set(pipboy.cell_text[:], fmt.tprintf("INTERIOR CELL: 0x%08x", cache.current_cell_id))
	} else {
		base.text_set(pipboy.cell_text[:], fmt.tprintf("EXTERIOR CELL: (%d, %d)   ACTIVE CELLS: %d", cache.center_gx, cache.center_gy, len(cache.active_cells)))
	}
	if cache.has_fos && len(cache.fos.misc_stats) > 0 {
		locs, kills, quests: i32
		for ms in cache.fos.misc_stats {
			switch ms.name {
			case "Locations Discovered": locs = ms.value
			case "People Killed", "Creatures Killed": kills += ms.value
			case "Quests Completed": quests = ms.value
			}
		}
		base.text_set(pipboy.world_stats[:], fmt.tprintf("SAVE STATS: %d LOCS  |  %d KILLS  |  %d QUESTS  |  %d REFS", locs, kills, quests, cache.refs_spawned))
	} else {
		base.text_set(pipboy.world_stats[:], fmt.tprintf("WORLD: %d REFS  |  %d MESHES  |  %d LANDS", cache.refs_spawned, cache.meshes_built, cache.lands_built))
	}
	switch g_radio_channel {
	case 1:  base.text_set(pipboy.radio_status[:], "SIGNAL: DIAMOND CITY RADIO (ON AIR)")
	case 2:  base.text_set(pipboy.radio_status[:], "SIGNAL: CLASSICAL RADIO (ON AIR)")
	case:    base.text_set(pipboy.radio_status[:], "SIGNAL: OFF")
	}

	if players != nil {
		pit := core.rows(players)
		for pe, _ in core.each(&pit) {
			if p, ok := core.get(players, pe); ok {
				base.text_set(pipboy.hp_text[:], fmt.tprintf("HP %.0f/%.0f", p.health, p.max_health))
				base.text_set(pipboy.ap_text[:], fmt.tprintf("AP %.0f/%.0f", p.ap, p.max_ap))
				base.text_set(pipboy.stats_text[:], fmt.tprintf("SHOTS: %d   HITS: %d   INTERACTED: %d   AMMO: %d", p.shots_fired, p.hits, p.interacted_count, p.ammo))
				// Populate paginated, filterable dynamic BGSInventoryList into Pip-Boy INV
				filtered := make([dynamic]i32, 0, len(cache.rpg.items), context.temp_allocator)
				for it, idx in cache.rpg.items {
					ok_f := false
					switch cache.rpg.inv_filter {
					case 0: ok_f = true
					case 1: ok_f = it.kind == port.TAG_WEAP
					case 2: ok_f = it.kind == port.TAG_ARMO
					case 3: ok_f = it.kind == port.TAG_ALCH
					case 4: ok_f = it.kind == port.TAG_MISC
					case 5: ok_f = it.kind == port.TAG_AMMO
					}
					if ok_f {append(&filtered, i32(idx))}
				}
				max_page := max((i32(len(filtered)) - 1) / 6, 0)
				cache.rpg.inv_page = clamp(cache.rpg.inv_page, 0, max_page)
				start_i := int(cache.rpg.inv_page) * 6
				inv_slots := [6]^[64]u8{&pipboy.inv0, &pipboy.inv1, &pipboy.inv2, &pipboy.inv3, &pipboy.inv4, &pipboy.inv5}
				for s in 0 ..< 6 {cache.rpg.visible_indices[s] = -1}
				shown := 0
				for s in 0 ..< 6 {
					fi := start_i + s
					if fi >= len(filtered) {break}
					idx := filtered[fi]
					it := cache.rpg.items[idx]
					cache.rpg.visible_indices[s] = idx
					eq_mark := it.equipped ? "*" : " "
					kstr := string(it.kind[:])
					base.text_set(inv_slots[s][:], fmt.tprintf("%s[%s] %s (x%d)  WT %.1f", eq_mark, kstr, it.name, it.count, it.weight))
					shown += 1
				}
				pipboy.inv_count = i32(shown)
				base.text_set(pipboy.inv_summary[:], fmt.tprintf("ITEMS: %d  |  WT %.1f/%.0f  |  CAPS: %d  |  PAGE %d/%d",
					len(filtered), cache.rpg.total_weight, rpg_av_max(&cache.rpg, .CarryWeight), cache.rpg.caps, cache.rpg.inv_page + 1, max_page + 1))
			}
			break
		}
	}
}
