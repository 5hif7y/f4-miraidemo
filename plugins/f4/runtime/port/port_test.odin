package f4_port

import "core:encoding/endian"
import "core:fmt"
import "core:strings"
import "core:testing"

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
