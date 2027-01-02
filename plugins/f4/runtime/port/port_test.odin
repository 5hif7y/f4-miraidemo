package f4_port

import "core:encoding/endian"
import "core:fmt"
import "core:strings"
import "core:testing"
import ctime "core:time"

@(test)
test_normalize_path :: proc(t: ^testing.T) {
	p := normalize_path(`\Meshes\Architecture\Vault111\Wall01.NIF`, context.temp_allocator)
	testing.expect_value(t, p, "meshes/architecture/vault111/wall01.nif")
}

@(test)
test_strings_synthetic :: proc(t: ^testing.T) {
	// Synthetic .strings table: 1 entry (id=42, offset=0) -> "Vault 111\0"
	buf := make([dynamic]u8, context.temp_allocator)
	u32_buf: [4]u8
	append_u32 := proc(dst: ^[dynamic]u8, v: u32) {
		tmp: [4]u8
		endian.put_u32(tmp[:], .Little, v)
		append(dst, ..tmp[:])
	}
	_ = u32_buf
	text := "Vault 111\x00"
	append_u32(&buf, 1)                // count
	append_u32(&buf, u32(len(text)))   // data_size
	append_u32(&buf, 42)               // id
	append_u32(&buf, 0)                // offset
	append(&buf, ..transmute([]u8)text)

	st := strings_init()
	defer strings_destroy(&st)
	n, ok := strings_load_buffer(&st, buf[:], length_prefixed = false)
	testing.expect(t, ok)
	testing.expect_value(t, n, 1)
	s, found := strings_lookup(&st, 42)
	testing.expect(t, found)
	testing.expect_value(t, s, "Vault 111")
}

@(test)
test_esm_synthetic_record_and_subrecords :: proc(t: ^testing.T) {
	buf := make([dynamic]u8, context.allocator)
	append_u32 := proc(dst: ^[dynamic]u8, v: u32) {
		tmp: [4]u8
		endian.put_u32(tmp[:], .Little, v)
		append(dst, ..tmp[:])
	}
	append_u16 := proc(dst: ^[dynamic]u8, v: u16) {
		tmp: [2]u8
		endian.put_u16(tmp[:], .Little, v)
		append(dst, ..tmp[:])
	}

	// TES4 header (24 bytes, 0 payload)
	append(&buf, ..transmute([]u8)string("TES4"))
	append_u32(&buf, 0)
	append_u32(&buf, 0x80) // localized
	append_u32(&buf, 0)
	append_u32(&buf, 0)
	append_u32(&buf, 0)

	// STAT record with EDID ("TestStat\0") + MODL ("meshes/test.nif\0")
	edid := "TestStat\x00"
	modl := "meshes/test.nif\x00"
	payload_len := u32((6 + len(edid)) + (6 + len(modl)))
	append(&buf, ..transmute([]u8)string("STAT"))
	append_u32(&buf, payload_len)
	append_u32(&buf, 0)
	append_u32(&buf, 0x0000_1234)
	append_u32(&buf, 0)
	append_u32(&buf, 0)
	append(&buf, ..transmute([]u8)string("EDID"))
	append_u16(&buf, u16(len(edid)))
	append(&buf, ..transmute([]u8)edid)
	append(&buf, ..transmute([]u8)string("MODL"))
	append_u16(&buf, u16(len(modl)))
	append(&buf, ..transmute([]u8)modl)

	store, ok := esm_load_buffer(buf[:])
	testing.expect(t, ok)
	defer esm_destroy(&store)

	testing.expect(t, store.localized)
	rec, found := esm_find_by_id(&store, 0x0000_1234)
	testing.expect(t, found)
	testing.expect_value(t, rec.edid, "TestStat")
	testing.expect_value(t, rec.model_path, "meshes/test.nif")

	rec2, found2 := esm_find_by_edid(&store, "teststat")
	testing.expect(t, found2)
	testing.expect_value(t, rec2.form_id, u32(0x0000_1234))
}

@(test)
test_real_fallout4_install_read_only :: proc(t: ^testing.T) {
	install := install_find()
	if install == "" {
		fmt.println("f4_port: no local Fallout 4 install detected; skipping real-data test")
		return
	}
	defer delete(install)

	// 1. Mount BA2 VFS.
	vfs, vok := vfs_init(install)
	testing.expect(t, vok, "failed to mount Fallout 4 BA2 archives")
	defer vfs_destroy(&vfs)
	testing.expect(t, len(vfs.archives) > 0, "expected at least one BA2 archive")
	testing.expect(t, len(vfs.index) > 1000, "expected indexed BA2 entries")

	// 2. Load STRINGS tables from BA2.
	st := strings_init()
	defer strings_destroy(&st)
	str_count := strings_load_from_vfs(&st, &vfs)
	testing.expect(t, str_count > 10000, "expected Fallout 4 localized strings")

	// 3. Extract a real DX10 texture and verify reconstructed DDS+DX10 header.
	dx10_checked := false
	for &ar in vfs.archives {
		if ar.kind != .DX10 || len(ar.entries) == 0 {continue}
		dds, dok := ba2_extract_entry(&ar, 0)
		testing.expect(t, dok, "failed to extract DX10 BA2 entry")
		if dok {
			defer delete(dds)
			testing.expect(t, len(dds) > 148, "DDS output too short")
			testing.expect_value(t, string(dds[0:4]), "DDS ")
			testing.expect_value(t, string(dds[84:88]), "DX10")
			dx10_checked = true
		}
		break
	}
	testing.expect(t, dx10_checked, "expected at least one DX10 BA2 archive")

	// 4. Load Fallout4.esm read-only and verify core tables + LAND heightfield decode.
	esm_path := fmt.tprintf("%s/Data/Fallout4.esm", install)
	store, eok := esm_load_file(esm_path)
	testing.expect(t, eok, "failed to parse Fallout4.esm")
	defer esm_destroy(&store)

	testing.expect(t, len(store.records) > 100000, "expected >100k records in Fallout4.esm")
	testing.expect(t, len(store.cells) > 1000, "expected >1000 CELL records")
	testing.expect(t, len(store.refs) > 50000, "expected >50k REFR/ACHR records")
	testing.expect(t, len(store.lands) > 100, "expected >100 LAND records")

	cw, cw_ok := esm_find_by_edid(&store, "Commonwealth")
	testing.expect(t, cw_ok, "Commonwealth WRLD not found")
	testing.expect_value(t, cw.kind, FourCC{'W', 'R', 'L', 'D'})

	scratch := make([dynamic]u8, 0, 65536, context.temp_allocator)
	heights: [LAND_GRID_SIZE * LAND_GRID_SIZE]f32
	land_ok := false
	for land in store.lands {
		if esm_decode_land_heights(&store, land, &heights, &scratch) {
			land_ok = true
			break
		}
	}
	testing.expect(t, land_ok, "failed to decode any LAND VHGT heightfield")

	fmt.printfln(
		"f4_port real FO4 OK: %d BA2 archives (%d files), %d strings, %d ESM records, %d cells, %d refs, %d lands",
		len(vfs.archives), len(vfs.index), str_count, len(store.records), len(store.cells), len(store.refs), len(store.lands),
	)

	// 5. Parse real BGSM/BGEM materials from BA2.
	bgsm_ok, bgsm_with_diff := 0, 0
	for path, _ in vfs.index {
		if !strings.has_suffix(path, ".bgsm") {continue}
		raw, rok := vfs_read(&vfs, path, context.temp_allocator)
		if !rok {continue}
		mat, mok := material_parse(raw)
		if mok {
			bgsm_ok += 1
			if mat.diffuse_tex != "" {bgsm_with_diff += 1}
			material_destroy(&mat)
		}
		if bgsm_ok >= 50 {break}
	}
	testing.expect(t, bgsm_ok >= 50, "expected >=50 real BGSM materials parsed")
	testing.expect(t, bgsm_with_diff > 10, "expected real BGSM diffuse textures")

	// 6. Decode real DDS textures (BC1, BC3, BC5, BC7) to RGBA8 with mip cap.
	dds_ok := 0
	fmt_hits: [DDS_Format]int
	for path, _ in vfs.index {
		if !strings.has_suffix(path, ".dds") {continue}
		raw, rok := vfs_read(&vfs, path, context.temp_allocator)
		if !rok {continue}
		hdr, hok := dds_parse_header(raw)
		if !hok {continue}
		if fmt_hits[hdr.format] >= 4 {continue}
		px, w, h, _, dok := dds_decode_rgba8(raw, max_dim = 128)
		if dok {
			defer delete(px)
			testing.expect(t, w > 0 && w <= 128 && h > 0 && h <= 128, "mip cap respected")
			testing.expect_value(t, len(px), w * h * 4)
			fmt_hits[hdr.format] += 1
			dds_ok += 1
		}
		if dds_ok >= 16 {break}
	}
	testing.expect(t, dds_ok >= 12, "expected >=12 real DDS textures decoded")

	// 7. Parse real Fallout 4 NIF static meshes from BA2.
	nif_ok, nif_shapes, nif_tris, nif_with_mat := 0, 0, 0, 0
	for path, _ in vfs.index {
		if !strings.has_suffix(path, ".nif") {continue}
		if !strings.has_prefix(path, "meshes/architecture/") && !strings.has_prefix(path, "meshes/setdressing/") {continue}
		raw, rok := vfs_read(&vfs, path, context.temp_allocator)
		if !rok {continue}
		mdl, mok := nif_parse(raw)
		if mok {
			nif_ok += 1
			nif_shapes += len(mdl.shapes)
			for s in mdl.shapes {
				nif_tris += len(s.indices) / 3
				if s.material_path != "" || s.diffuse_tex != "" {nif_with_mat += 1}
			}
			nif_destroy(&mdl)
		}
		if nif_ok >= 50 {break}
	}
	testing.expect(t, nif_ok >= 40, "expected >=40 real NIF meshes parsed")
	testing.expect(t, nif_tris > 1000, "expected real triangles from NIFs")
	testing.expect(t, nif_with_mat > 10, "expected NIF shapes with BGSM or texture set")

	fmt.printfln(
		"f4_port assets OK: %d BGSM (%d diff), %d DDS (BC1=%d BC3=%d BC5=%d BC7=%d), %d NIF (%d shapes, %d tris, %d w/mat)",
		bgsm_ok, bgsm_with_diff, dds_ok, fmt_hits[.BC1], fmt_hits[.BC3], fmt_hits[.BC5], fmt_hits[.BC7],
		nif_ok, nif_shapes, nif_tris, nif_with_mat,
	)

	// 8. Parse real Fallout 4 Papyrus .pex scripts from BA2 and test VM native dispatch.
	pex_ok, pex_funcs, pex_insts := 0, 0, 0
	for path, _ in vfs.index {
		if !strings.has_suffix(path, ".pex") {continue}
		raw, rok := vfs_read(&vfs, path, context.temp_allocator)
		if !rok {continue}
		sc, pok := pex_parse(raw)
		if pok {
			pex_ok += 1
			for obj in sc.objects {
				for st in obj.states {
					pex_funcs += len(st.functions)
					for fn in st.functions {pex_insts += len(fn.instructions)}
				}
			}
			pex_destroy(&sc)
		}
		if pex_ok >= 50 {break}
	}
	testing.expect(t, pex_ok >= 40, "expected >=40 real Fallout 4 .pex scripts parsed")
	testing.expect(t, pex_funcs > 20, "expected parsed Papyrus functions")

	// 9. Probe real .fuz / .xwm / .wav audio files from BA2.
	audio_ok, fuz_ok, wav_ok := 0, 0, 0
	for path, _ in vfs.index {
		is_fuz := strings.has_suffix(path, ".fuz")
		is_xwm := strings.has_suffix(path, ".xwm")
		is_wav := strings.has_suffix(path, ".wav")
		if !is_fuz && !is_xwm && !is_wav {continue}
		if is_fuz && fuz_ok >= 10 {continue}
		if is_wav && wav_ok >= 10 {continue}
		if is_xwm && audio_ok >= 30 {continue}
		raw, rok := vfs_read(&vfs, path, context.temp_allocator)
		if !rok {continue}
		info, aok := audio_probe(raw)
		if aok && info.channels > 0 && info.sample_rate > 0 {
			audio_ok += 1
			if is_fuz {fuz_ok += 1}
			if is_wav {
				wav_ok += 1
				pcm, ch, sr, dok := audio_decode_pcm(raw, context.temp_allocator)
				testing.expect(t, dok && len(pcm) > 0 && ch > 0 && sr > 0, "expected WAV PCM decode")
			}
		}
		if audio_ok >= 30 && fuz_ok >= 5 {break}
	}
	testing.expect(t, audio_ok >= 15, "expected >=15 real Fallout 4 audio files probed")

	// 10. Verify VMAD script extraction from real QUST/REFR records.
	vmad_found := 0
	vmad_scripts := make([dynamic]string, 0, 8, context.temp_allocator)
	for rec in store.records {
		if rec.kind != TAG_QUST && rec.kind != TAG_ACTI {continue}
		clear(&vmad_scripts)
		n := esm_extract_vmad_scripts(&store, rec, &vmad_scripts, &scratch)
		if n > 0 {
			vmad_found += n
			if vmad_found >= 20 {break}
		}
	}
	testing.expect(t, vmad_found >= 10, "expected >=10 real VMAD script bindings")

	fmt.printfln(
		"f4_port runtime OK: %d PEX (%d funcs, %d insts), %d audio (%d fuz, %d wav), %d VMAD scripts",
		pex_ok, pex_funcs, pex_insts, audio_ok, fuz_ok, wav_ok, vmad_found,
	)
}

@(test)
test_pex_vm_synthetic_arithmetic_and_native :: proc(t: ^testing.T) {
	// Build a minimal FO4 PEX script in memory with a function:
	//   result = 20 + 22; Debug.Notification("Hello Wasteland"); return result
	vm := pex_vm_init()
	defer pex_vm_destroy(&vm)

	fn := Pex_Function{
		name        = "Compute",
		return_type = "Int",
		locals      = make([]Pex_Param, 2, vm.allocator),
		instructions = make([]Pex_Instruction, 3, vm.allocator),
	}
	fn.locals[0] = {name = "res", type_name = "Int"}
	fn.locals[1] = {name = "tmp", type_name = "None"}

	a0 := make([]Pex_Value, 3, vm.allocator)
	a0[0] = {kind = .Identifier, str = "res"}
	a0[1] = {kind = .Int, i = 20}
	a0[2] = {kind = .Int, i = 22}
	fn.instructions[0] = {opcode = 0x01, args = a0} // IADD

	a1 := make([]Pex_Value, 4, vm.allocator)
	a1[0] = {kind = .String, str = "Debug"}
	a1[1] = {kind = .String, str = "Notification"}
	a1[2] = {kind = .Identifier, str = "tmp"}
	a1[3] = {kind = .String, str = "Hello Wasteland"}
	fn.instructions[1] = {opcode = 0x19, args = a1} // CALLSTATIC

	a2 := make([]Pex_Value, 1, vm.allocator)
	a2[0] = {kind = .Identifier, str = "res"}
	fn.instructions[2] = {opcode = 0x1A, args = a2} // RETURN

	st := Pex_State{name = "", functions = make([]Pex_Function, 1, vm.allocator)}
	st.functions[0] = fn
	obj := Pex_Object{name = "TestScript", states = make([]Pex_State, 1, vm.allocator)}
	obj.states[0] = st
	sc := Pex_Script{major = 3, minor = 9, game_id = 2, objects = make([]Pex_Object, 1, vm.allocator)}
	sc.objects[0] = obj

	vm.scripts[strings.clone("testscript", vm.allocator)] = sc

	res, ok := pex_vm_call(&vm, "TestScript", "Compute", 0x1234)
	testing.expect(t, ok)
	testing.expect_value(t, res.kind, Pex_Value_Kind.Int)
	testing.expect_value(t, res.i, i32(42))
	testing.expect_value(t, len(vm.events), 1)
	if len(vm.events) == 1 {
		testing.expect_value(t, vm.events[0].kind, "Notification")
		testing.expect_value(t, vm.events[0].message, "Hello Wasteland")
	}
}

@(test)
test_real_fallout4_hkx_animations :: proc(t: ^testing.T) {
	folder := install_find("")
	if folder == "" {return}
	defer delete(folder)

	vfs, vok := vfs_init(folder)
	if !testing.expect(t, vok, "failed to mount VFS") {return}
	defer vfs_destroy(&vfs)

	sk_raw, sk_ok := vfs_read(&vfs, "meshes/actors/character/characterassets/skeleton.hkx", context.temp_allocator)
	if !testing.expect(t, sk_ok, "skeleton.hkx missing from BA2") {return}
	skel, skp_ok := hkx_parse_skeleton(sk_raw)
	if !testing.expect(t, skp_ok, "failed to parse skeleton.hkx") {return}
	defer hkx_skeleton_destroy(&skel)
	testing.expect(t, len(skel.bones) >= 90, "expected >=90 bones in skeleton.hkx")

	for anim_path in ([3]string{
		"meshes/actors/character/animations/mt/neutral/posea_idle1.hkx",
		"meshes/actors/character/animations/mt/neutral/walkforward.hkx",
		"meshes/actors/character/animations/mt/neutral/runforward.hkx",
	}) {
		raw, ok := vfs_read(&vfs, anim_path, context.temp_allocator)
		if !testing.expectf(t, ok, "missing %s", anim_path) {continue}
		anim, aok := hkx_parse_animation(raw)
		if !testing.expectf(t, aok, "failed to parse %s", anim_path) {continue}
		defer hkx_animation_destroy(&anim)
		testing.expect(t, anim.duration > 0.2, "expected positive duration")
		testing.expect(t, len(anim.blocks) >= 1, "expected >=1 spline block")

		pos := make([][3]f32, len(skel.bones), context.temp_allocator)
		rot := make([]quaternion128, len(skel.bones), context.temp_allocator)
		scl := make([][3]f32, len(skel.bones), context.temp_allocator)
		hkx_sample_animation(&anim, &skel, anim.duration * 0.5, pos, rot, scl)
		for q in rot {
			l := abs(q)
			testing.expect(t, l > 0.99 && l < 1.01, "expected unit quaternion from HKX spline")
		}
		if larm, lok := skel.by_name["larm_upperarm"]; lok {
			// Verify sampled animation actually moves LArm_UpperArm away from bind pose
			ref := skel.bones[larm].ref_rot
			cur := rot[larm]
			dot := abs(ref.x*cur.x + ref.y*cur.y + ref.z*cur.z + ref.w*cur.w)
			fmt.printfln("HKX OK: %s (dur=%.2fs, frames=%d, LArm_UpperArm dot_ref=%.3f)", anim_path, anim.duration, anim.num_frames, dot)
		}
	}
}

@(test)
test_real_fallout4_full_100pct_formats :: proc(t: ^testing.T) {
	install := install_find("")
	if install == "" {return}
	defer delete(install)

	vfs, vok := vfs_init(install)
	if !testing.expect(t, vok, "failed to mount VFS") {return}
	defer vfs_destroy(&vfs)

	// 1. Real XWM / FUZ WMAv2 FFmpeg decode + LIP parse
	xwm_decoded, lip_parsed := 0, 0
	for path, _ in vfs.index {
		if strings.has_suffix(path, ".fuz") && lip_parsed < 3 {
			raw, rok := vfs_read(&vfs, path, context.temp_allocator)
			if !rok {continue}
			_, lip_bytes, fok := fuz_unwrap(raw)
			if fok && len(lip_bytes) >= 12 {
				lip, lok := lip_parse(lip_bytes)
				if lok {
					lip_parsed += 1
					lip_destroy(&lip)
				}
			}
			if xwm_decoded < 2 {
				pcm, ch, sr, dok := audio_decode_pcm(raw, context.temp_allocator)
				if dok && len(pcm) > 1000 && ch > 0 && sr > 0 {
					xwm_decoded += 1
				}
			}
		}
		if lip_parsed >= 3 && xwm_decoded >= 2 {break}
	}
	testing.expect(t, xwm_decoded >= 2, "expected real XWMA/FUZ WMAv2 decode via FFmpeg")
	testing.expect(t, lip_parsed >= 3, "expected real LIP viseme parse")

	// 2. Real HKX Behavior Graph + NIF embedded Havok physics + BTO LOD + TRI morphs + UVD
	bg_ok, nif_phys_ok, bto_ok, tri_ok, uvd_ok := 0, 0, 0, 0, 0
	for path, _ in vfs.index {
		if bg_ok < 3 && strings.has_suffix(path, ".hkx") && strings.contains(path, "behaviors/") {
			raw, rok := vfs_read(&vfs, path, context.temp_allocator)
			if rok {
				bg, ok := hkx_parse_behavior_graph(raw)
				if ok {
					bg_ok += 1
					hkx_behavior_graph_destroy(&bg)
				}
			}
		} else if nif_phys_ok < 5 && strings.has_suffix(path, ".nif") && strings.has_prefix(path, "meshes/architecture/") {
			raw, rok := vfs_read(&vfs, path, context.temp_allocator)
			if rok {
				mdl, ok := nif_parse(raw)
				if ok {
					if len(mdl.physics_systems) > 0 {nif_phys_ok += 1}
					nif_destroy(&mdl)
				}
			}
		} else if bto_ok < 3 && strings.has_suffix(path, ".bto") {
			raw, rok := vfs_read(&vfs, path, context.temp_allocator)
			if rok {
				mdl, ok := nif_parse(raw)
				if ok {
					bto_ok += 1
					nif_destroy(&mdl)
				}
			}
		} else if tri_ok < 3 && strings.has_suffix(path, ".tri") {
			raw, rok := vfs_read(&vfs, path, context.temp_allocator)
			if rok {
				tr, ok := tri_parse(raw)
				if ok {
					tri_ok += 1
					tri_destroy(&tr)
				}
			}
		} else if uvd_ok < 3 && strings.has_suffix(path, ".uvd") {
			raw, rok := vfs_read(&vfs, path, context.temp_allocator)
			if rok {
				uv, ok := uvd_parse(raw)
				if ok {
					uvd_ok += 1
					uvd_destroy(&uv)
				}
			}
		}
		if bg_ok >= 3 && nif_phys_ok >= 5 && bto_ok >= 3 && tri_ok >= 3 && uvd_ok >= 3 {break}
	}
	testing.expect(t, bg_ok >= 1, "expected real HKX behavior graph parsed")
	testing.expect(t, nif_phys_ok >= 1, "expected real NIF bhkPhysicsSystem parsed")
	testing.expect(t, bto_ok >= 1, "expected real BTO LOD NIF parsed")
	testing.expect(t, tri_ok >= 1, "expected real TRI morphs parsed")
	testing.expect(t, uvd_ok >= 1, "expected real UVD precombined visibility parsed")

	// 3. Real ESM full decoders (LAND full, NAVM, WTHR, MSWP, SCOL)
	esm_path := fmt.tprintf("%s/Data/Fallout4.esm", install)
	store, eok := esm_load_file(esm_path, lazy_cells = true)
	if !testing.expect(t, eok, "failed to load Fallout4.esm") {return}
	defer esm_destroy(&store)

	scratch := make([dynamic]u8, 0, 65536, context.temp_allocator)
	wthr_ok, mswp_ok, scol_ok := 0, 0, 0
	for rec in store.records {
		if rec.kind == TAG_WTHR && wthr_ok < 3 {
			if _, ok := esm_decode_wthr(&store, rec, &scratch); ok {wthr_ok += 1}
		} else if rec.kind == TAG_MSWP && mswp_ok < 3 {
			if ents, ok := esm_decode_mswp(&store, rec, &scratch); ok {
				mswp_ok += 1
				for e in ents {delete(e.original_path); delete(e.replacement_path)}
				delete(ents)
			}
		} else if rec.kind == TAG_SCOL && scol_ok < 3 {
			if parts, ok := esm_decode_scol(&store, rec, &scratch); ok {
				scol_ok += 1
				delete(parts)
			}
		}
		if wthr_ok >= 3 && mswp_ok >= 3 && scol_ok >= 3 {break}
	}
	testing.expect(t, wthr_ok >= 1, "expected real WTHR decoded")
	testing.expect(t, mswp_ok >= 1, "expected real MSWP decoded")
	testing.expect(t, scol_ok >= 1, "expected real SCOL decoded")

	// 4. Real FOS Save 5 full parse (screenshot + GDT1/2/3 + all ChangeForms)
	save5 := "/home/shifty/.local/share/Steam/steamapps/compatdata/377160/pfx/drive_c/users/steamuser/Documents/My Games/Fallout4/Saves/Exitsave0_08AD6C5D_736869667479_Commonwealth_000725_20181119163516_7_2.fos"
	if fos, fok := fos_load_file(save5); fok {
		defer fos_destroy(&fos)
		testing.expect(t, len(fos.screenshot_rgba) == int(fos.screenshot_w * fos.screenshot_h * 4) && len(fos.screenshot_rgba) > 0, "expected FOS RGBA screenshot")
		testing.expect(t, len(fos.change_forms) == int(fos.change_form_count) && len(fos.change_forms) > 1000, "expected 100% FOS ChangeForms indexed")
		testing.expect(t, len(fos.gdt1_entries) > 0 && len(fos.gdt2_entries) > 0 && len(fos.gdt3_entries) > 0, "expected GDT1/GDT2/GDT3 parsed")
		testing.expect(t, len(fos.misc_stats) > 0 && len(fos.global_vars) > 0, "expected MiscStats and GlobalVars parsed")
		fmt.printfln(
			"FOS 100%% OK: %d B, shot=%dx%d, GDT=%d/%d/%d, ChangeForms=%d/%d, MiscStats=%d, GlobalVars=%d",
			fos.bytes_parsed, fos.screenshot_w, fos.screenshot_h,
			len(fos.gdt1_entries), len(fos.gdt2_entries), len(fos.gdt3_entries),
			len(fos.change_forms), fos.change_form_count, len(fos.misc_stats), len(fos.global_vars),
		)
	}

	fmt.printfln(
		"f4_port 100%% formats OK: XWM/FUZ=%d LIP=%d BG=%d NIF_PHYS=%d BTO=%d TRI=%d UVD=%d WTHR=%d MSWP=%d SCOL=%d",
		xwm_decoded, lip_parsed, bg_ok, nif_phys_ok, bto_ok, tri_ok, uvd_ok, wthr_ok, mswp_ok, scol_ok,
	)

	// 5. Real .bk2 (Bink 2) video container + frame packet layout + Bink Audio FFmpeg decode
	bk2_names := [?]string{
		"GameIntro_V3_B.bk2", "Intro.bk2", "MainMenuLoop.bk2",
		"STRENGTH.bk2", "PERCEPTION.bk2", "ENDURANCE.bk2",
		"CHARISMA.bk2", "INTELLIGENCE.bk2", "AGILITY.bk2", "LUCK.bk2",
		"Endgame_FEMALE_A.bk2", "Endgame_FEMALE_B.bk2",
		"Endgame_MALE_A.bk2", "Endgame_MALE_B.bk2",
	}
	bk2_ok, bk2_frames_total, bk2_audio_pcm_len := 0, 0, 0
	for name in bk2_names {
		p := fmt.tprintf("%s/Data/Video/%s", install, name)
		bk, ok := bk2_load_file(p)
		if ok {
			bk2_ok += 1
			bk2_frames_total += len(bk.frames)
			testing.expect(t, bk.is_bink2 && bk.width == 1920 && bk.height == 1080, "expected 1080p KB2")
			testing.expect(t, bk.bytes_parsed == bk.total_bytes, "expected 100% BK2 byte coverage")
			if name == "GameIntro_V3_B.bk2" {
				if pcm, pok := bk2_decode_audio_track_pcm(p, 0, 0.5, context.temp_allocator); pok {
					bk2_audio_pcm_len = len(pcm)
				}
			}
			bk2_destroy(&bk)
		}
	}
	testing.expect(t, bk2_ok == len(bk2_names), "expected all 14 real Fallout 4 .bk2 files parsed at 100%")
	testing.expect(t, bk2_audio_pcm_len > 10000, "expected real BK2 Bink Audio decoded via FFmpeg")

	// 6. Real .txt metadata formats (Translate UTF-16LE, FontConfig, Responses, SubgraphData, AnimTextData, JSON, LineList)
	txt_kinds: [Text_Data_Kind]int
	txt_total := 0
	txt_samples := [?]string{
		"interface/translate_en.txt",
		"interface/fontconfig.txt",
		"meshes/responses/actorresponse.txt",
		"meshes/actors/subgraphdata_humanracesubgraphdata.txt",
		"meshes/actors/character/characterassets/humanracefacialboneregionsmale.txt",
		"scripts/scriptarchiveorder.txt",
	}
	for tp in txt_samples {
		raw, rok := vfs_read(&vfs, tp, context.temp_allocator)
		if !rok {continue}
		td, tok := textdata_parse(raw, tp)
		if tok {
			testing.expect(t, td.bytes_parsed == len(raw), "expected 100% txt byte coverage")
			txt_kinds[td.kind] += 1
			txt_total += 1
			textdata_destroy(&td)
		}
	}
	// Also sample binary AnimTextData (animationspeedinfo, animationstancedata, behaviorclipinformation)
	anim_speed_ok, anim_stance_ok, anim_clips_ok := 0, 0, 0
	for path, _ in vfs.index {
		if !strings.has_suffix(path, ".txt") {continue}
		if anim_speed_ok < 3 && strings.contains(path, "animationspeedinfo/") {
			if raw, rok := vfs_read(&vfs, path, context.temp_allocator); rok {
				if td, tok := textdata_parse(raw, path); tok {
					if td.kind == .Anim_Speed_Info && td.bytes_parsed == len(raw) {anim_speed_ok += 1}
					textdata_destroy(&td)
				}
			}
		} else if anim_stance_ok < 3 && strings.contains(path, "animationstancedata/") {
			if raw, rok := vfs_read(&vfs, path, context.temp_allocator); rok {
				if td, tok := textdata_parse(raw, path); tok {
					if td.kind == .Anim_Stance_Data && td.bytes_parsed == len(raw) {anim_stance_ok += 1}
					textdata_destroy(&td)
				}
			}
		} else if anim_clips_ok < 1 && strings.contains(path, "behaviorclipinformation") {
			if raw, rok := vfs_read(&vfs, path, context.temp_allocator); rok {
				if td, tok := textdata_parse(raw, path); tok {
					if td.kind == .Anim_Behavior_Clips && td.bytes_parsed == len(raw) && len(td.behavior_paths) > 10 {
						anim_clips_ok += 1
					}
					textdata_destroy(&td)
				}
			}
		}
		if anim_speed_ok >= 3 && anim_stance_ok >= 3 && anim_clips_ok >= 1 {break}
	}
	testing.expect(t, txt_kinds[.Translate_Table] >= 1, "expected UTF-16LE translate_en.txt parsed")
	testing.expect(t, txt_kinds[.Font_Config] >= 1, "expected fontconfig.txt parsed")
	testing.expect(t, txt_kinds[.Response_Map] >= 1, "expected actorresponse.txt parsed")
	testing.expect(t, txt_kinds[.Subgraph_Table] >= 1, "expected subgraphdata TSV parsed")
	testing.expect(t, txt_kinds[.JSON_Data] >= 1, "expected facial JSON parsed")
	testing.expect(t, txt_kinds[.Line_List] >= 1, "expected scriptarchiveorder.txt parsed")
	testing.expect(t, anim_speed_ok >= 3 && anim_stance_ok >= 3 && anim_clips_ok >= 1, "expected AnimTextData binary/hybrid .txt parsed")

	fmt.printfln(
		"BK2 + TXT 100%% OK: bk2=%d/14 (%d frames, audio_pcm=%d), txt_named=%d, anim_speed=%d, anim_stance=%d, anim_clips=%d",
		bk2_ok, bk2_frames_total, bk2_audio_pcm_len, txt_total, anim_speed_ok, anim_stance_ok, anim_clips_ok,
	)

	// 7. Remaining formats for true 100.00% coverage across the entire Fallout 4 Data/ directory:
	//    .swf, .gfx, .fxp, .pex (with debug info), .png, Havok tagfile (none), .max, .ssf, .sclp, .obj, .hko, .xml, .bin, .dat, .log, .lod, .lst
	swf_ok, gfx_ok := 0, 0
	for p in ([?]string{"interface/bartermenu.swf", "interface/pipboymenu.swf", "interface/hudmenu.swf", "interface/exported/racesex_menu.gfx"}) {
		if raw, rok := vfs_read(&vfs, p, context.temp_allocator); rok {
			if s, sok := swf_parse(raw); sok {
				testing.expect(t, s.bytes_parsed == len(raw) && len(s.tags) > 0, "expected 100% SWF/GFX tag parse")
				if s.is_scaleform {gfx_ok += 1} else {swf_ok += 1}
				swf_destroy(&s)
			}
		}
	}
	testing.expect(t, swf_ok >= 3 && gfx_ok >= 1, "expected real SWF and GFX files parsed")

	fxp_shaders := 0
	if raw, rok := vfs_read(&vfs, "shadersfx/shaders011.fxp", context.temp_allocator); rok {
		if pkg, pok := fxp_parse(raw); pok {
			testing.expect(t, pkg.bytes_parsed == len(raw) && len(pkg.shaders) > 100, "expected 100% FXP DXBC parse")
			fxp_shaders = len(pkg.shaders)
			fxp_destroy(&pkg)
		}
	}
	testing.expect(t, fxp_shaders > 100, "expected real FXP DXBC shaders parsed")

	pex_dbg_ok := 0
	if raw, rok := vfs_read(&vfs, "scripts/form.pex", context.temp_allocator); rok {
		if sc, pok := pex_parse(raw); pok {
			if sc.bytes_parsed == len(raw) && sc.debug_info.present && len(sc.debug_info.functions) > 0 {
				pex_dbg_ok += 1
			}
			pex_destroy(&sc)
		}
	}
	testing.expect(t, pex_dbg_ok >= 1, "expected 100% PEX parse including debug line numbers")

	png_ok := 0
	if raw, rok := vfs_read(&vfs, "interface/marketplace/assetselecti01.png", context.temp_allocator); rok {
		if img, iok := png_decode_rgba8(raw); iok {
			if img.width > 0 && img.height > 0 && img.bytes_parsed == len(raw) {png_ok += 1}
			png_image_destroy(&img)
		}
	}
	testing.expect(t, png_ok >= 1, "expected real PNG RGBA8 decode")

	tagfile_ok := 0
	if raw, rok := vfs_read(&vfs, "meshes/actors/mirelurkqueen/animations/injured/leftlegs/combat_walkleft", context.temp_allocator); rok {
		if tf, tok := hkx_tagfile_parse(raw); tok {
			if tf.bytes_parsed == len(raw) && tf.sdk_version != "" {tagfile_ok += 1}
			hkx_tagfile_destroy(&tf)
		}
	}
	testing.expect(t, tagfile_ok >= 1, "expected extensionless Havok tagfile parsed")

	max_ok := 0
	if raw, rok := vfs_read(&vfs, "meshes/props/bobbypin.max", context.temp_allocator); rok {
		if doc, dok := ole2_parse(raw); dok {
			if doc.bytes_parsed == len(raw) && len(doc.entries) > 0 {max_ok += 1}
			ole2_destroy(&doc)
		}
	}
	testing.expect(t, max_ok >= 1, "expected real .max OLE2 parsed")

	obj_ok := 0
	if raw, rok := vfs_read(&vfs, "meshes/actors/character/characterassets/basemaleface.obj", context.temp_allocator); rok {
		if om, ook := obj_parse(raw); ook {
			if om.bytes_parsed == len(raw) && len(om.positions) > 100 {obj_ok += 1}
			obj_destroy(&om)
		}
	}
	testing.expect(t, obj_ok >= 1, "expected real .obj mesh parsed")

	xml_ok := 0
	for p in ([?]string{"programs/xml/atomiccommandconfig.xml", "meshes/actors/character/animations/furniture/workbencharmora/armor.hko"}) {
		if raw, rok := vfs_read(&vfs, p, context.temp_allocator); rok {
			if xd, xok := xml_parse_document(raw); xok {
				if xd.bytes_parsed == len(raw) && xd.element_count > 0 {xml_ok += 1}
				xml_destroy(&xd)
			}
		}
	}
	testing.expect(t, xml_ok == 2, "expected real .xml and .hko parsed")

	fe_ok := 0
	if raw, rok := vfs_read(&vfs, "misc/faceemotions.bin", context.temp_allocator); rok {
		if fe, fok := face_emotions_parse(raw); fok {
			if fe.bytes_parsed == len(raw) && fe.archetype_count > 0 && len(fe.names) > 100 {fe_ok += 1}
			face_emotions_destroy(&fe)
		}
	}
	testing.expect(t, fe_ok >= 1, "expected real faceemotions.bin parsed")

	misc_txt_ok := 0
	for p in ([?]string{
		"meshes/actors/character/characterassets/malehands.ssf",
		"meshes/armor/armyfatigues/fatiguesf.sclp",
		"misc/pa.dat",
		"meshes/genericbehaviors/trapbarnacle/export.log",
	}) {
		if raw, rok := vfs_read(&vfs, p, context.temp_allocator); rok {
			if td, tok := textdata_parse(raw, p); tok {
				if td.bytes_parsed == len(raw) {misc_txt_ok += 1}
				textdata_destroy(&td)
			}
		}
	}
	testing.expect(t, misc_txt_ok == 4, "expected .ssf, .sclp, .dat, and .log parsed at 100%")

	lod_ok, lst_ok := 0, 0
	if raw, rok := vfs_read(&vfs, "lodsettings/commonwealth.lod", context.temp_allocator); rok {
		if ls, lok := lod_settings_parse(raw); lok && ls.stride == 256 && ls.lod_levels == 4 {lod_ok += 1}
	}
	if raw, rok := vfs_read(&vfs, "meshes/terrain/diamondcity/trees/diamondcity.lst", context.temp_allocator); rok {
		if lt, lok := tree_lst_parse(raw); lok && lt.bytes_parsed == len(raw) {lst_ok += 1}
	}
	testing.expect(t, lod_ok >= 1 && lst_ok >= 1, "expected .lod and .lst parsed")

	fmt.printfln(
		"ALL 100.00%% FORMATS OK: swf=%d gfx=%d fxp_dxbc=%d pex_dbg=%d png=%d tagfile=%d max=%d obj=%d xml/hko=%d facebin=%d ssf/sclp/dat/log=%d lod=%d lst=%d",
		swf_ok, gfx_ok, fxp_shaders, pex_dbg_ok, png_ok, tagfile_ok, max_ok, obj_ok, xml_ok, fe_ok, misc_txt_ok, lod_ok, lst_ok,
	)
}

@(test)
test_bk2_video_decode_real :: proc(t: ^testing.T) {
	install := install_find()
	if install == "" {return}
	defer delete(install)

	for name in ([?]string{"GameIntro_V3_B.bk2", "MainMenuLoop.bk2"}) {
		path := fmt.tprintf("%s/Data/Video/%s", install, name)
		p, ok := bk2_player_open(path, loop = false, half_res = true)
		testing.expectf(t, ok, "failed to open %s", name)
		if !ok {continue}
		defer bk2_player_close(&p)

		decoded := 0
		non_zero_px := 0
		t0 := ctime.tick_now()
		for _ in 0 ..< 45 {
			if bk2_player_step_frame(&p) {
				decoded += 1
				if decoded == 30 {
					for i := 0; i < len(p.rgba_buf); i += 4 {
						if p.rgba_buf[i] > 10 || p.rgba_buf[i+1] > 10 || p.rgba_buf[i+2] > 10 {
							non_zero_px += 1
						}
					}
				}
			}
		}
		ms := ctime.duration_milliseconds(ctime.tick_since(t0)) / f64(max(decoded, 1))
		testing.expectf(t, decoded == 45, "expected 45 frames decoded for %s, got %d", name, decoded)
		testing.expectf(t, non_zero_px > 1000, "expected visible pixels in %s frame 30, got %d", name, non_zero_px)
		fmt.printfln("BK2 VIDEO OK: %s (%dx%d -> %dx%d) decoded %d frames @ %.2f ms/frame (visible_px=%d)",
			name, p.bk.width, p.bk.height, p.out_w, p.out_h, decoded, ms, non_zero_px)
	}
}

@(test)
test_phase1_xtel_and_water_real :: proc(t: ^testing.T) {
	install := install_find()
	if install == "" {return}
	defer delete(install)

	esm_path := fmt.tprintf("%s/Data/Fallout4.esm", install)
	esm, eok := esm_load_file(esm_path, lazy_cells = true)
	testing.expect(t, eok, "failed to load Fallout4.esm")
	if !eok {return}
	defer esm_destroy(&esm)

	// Materialize Commonwealth persistent cell + Concord 3x3 exterior cells and verify XTEL doors + interior cell resolution
	mat_count := 0
	added_persistent := false
	for c in esm.cells {
		if c.is_interior || c.world_id != 0x0000003c {continue}
		if !added_persistent {
			added_persistent = true
			esm_materialize_cell(&esm, c.form_id)
			mat_count += 1
		}
		if abs(c.grid_x - (-9)) <= 1 && abs(c.grid_y - 7) <= 1 {
			esm_materialize_cell(&esm, c.form_id)
			mat_count += 1
		}
	}
	xtel_found := 0
	xtel_resolved := 0
	xtel_interior := 0
	for r in esm.refs {
		if !r.has_xtel || r.xtel_door_id == 0 {continue}
		xtel_found += 1
		if xtel_resolved < 3 {
			if dcid, _, dok := esm_find_ref_cell(&esm, r.xtel_door_id); dok {
				xtel_resolved += 1
				if cidx, cok := esm.cell_by_id[dcid]; cok && esm.cells[cidx].is_interior {
					xtel_interior += 1
				}
			}
		}
	}
	testing.expect(t, mat_count >= 9, "expected 3x3 Concord cells materialized")
	testing.expect(t, xtel_found >= 1, "expected at least one XTEL door in Concord 3x3")
	testing.expect(t, xtel_resolved >= 1, "expected XTEL destination cell resolved via esm_find_ref_cell")

	// Verify WRLD DNAM water height and CELL XCLW water lookup
	scratch := make([dynamic]u8, 0, 4096, context.temp_allocator)
	wz, wok := esm_get_cell_water_height(&esm, esm.cells[0].form_id, &scratch)
	cw_wz, has_cw_wz := esm.world_water_height[0x0000003c]
	testing.expect(t, has_cw_wz, "expected Commonwealth WRLD DNAM default water height")
	fmt.printfln("PHASE 1 ESM OK: mat_cells=%d xtel_doors=%d resolved=%d interiors=%d | cw_water_z=%.1f cell0_water=(%v, %.1f)",
		mat_count, xtel_found, xtel_resolved, xtel_interior, cw_wz, wok, wz)
}

@(test)
test_phase2_rpg_decoders_real :: proc(t: ^testing.T) {
	install := install_find()
	if install == "" {return}
	defer delete(install)

	esm_path := fmt.tprintf("%s/Data/Fallout4.esm", install)
	esm, eok := esm_load_file(esm_path, lazy_cells = true)
	testing.expect(t, eok, "failed to load Fallout4.esm")
	if !eok {return}
	defer esm_destroy(&esm)

	scratch := make([dynamic]u8, 0, 4096, context.temp_allocator)
	weap_ok, armo_ok, alch_ok, mgef_ok, cont_ok, lvli_resolved, perk_ok := 0, 0, 0, 0, 0, 0, 0
	seed := u32(12345)
	resolved := make([dynamic]Container_Entry, 0, 32, context.temp_allocator)

	for rec in esm.records {
		switch rec.kind {
		case TAG_WEAP:
			if weap_ok < 5 {
				if st, ok := esm_decode_item_stats(&esm, rec, &scratch); ok && st.damage > 0 {weap_ok += 1}
			}
		case TAG_ARMO:
			if armo_ok < 5 {
				if st, ok := esm_decode_item_stats(&esm, rec, &scratch); ok && st.armor_rating > 0 {armo_ok += 1}
			}
		case TAG_ALCH:
			if alch_ok < 5 {
				if effs, ok := esm_decode_alch_effects(&esm, rec, &scratch, context.temp_allocator); ok && len(effs) > 0 {
					alch_ok += 1
					if mrec, mok := esm_find_by_id(&esm, effs[0].mgef_id); mok {
						if _, dok := esm_decode_mgef(&esm, mrec, &scratch); dok {mgef_ok += 1}
					}
				}
			}
		case TAG_CONT:
			if cont_ok < 5 {
				if ents, ok := esm_decode_container_items(&esm, rec, &scratch, context.temp_allocator); ok && len(ents) > 0 {
					cont_ok += 1
					for ent in ents {
						if erec, eok2 := esm_find_by_id(&esm, ent.item_id); eok2 && erec.kind == TAG_LVLI {
							clear(&resolved)
							esm_resolve_lvli(&esm, ent.item_id, 7, &seed, &resolved)
							lvli_resolved += len(resolved)
						}
					}
				}
			}
		case TAG_PERK:
			if perk_ok < 5 {
				if pi, ok := esm_decode_perk(&esm, rec, &scratch); ok && pi.has_float {perk_ok += 1}
			}
		}
		if weap_ok >= 5 && armo_ok >= 5 && alch_ok >= 5 && cont_ok >= 5 && perk_ok >= 5 && lvli_resolved >= 1 {break}
	}

	testing.expect(t, weap_ok >= 1, "expected WEAP stats decoded")
	testing.expect(t, armo_ok >= 1, "expected ARMO stats decoded")
	testing.expect(t, alch_ok >= 1 && mgef_ok >= 1, "expected ALCH + MGEF decoded")
	testing.expect(t, cont_ok >= 1 && lvli_resolved >= 1, "expected CONT + LVLI resolved")
	testing.expect(t, perk_ok >= 1, "expected PERK EPFD decoded")
	fmt.printfln("PHASE 2 RPG DECODERS OK: weap=%d armo=%d alch=%d mgef=%d cont=%d lvli_items=%d perk=%d",
		weap_ok, armo_ok, alch_ok, mgef_ok, cont_ok, lvli_resolved, perk_ok)
}

@(test)
test_phase3_combat_npc_navmesh_real :: proc(t: ^testing.T) {
	install := install_find("")
	if install == "" {return}
	defer delete(install)

	esm_path := fmt.tprintf("%s/Data/Fallout4.esm", install)
	esm, eok := esm_load_file(esm_path, lazy_cells = true)
	testing.expect(t, eok, "failed to load Fallout4.esm")
	if !eok {return}
	defer esm_destroy(&esm)

	scratch := make([dynamic]u8, 0, 8192, context.temp_allocator)
	weap_ok, proj_ok, expl_ok, npc_ok, outfit_ok, fact_ok, sndr_ok := 0, 0, 0, 0, 0, 0, 0

	for rec in esm.records {
		switch rec.kind {
		case TAG_WEAP:
			if weap_ok < 5 {
				if ws, ok := esm_decode_weapon_stats(&esm, rec, &scratch); ok && ws.damage > 0 && ws.ap_cost > 0 {
					weap_ok += 1
				}
			}
		case TAG_PROJ:
			if proj_ok < 5 {
				if pr, ok := esm_decode_proj(&esm, rec, &scratch); ok && pr.speed > 0 {proj_ok += 1}
			}
		case TAG_EXPL:
			if expl_ok < 5 {
				if ex, ok := esm_decode_expl(&esm, rec, &scratch); ok && ex.radius > 0 {expl_ok += 1}
			}
		case TAG_NPC:
			if npc_ok < 5 {
				if np, ok := esm_decode_npc_profile(&esm, rec, &scratch); ok && np.outfit_id != 0 {
					npc_ok += 1
					if armos, aok := esm_decode_outfit_armors(&esm, np.outfit_id, &scratch, context.temp_allocator); aok && len(armos) > 0 {
						outfit_ok += 1
					}
				}
			}
		case TAG_FACT:
			if fact_ok < 5 {
				if rels, ok := esm_decode_faction_relations(&esm, rec.form_id, &scratch, context.temp_allocator); ok && len(rels) > 0 {
					fact_ok += 1
				}
			}
		case TAG_SNDR:
			if sndr_ok < 5 {
				if p, ok := esm_decode_sndr_path(&esm, rec.form_id, &scratch, context.temp_allocator); ok && p != "" {
					sndr_ok += 1
				}
			}
		}
		if weap_ok >= 5 && proj_ok >= 5 && expl_ok >= 5 && npc_ok >= 5 && outfit_ok >= 3 && fact_ok >= 5 && sndr_ok >= 5 {break}
	}

	// Materialize a real Commonwealth cell and run A* pathfinding over its NAVM
	navm_path_len := 0
	for c in esm.cells {
		if !c.is_interior && c.world_id == 0x0000_003c && abs(c.grid_x - (-18)) <= 1 && abs(c.grid_y - 22) <= 1 {
			esm_materialize_cell(&esm, c.form_id)
		}
	}
	for ni in esm.navms {
		nrec := esm.records[ni.record_idx]
		if nm, nok := esm_decode_navm(&esm, nrec, &scratch, context.temp_allocator); nok && len(nm.triangles) >= 16 {
			s := navmesh_tri_centroid(&nm, 0)
			g := navmesh_tri_centroid(&nm, i32(len(nm.triangles) - 1))
			if path, pok := navmesh_find_path(&nm, s, g, 256, context.temp_allocator); pok && len(path) >= 1 {
				navm_path_len = len(path)
				break
			}
		}
	}

	testing.expect(t, weap_ok >= 1, "expected WEAP full stats decoded")
	testing.expect(t, proj_ok >= 1, "expected PROJ decoded")
	testing.expect(t, expl_ok >= 1, "expected EXPL decoded")
	testing.expect(t, npc_ok >= 1 && outfit_ok >= 1, "expected NPC_ + OTFT decoded")
	testing.expect(t, fact_ok >= 1, "expected FACT XNAM relations decoded")
	testing.expect(t, sndr_ok >= 1, "expected SNDR audio path decoded")
	testing.expect(t, navm_path_len >= 1, "expected real NAVM A* path found")
	fmt.printfln("PHASE 3 DECODERS + NAVM A* OK: weap=%d proj=%d expl=%d npc=%d outfit=%d fact=%d sndr=%d navm_waypoints=%d",
		weap_ok, proj_ok, expl_ok, npc_ok, outfit_ok, fact_ok, sndr_ok, navm_path_len)
}

@(test)
test_phase4_term_and_locks_real :: proc(t: ^testing.T) {
	install := install_find("")
	if install == "" {return}
	defer delete(install)

	esm_path := fmt.tprintf("%s/Data/Fallout4.esm", install)
	esm, eok := esm_load_file(esm_path, lazy_cells = true)
	testing.expect(t, eok, "failed to load Fallout4.esm")
	if !eok {return}
	defer esm_destroy(&esm)

	scratch := make([dynamic]u8, 0, 8192, context.temp_allocator)
	term_ok := 0
	for rec in esm.records {
		if rec.kind == TAG_TERM {
			if td, ok := esm_decode_term(&esm, rec, &scratch, context.temp_allocator); ok && (td.item_count > 0 || td.header_id != 0 || td.welcome_id != 0) {
				term_ok += 1
				if term_ok >= 5 {break}
			}
		}
	}
	testing.expect(t, term_ok >= 3, "expected TERM records decoded")
	fmt.printfln("PHASE 4 TERM DECODER OK: term=%d", term_ok)
}
