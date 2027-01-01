# Engine & Pipeline Replacements (`f4-miraidemo`)

Although `f4-miraidemo` achieves **100.00% byte-level ingestion** across every file in the Fallout 4 installation (see [format-ingestion-coverage.md](format-ingestion-coverage.md)), ingesting a format does **not** mean emulating legacy proprietary middleware at runtime.

Instead, the plugin (`plugins/f4/runtime/port/`) extracts the canonical game data and feeds it directly into **Mirai's modern native subsystems**. This document lists every legacy format or feature that is intentionally replaced by Mirai's own pipeline rather than executed through a legacy runtime.

---

## Summary Table

| Legacy Format / Feature | Size in `Data/` | Ingestion Status | Replaced By in Mirai | Reason |
| :--- | ---: | :--- | :--- | :--- |
| **Compiled DX11 Shaders (`.fxp` / `DXBC`)** | 12.25 MiB (3,939 blobs) | 100% indexed (`fxp.odin`) | **Mirai native PBR Slang shaders** (Vulkan / Metal, DDGI, cascaded shadows, volumetric fog, ACES) | Cross-platform modern renderer; `.bgsm`/`.bgem` material parameters are mapped directly to Mirai PBR materials instead of translating DX11 bytecode. |
| **Scaleform / Flash UI (`.swf` / `.gfx`, ActionScript 3 `DoABC`)** | 33.74 MiB (315 files) | 100% parsed (`swf.odin`) | **Mirai declarative UI (`plugins/ui` / `.ui`)** | Avoids embedding a Flash/AS3 virtual machine. Menus (Main Menu, Pause, Load, Pip-Boy 3000, HUD) are native Mirai UI driven by real `.fos`, `.esm`, `.strings`, and `Translate_*.txt` data. |
| **Havok Physics Runtime (`bhkPhysicsSystem`, `.hkx`, `.csg`, `.cdx`)** | ~634 MiB (physics chunks) | 100% parsed (`nif.odin`, `hkx.odin`, `precomb.odin`) | **Mirai native physics & spatial BVH** | Avoids proprietary Havok Physics SDK binaries. Extracted collision shapes, hulls, and transforms are translated into Mirai physics colliders. |
| **Precombined Visibility (`.uvd`)** | 917.86 MiB (966 files) | 100% parsed (`precomb.odin`) | **Mirai spatial BVH + frustum / modern GPU culling** | `.uvd` is a CPU-side DX11 occlusion cache tied to the original renderer. Mirai's fused 3-axis BVH and modern culling replace it natively. |
| **Papyrus Scripting VM (`.pex`)** | 10.10 MiB (7,946 files) | 100% parsed (`pex.odin`) | **Native Odin gameplay systems** (`plugins/f4/runtime/`) | Instead of running a full legacy Papyrus VM for every quest script, core demo gameplay (locomotion, camera, weapon equip, weather, menus, save state) runs natively in compiled Odin. |
| **RAD Bink 2 Video SDK (`.bk2`)** | 3.94 GiB (14 files) | 100% indexed + audio decoded (`bk2.odin`) | **FFmpeg decode + Mirai dynamic texture & audio streaming** | Avoids linking proprietary `bink2w64.dll`. Container headers, frame indices, and Bink Audio are handled cleanly without proprietary SDK dependencies. |
| **Windows XAudio2 / xWMA (`.xwm`, `.fuz`)** | 2.83 GiB (123,696 files) | 100% decoded to `f32` PCM (`audio.odin`) | **FFmpeg WMAv2 decode + Mirai native audio mixer** | Cross-platform audio playback without Windows-only xWMA/XAudio2 APIs; `.lip` phoneme timelines are parsed directly for facial sync. |
| **Studio Authoring Leftovers (`.max`, `.obj`, `.log`, `.hko`, extensionless Havok tagfiles)** | 2.75 MiB (27 files) | 100% parsed (`misc_formats.odin`, `textdata.odin`) | **Unused at runtime** | 3ds Max scenes, reference OBJs, export logs, and Havok Content Tools options left inside shipping `.ba2` archives. Neither the original game nor `f4-miraidemo` uses them at runtime. |

---

## Architectural Principle

1. **Zero proprietary runtime blobs**: `f4-miraidemo` does not bundle or link Havok, Scaleform, Bink 2, or Direct3D 11 DLLs.
2. **Engine stays format-agnostic**: All Bethesda-specific parsers stay isolated inside `plugins/f4/runtime/port/`. Mirai itself only receives generic meshes, textures (including native `BC1`–`BC7` GPU uploads), PBR materials, bone transforms, colliders, PCM audio, and UI state.
3. **100% data fidelity where it matters**: World placement (`.esm`), geometry (`.nif`, `.bto`, `.btr`), textures (`.dds`), materials (`.bgsm`/`.bgem`), skeletal animations (`.hkx`), savegames (`.fos`), weather (`WTHR`), material swaps (`MSWP`), and audio (`.fuz`/`.xwm`/`.wav`) are read directly from the user's original installation rather than approximated or hardcoded.
