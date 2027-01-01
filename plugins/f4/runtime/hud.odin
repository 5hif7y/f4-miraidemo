package f4

import "core:fmt"
import "core:math"
import "core:os"
import "core:strings"
import "mirai:core"
import render "mirai:engine/render"
import "mirai:host"
import "mirai:platform"
import gpu "mirai:render"
import "mirai:rhi"
import "mirai:std/base"

F4_HUD_UI_HEX :: "f4000000000000000000000000000001"

@(private="file")
g_pacing_configured: bool
@(private="file")
g_profile_logged_60: bool
@(private="file")
g_profile_logged_240: bool
@(private="file")
g_profile_logged_500: bool

@(private="package")
compass_string :: proc(yaw: f32) -> string {
	// Convert yaw (radians, 0 = -Z / North) into 0..360 compass heading (0=N, 90=E, 180=S, 270=W).
	deg := math.mod(-yaw * 180.0 / math.PI, 360.0)
	if deg < 0 {deg += 360.0}

	// Render a crisp 29-character sliding tape centered on current heading (step = 5 deg per char => ±70 deg FOV).
	buf: [32]u8
	HALF :: 14
	for i in -HALF ..= HALF {
		a := math.mod(deg + f32(i) * 5.0, 360.0)
		if a < 0 {a += 360.0}
		idx := i + HALF
		ch := u8(' ')
		ai := int(math.round(a)) % 360
		switch {
		case ai == 0 || ai == 360 || abs(ai - 0) <= 2 || abs(ai - 360) <= 2: ch = 'N'
		case abs(ai - 90) <= 2:  ch = 'E'
		case abs(ai - 180) <= 2: ch = 'S'
		case abs(ai - 270) <= 2: ch = 'W'
		case abs(ai - 45) <= 2 || abs(ai - 135) <= 2 || abs(ai - 225) <= 2 || abs(ai - 315) <= 2: ch = '|'
		case (ai % 15) <= 2 || (ai % 15) >= 13: ch = '.'
		}
		buf[idx] = ch
	}
	return strings.clone(string(buf[:HALF * 2 + 1]), context.temp_allocator)
}

@(private="file")
log_gpu_timings :: proc(tag: string, app: ^host.App, cache: core.Ref(F4_Cache), problems: core.Ref(core.Problems)) {
	r := app.renderer
	if r == nil {return}
	st := gpu.renderer_stats(r)
	fmt.printfln(
		"[f4-prof %s] fps=%.1f gpu=%.2fms cpu=(prep=%.2f beg=%.2f rec=%.2f end=%.2f) res=%dx%d inst=%d/%d tris=%d lights=%d probes=%d(rays=%d) refs=%d/%d meshes=%d",
		tag, app.stats.fps, st.gpu_ms,
		st.cpu_prepare_ms, st.cpu_begin_ms, st.cpu_record_ms, st.cpu_end_ms,
		st.render_width, st.render_height,
		st.visible_instances, st.instances, st.visible_triangles,
		st.lights, st.probes_traced, st.probe_rays_traced,
		cache.ptr != nil ? cache.ptr.refs_spawned : 0,
		cache.ptr != nil ? len(cache.ptr.pending_refs) : 0,
		cache.ptr != nil ? cache.ptr.meshes_built : 0,
	)
	for t in st.timings {
		if t.ms >= 0.08 {
			fmt.printfln("  pass %-28s %.2f ms", t.name, t.ms)
		}
	}
	if problems.ptr != nil && problems.ptr.count > 0 {
		for &p in problems.ptr.entries[:problems.ptr.count] {
			fmt.printfln("  [problem %s] %s", base.text_get(p.code[:]), base.text_get(p.text[:]))
		}
	}
}

// Configures uncapped presentation (unless F4_VSYNC=1), optional graphics preset override
// (F4_PRESET=low|medium|high|ultra, F4_NATIVE_RES=1), and GPU pass profiling (F4_PROFILE_GPU=1).
@(step="frame", before="graphics_preset_sync")
f4_profile_timings :: proc(
	app: ^host.App,
	settings: ^render.Graphics_Settings,
	cache: core.Ref(F4_Cache),
	problems: core.Ref(core.Problems),
) {
	if app == nil {return}
	if !g_pacing_configured && app.device != nil && app.platform != nil {
		g_pacing_configured = true
		if settings != nil {
			preset_env := strings.to_lower(os.get_env("F4_PRESET", context.temp_allocator), context.temp_allocator)
			switch preset_env {
			case "low":    render.graphics_preset_apply(settings, .Low)
			case "medium": render.graphics_preset_apply(settings, .Medium)
			case "high":   render.graphics_preset_apply(settings, .High)
			case "ultra":  render.graphics_preset_apply(settings, .Ultra)
			case:
				// Default to High (256 DDGI probes / 32k rays -> 65+ FPS vs Ultra's 512 probes / 131k rays -> 10 FPS).
				// Players can still switch live to Ultra/Medium/Low in SETTINGS or via F4_PRESET.
				render.graphics_preset_apply(settings, .High)
			}
			if os.get_env("F4_NATIVE_RES", context.temp_allocator) == "1" {
				settings.resolution = render.RESOLUTION_NATIVE
				settings.render_scale = 100
				settings.dynamic_resolution = false
			}
		}
		if os.get_env("F4_VSYNC", context.temp_allocator) != "1" {
			app.paced = false
			rhi.swapchain_set_vsync(app.device, false)
			platform.set_pacing(app.platform, {limit = 0, vsync = false})
		}
	}
	if app.renderer == nil {return}
	if os.get_env("F4_PROFILE_GPU", context.temp_allocator) != "1" {return}
	fr := gpu.renderer_stats(app.renderer).frame
	if !g_profile_logged_60 && fr >= 60 {
		g_profile_logged_60 = true
		log_gpu_timings("f60", app, cache, problems)
	} else if !g_profile_logged_240 && fr >= 240 {
		g_profile_logged_240 = true
		log_gpu_timings("f240", app, cache, problems)
	} else if !g_profile_logged_500 && fr >= 500 {
		g_profile_logged_500 = true
		log_gpu_timings("f500", app, cache, problems)
	}
}
