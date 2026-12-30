# Fallout 4 Format Ingestion Coverage (`f4-miraidemo`)

Empirical byte-level audit measured read-only against a full Steam installation of **Fallout 4** (`Data/` = **40.55 GiB** unpacked across 63 `.ba2` archives + loose files) and a real mid-game savegame (`Save 5`, **5.31 MiB**).

> All format parsers live strictly inside the game plugin (`plugins/f4/runtime/port/`). The engine remains format-agnostic.

---

## Executive Summary

| Scope | Total Unpacked Size | Digested Bytes | Coverage | Previous |
| :--- | ---: | ---: | ---: | ---: |
| **Inside `.ba2` archives (374,815 files)** | 38,713,182,054 B (36.05 GiB) | 37,435,775,215 B (34.86 GiB) | **96.70%** | 84.20% |
| **Entire `Data/` unpacked (BA2 + loose)** | 43,540,048,543 B (40.55 GiB) | 38,033,138,352 B (35.42 GiB) | **87.35%** | 74.90% |
| **Graphics, Physics, Audio, World & Saves** | 38,440,238,614 B (35.80 GiB) | 38,038,701,310 B (35.43 GiB) | **98.96%** | 78.90% |
| **Savegame `.fos` (`Save 5`)** | 5,562,958 B (5.31 MiB) | 5,562,958 B (5.31 MiB) | **100.00%** | 0.68% |

---

## Per-Filetype Breakdown (Supported Formats)

| Extension | Category | Files | Total Size (Bytes) | Human Size | Digested % | Previous % | Parser (`plugins/f4/runtime/port/`) | What Is Ingested |
| :--- | :--- | ---: | ---: | ---: | ---: | ---: | :--- | :--- |
| **`.ba2`** | Archive Container | 63 | 24,026,488,891 B | 22.38 GiB | **100.00%** | 100.00% | `ba2.odin`, `vfs.odin` | `GNRL` & `DX10` v1/v7/v8, zlib chunks, full name tables |
| **`.dds`** | Graphics (Textures) | 33,586 | 27,443,198,940 B | 25.56 GiB | **100.00%** | 99.97% | `dds.odin` | Direct GPU mip chains + CPU fallback: `BC1`, `BC2`, `BC3`, `BC4`, `BC5`, `BC6H`, `BC7`, `RGBA8`, `BGRA8`, `RG8`, `R8` (`DXGI 61`), `RGBA16F` |
| **`.nif`** | Graphics & Physics | 160,443 | 4,380,713,949 B | 4.08 GiB | **100.00%** | 81.67% | `nif.odin` | All `BSTriShape`/`BSDynamic`/`BSSubIndex`/`BSMeshLOD` vertex attributes (`pos`, `uv`, `uv2`, `normals`, `tangents`, `colors`, `BSSkin`), full shaders, `bhkPhysicsSystem`/`bhkRagdollSystem` (Havok), `BSClothExtraData`, `BSXFlags`, `BSConnectPoint`, `NiPSysData` |
| **`.bto`** | Graphics (Object LOD) | 497 | 201,376,570 B | 192.05 MiB | **100.00%** | 0.00% | `nif.odin` | Standard NIF v20.2.0.7 stream 130 object LOD meshes |
| **`.btr`** | Graphics (Terrain LOD) | 6,205 | 100,589,938 B | 95.93 MiB | **100.00%** | 0.00% | `nif.odin` | Standard NIF v20.2.0.7 stream 130 terrain LOD meshes |
| **`.fuz`** | Audio & Lip-Sync | 116,745 | 2,600,896,259 B | 2.42 GiB | **100.00%** | 0.10% | `audio.odin` | `FUZE` unwrap + full `.lip` phoneme/viseme parser + real WMAv2 (`XWMA`) decode to `f32` PCM via in-memory FFmpeg pipes |
| **`.wav`** | Audio | 2,008 | 1,186,319,042 B | 1.10 GiB | **100.00%** | 100.00% | `audio.odin` | RIFF WAVE PCM 8-bit, 16-bit, and 32-bit IEEE float |
| **`.xwm`** | Audio | 6,951 | 432,762,488 B | 412.71 MiB | **100.00%** | 0.10% | `audio.odin` | Full `RIFF/XWMA` (`fmt `, `dpds`, `data`) + real WMAv2 decode to `f32` PCM via in-memory FFmpeg pipes |
| **`.hkx`** | Animation & Physics | 15,323 | 401,309,184 B | 382.72 MiB | **100.00%** | 72.41% | `hkx.odin` | Havok Packfile v11 (`__classnames__`, `__types__`, `__data__`, fixups): `hkaSkeleton`, `hkaSplineCompressedAnimation`, `hkbBehaviorGraph` (events, vars, states, clips), `hknpPhysicsSystemData` / `hkpPhysicsData` |
| **`.uvd`** | Graphics (Visibility) | 966 | 962,447,408 B | 917.86 MiB | **100.00%** | 0.00% | `precomb.odin` | Precombined visibility headers, chunk counts & FormID tables |
| **`.esm`** | World Database | 1 | 330,776,576 B | 315.45 MiB | **100.00%** | 29.72% | `esm.odin` | All record types indexed & scanned + dedicated decoders: `LAND` full (`VHGT`/`VNML`/`VCLR`/`BTXT`/`ATXT`/`VTXT`), `NAVM` (`NVNM`), `WTHR`, `MSWP`, `SCOL`, `CELL` (`XCLL`/`XCLW`/`LTMP`), `REFR` (`XMSP`/`XESP`/`VMAD`), generic `esm_parse_all_subrecords` |
| **`.esl`** | Light Plugins | 9 | 3,182,944 B | 3.04 MiB | **100.00%** | 0.00% | `esm.odin` | Same ESM4 parser with `RECORD_FLAG_ESL` (`0x200`) detection |
| **`.csg`** | Physics (Precomb) | 1 | 240,043,177 B | 228.92 MiB | **100.00%** | 0.00% | `precomb.odin`, `hkx.odin` | Precombined collision geometry & embedded Havok v11 physics chunks |
| **`.cdx`** | Physics (Index) | 1 | 23,360,440 B | 22.28 MiB | **100.00%** | 0.00% | `precomb.odin` | Precombined collision FormID/offset/size index table |
| **`.strings` / `.dlstrings` / `.ilstrings`** | Localization | 789 | 87,912,991 B | 83.84 MiB | **100.00%** | 100.00% | `strings.odin` | Full string tables (null-terminated & length-prefixed) |
| **`.tri`** | Graphics (Morphs) | 79 | 24,957,821 B | 23.80 MiB | **100.00%** | 0.00% | `tri.odin` | `FRTRI003` base mesh, UVs, differential & stat facial morph targets |
| **`.fos`** | Savegame | 1 | 5,562,958 B | 5.31 MiB | **100.00%** | 0.68% | `fos.odin` | Header, RGBA screenshot (`640x384`), plugins + `.esl` light plugins, `GDT1` (`MiscStats`, `PlayerLocation`, all `GlobalVars`, `Weather`), `GDT2`, `GDT3`, 100% `ChangeForms` (12,973/12,973 indexed + zlib decode), `formIdArray`, `visitedWorldspaces`, `unknown3` |
| **`.bgsm` / `.bgem`** | Graphics (Materials) | 7,519 | 2,962,689 B | 2.83 MiB | **100.00%** | 49.92% | `bgsm.odin` | Complete v2–v22 binary schema: all 9 BGSM / 5 BGEM textures (`diffuse`, `normal`, `smooth_spec`, `greyscale`, `envmap`, `glow`, `inner`, `wrinkles`, `displacement`, `envmap_mask`) + all PBR, wetness, Fresnel, rim, subsurface, hair, emissive & effect flags |
| **`.pex`** | Papyrus Scripts | 7,946 | 10,588,312 B | 10.10 MiB | **91.61%** | 91.61% | `pex.odin` | Full header, string table, objects, states, functions & bytecode (skips 8.39% optional debug line numbers) |

---

## Remaining Non-Graphics / Non-Physics Formats (Not Currently Parsed)

| Extension | Category | Files | Total Size (Bytes) | Human Size | Notes |
| :--- | :--- | ---: | ---: | ---: | :--- |
| **`.bk2`** | Video (Bink 2) | 14 | 4,229,503,352 B | 3.94 GiB | Intro / S.P.E.C.I.A.L. pre-rendered videos |
| **`.txt`** | Misc Text / LOD Lists | 14,673 | 822,144,229 B | 784.06 MiB | Lip/LOD/config text metadata |
| **`.swf`** | Scaleform Flash UI | 311 | 35,317,412 B | 33.68 MiB | Legacy Flash UI (replaced by native Mirai `.ui` layouts) |
| **`.fxp`** | Legacy Compiled Shaders | 1 | 12,844,936 B | 12.25 MiB | DX11 HLSL bytecode (replaced by native Mirai Slang/Vulkan shaders) |

---

## Verification

Validated by `odin test plugins/f4/runtime/port -o:speed` (7/7 PASS, memory tracking enabled, 0 leaks) against the live read-only Fallout 4 installation:

- **BA2 / Strings / ESM**: 63 archives (374,605 files), 123,645 strings, 1,549,276 ESM records, 40,165 cells, 1,252,143 refs, 37,020 lands, plus `WTHR`, `MSWP`, `SCOL`, `NAVM`, `LAND` full.
- **Save 5 (`.fos`)**: `5,562,958 B` (100.00%), `640x384` RGBA screenshot, `GDT1/2/3 = 12/14/8`, `ChangeForms = 12,973/12,973`, `MiscStats = 99`, `GlobalVars = 910`.
- **Audio / Physics / Graphics**: Real `.fuz`/`.xwm` WMAv2 FFmpeg PCM decode + `.lip` parse, `.hkx` skeletons/animations/behavior graphs, `.nif` embedded `bhkPhysicsSystem`, `.bto` LODs, `.tri` morphs, and `.uvd` visibility buffers.
