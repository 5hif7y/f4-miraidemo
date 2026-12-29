package f4_port

import "core:encoding/endian"
import "core:fmt"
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
}
