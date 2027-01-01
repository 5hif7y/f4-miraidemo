# Mirai `v0.4.0` DDGI Fixed-Budget Raytracing: Performance Audit & Trade-offs

This document records the measured performance regression observed in `f4-miraidemo` after syncing `mirai` to upstream `v0.4.0` (`8bc7b9f1c`), traces it to the exact engine architectural change, and analyzes the pros, cons, and potential upstream PR improvements.

## 1. Root Cause in Upstream Mirai

In commit `616a9f9ce` (*"render: probes trace a fixed budget by turns and keep no hits"*) and follow-up `97a6d25a6` (*"render: prioritize changing probe neighborhoods and settle the visible light"*):

- **Previous architecture (`v0.3.x`)**:
  - Kept a ray-hit cache (`probe_hits.slang`, `probe_slots.slang`, `ddgi_light.comp.slang`) and allowed converged probes to go idle when scene geometry/lighting stopped changing.
  - Once the visible volume settled, `probe_rays_traced` dropped from ~19,000 rays/frame down to **0–8,500 rays/frame**.
- **New architecture (`v0.4.0`, `616a9f9ce`)**:
  - Removed the hit cache, probe slots, wake/touch passes, and settled-probe sleep (−1,820 lines across 34 files).
  - Every frame unconditionally traces `probe_budget × probe_rays` rays in round-robin turns, even in static open-world scenes.

## 2. Measured Impact on `f4-miraidemo`

Scene: Fallout 4 Commonwealth exterior (`1918×1057`, VSync OFF, ~1,750–2,022 active world instances, 18–24 dynamic lights, `f4-miraidemo` release build).

| Engine / Preset | Probes / Rays per Frame (steady) | GPU Frame Time | Steady-State FPS (`f240`–`f500`) |
| :--- | :--- | :---: | :---: |
| **Mirai `v0.3.x` (settled probes)** | `256 probes`, `0–8,584 rays` | `9.00 – 12.24 ms` | **82.4 – 111.8 FPS** |
| **Mirai `v0.4.0` — `Ultra` (default on GPU)** | `512 probes`, `131,072 rays` (fixed) | `84.04 – 98.54 ms` | **10.0 – 11.7 FPS** |
| **Mirai `v0.4.0` — `High`** | `256 probes`, `32,768 rays` (fixed) | `15.87 – 18.62 ms` | **65.0 – 65.9 FPS** |
| Reference: `Fallout4.exe` Original (1080p Ultra, VSync OFF) | No RT / DDGI | `17.54 ms` | **57.0 FPS** |

## 3. Pros & Cons Analysis

### Pros of `616a9f9ce` (Fixed-Budget Round-Robin, No Hit Cache)
1. **Much simpler renderer & lower VRAM footprint**: Removed ~1,820 lines of complex invalidation, slot allocation, and touch/wake tracking (`probe_hits.slang`, `probe_slots.slang`, `ddgi_touch.comp.slang`, `ddgi_light.comp.slang`).
2. **Eliminates stale-cache lighting bugs**: Because hits are never cached, dynamic lights, moving objects, and sudden material/sky changes cannot get stuck reading outdated cached hits.
3. **Predictable worst-case frame pacing**: Avoids sudden frame-time spikes when a large light or door wakes hundreds of sleeping probes at once.

### Cons of `616a9f9ce`
1. **Severe steady-state GPU cost in high-instance open worlds**: In static or mostly-static open-world scenes (1,700–2,000+ instances), tracing `131,072` rays every single frame on `Ultra` saturates ray-query throughput (**~98 ms / 10 FPS**), and even `High` (`32,768` rays/frame) costs **+4–6 ms/frame** compared to `v0.3.x` (~65 FPS vs 85–112 FPS).
2. **`Ultra` preset budget jump (`512 × 256 = 131k rays`) is disproportionate**: Without probe settling, 4× the ray count of `High` turns `Ultra` from playable into ~10 FPS on mid-range hardware where `graphics_settings_for_device` still auto-selects `Ultra`.
3. **Wasted GPU power when nothing moves**: Even when the camera and lights are stationary (e.g., reading dialogue, Pip-Boy, or exploring quiet exteriors), the GPU burns full raytracing budget every frame.

## 4. Mitigation & Candidate Upstream PRs for `mirai-engine/mirai`

- **Immediate mitigation in `f4-miraidemo`**: Default startup preset set to `High` (`65+ FPS`, still faster than `Fallout4.exe` Original's `57.0 FPS` while keeping live DDGI), leaving `Ultra` selectable in `SETTINGS` or `F4_PRESET=ultra`.
- **Candidate upstream improvements to propose once mature**:
  1. **Adaptive steady-state ray throttling** (without bringing back the heavy hit cache): When a cascade's irradiance delta between frames stays below a small epsilon and no instances/lights moved in its bounds, scale `probe_budget` down (e.g. `1/4` or `1/8` rate) instead of tracing 100% of the budget every frame. This keeps the simplicity and bug-freedom of `616a9f9ce` while recovering the **85–110+ FPS** steady-state ceiling.
  2. **Calibrate `Ultra` DDGI budget & auto-preset heuristic**: Re-benchmark `graphics_preset_for_index` against the new always-on `512 × 256` `Ultra` cost so GPUs that run `Ultra` at ~10 FPS default to `High` instead.
