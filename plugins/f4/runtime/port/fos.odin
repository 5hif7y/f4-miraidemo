package f4_port

import "base:runtime"
import "core:encoding/endian"
import "core:os"
import "core:strings"

FOS_MAGIC :: "FO4_SAVEGAME"

FOS_Save :: struct {
	version:           u32,
	save_number:       u32,
	player_name:       string,
	player_level:      u32,
	player_location:   string,
	game_date:         string,
	player_race:       string,
	game_version:      string,
	form_version:      u8,
	plugins:           []string,
	worldspace_id:     u32,
	cell_grid_x:       i32,
	cell_grid_y:       i32,
	player_pos:        [3]f32,
	change_form_count: u32,
	has_player_loc:    bool,
	allocator:         runtime.Allocator,
}

@(private="file")
fos_rd_u16 :: proc(d: []u8, pos: ^int) -> (u16, bool) {
	if pos^ < 0 || pos^ + 2 > len(d) {return 0, false}
	v, _ := endian.get_u16(d[pos^:pos^+2], .Little)
	pos^ += 2
	return v, true
}

@(private="file")
fos_rd_u32 :: proc(d: []u8, pos: ^int) -> (u32, bool) {
	if pos^ < 0 || pos^ + 4 > len(d) {return 0, false}
	v, _ := endian.get_u32(d[pos^:pos^+4], .Little)
	pos^ += 4
	return v, true
}

@(private="file")
fos_rd_i32 :: proc(d: []u8, pos: ^int) -> (i32, bool) {
	if pos^ < 0 || pos^ + 4 > len(d) {return 0, false}
	v, _ := endian.get_i32(d[pos^:pos^+4], .Little)
	pos^ += 4
	return v, true
}

@(private="file")
fos_rd_f32 :: proc(d: []u8, pos: ^int) -> (f32, bool) {
	if pos^ < 0 || pos^ + 4 > len(d) {return 0, false}
	v, _ := endian.get_f32(d[pos^:pos^+4], .Little)
	pos^ += 4
	return v, true
}

@(private="file")
fos_rd_wstr :: proc(d: []u8, pos: ^int, allocator: runtime.Allocator) -> (string, bool) {
	n, ok := fos_rd_u16(d, pos)
	if !ok || pos^ + int(n) > len(d) {return "", false}
	s := strings.clone(string(d[pos^:pos^+int(n)]), allocator)
	pos^ += int(n)
	return s, true
}

// Decodes a 3-byte Creation Engine savegame RefID (big-endian 24-bit with 2-bit type prefix).
@(private="file")
fos_decode_ref_id :: proc(b0, b1, b2: u8, form_id_array: []u32) -> u32 {
	kind := (b0 >> 6) & 0x03
	val := (u32(b0 & 0x3F) << 16) | (u32(b1) << 8) | u32(b2)
	switch kind {
	case 0: // 1-based index into formIdArray
		if val == 0 || int(val) > len(form_id_array) {return 0}
		return form_id_array[val - 1]
	case 1: // Default master (Fallout4.esm)
		return val
	case 2: // Runtime created form (0xFFxxxxxx)
		return 0xFF00_0000 | val
	}
	return 0
}

// Parses a Fallout 4 .fos (FO4_SAVEGAME) savegame buffer in read-only mode.
fos_parse :: proc(data: []u8, allocator := context.allocator) -> (save: FOS_Save, ok: bool) {
	if len(data) < 64 || string(data[0:12]) != FOS_MAGIC {return {}, false}

	save.allocator = allocator
	defer if !ok {fos_destroy(&save)}

	pos := 12
	_ = fos_rd_u32(data, &pos) or_return // header_size
	save.version = fos_rd_u32(data, &pos) or_return
	save.save_number = fos_rd_u32(data, &pos) or_return
	save.player_name = fos_rd_wstr(data, &pos, allocator) or_return
	save.player_level = fos_rd_u32(data, &pos) or_return
	save.player_location = fos_rd_wstr(data, &pos, allocator) or_return
	save.game_date = fos_rd_wstr(data, &pos, allocator) or_return
	save.player_race = fos_rd_wstr(data, &pos, allocator) or_return

	// sex (u16), curExp (f32), reqExp (f32), filetime (8B), shotWidth (u32), shotHeight (u32)
	if pos + 26 > len(data) {return save, false}
	pos += 18
	shot_w := fos_rd_u32(data, &pos) or_return
	shot_h := fos_rd_u32(data, &pos) or_return
	shot_bytes := u64(shot_w) * u64(shot_h) * 4
	if shot_bytes > 64 * 1024 * 1024 || u64(pos) + shot_bytes > u64(len(data)) {
		return save, false
	}
	pos += int(shot_bytes)

	if pos >= len(data) {return save, false}
	save.form_version = data[pos]
	pos += 1
	save.game_version = fos_rd_wstr(data, &pos, allocator) or_return

	plugin_info_size := fos_rd_u32(data, &pos) or_return
	if u64(pos) + u64(plugin_info_size) > u64(len(data)) {return save, false}
	plugin_end := pos + int(plugin_info_size)
	if pos < plugin_end {
		pcount := int(data[pos])
		pos += 1
		save.plugins = make([]string, pcount, allocator)
		for i in 0..<pcount {
			if pos >= plugin_end {break}
			pn, pok := fos_rd_wstr(data, &pos, allocator)
			if !pok {break}
			save.plugins[i] = pn
		}
	}
	pos = plugin_end

	// FileLocationTable (10 x u32 minimum)
	if pos + 40 > len(data) {return save, false}
	form_id_array_off := fos_rd_u32(data, &pos) or_return
	_ = fos_rd_u32(data, &pos) or_return // unknownTable3Offset
	gdt1_off := fos_rd_u32(data, &pos) or_return
	_ = fos_rd_u32(data, &pos) or_return // gdt2_off
	_ = fos_rd_u32(data, &pos) or_return // change_forms_off
	_ = fos_rd_u32(data, &pos) or_return // gdt3_off
	gdt1_cnt := fos_rd_u32(data, &pos) or_return
	_ = fos_rd_u32(data, &pos) or_return // gdt2_cnt
	_ = fos_rd_u32(data, &pos) or_return // gdt3_cnt
	save.change_form_count = fos_rd_u32(data, &pos) or_return

	// Optional formIdArray (used to resolve RefID kind 0)
	form_id_array: []u32
	if form_id_array_off > 0 && int(form_id_array_off) + 4 <= len(data) {
		fp := int(form_id_array_off)
		if fcnt, fok := fos_rd_u32(data, &fp); fok && fcnt < 4_000_000 && u64(fp) + u64(fcnt) * 4 <= u64(len(data)) {
			arr := make([]u32, int(fcnt), context.temp_allocator)
			for i in 0..<int(fcnt) {
				v, _ := fos_rd_u32(data, &fp)
				arr[i] = v
			}
			form_id_array = arr
		}
	}

	// Scan GlobalDataTable1 for Type 1 (Player Location)
	if gdt1_off > 0 && int(gdt1_off) < len(data) && gdt1_cnt <= 256 {
		gp := int(gdt1_off)
		for _ in 0..<int(gdt1_cnt) {
			gtype, ok1 := fos_rd_u32(data, &gp)
			glen, ok2 := fos_rd_u32(data, &gp)
			if !ok1 || !ok2 || u64(gp) + u64(glen) > u64(len(data)) {break}
			if gtype == 1 && glen >= 30 {
				lp := gp + 4 // skip nextObjectId (u32)
				ws1 := fos_decode_ref_id(data[lp], data[lp+1], data[lp+2], form_id_array)
				lp += 3
				cx, _ := fos_rd_i32(data, &lp)
				cy, _ := fos_rd_i32(data, &lp)
				ws2 := fos_decode_ref_id(data[lp], data[lp+1], data[lp+2], form_id_array)
				lp += 3
				px, _ := fos_rd_f32(data, &lp)
				py, _ := fos_rd_f32(data, &lp)
				pz, _ := fos_rd_f32(data, &lp)

				save.worldspace_id = ws2 != 0 ? ws2 : ws1
				save.cell_grid_x = cx
				save.cell_grid_y = cy
				save.player_pos = {px, py, pz}
				save.has_player_loc = true
				break
			}
			gp += int(glen)
		}
	}

	ok = true
	return save, true
}

fos_load_file :: proc(path: string, allocator := context.allocator) -> (save: FOS_Save, ok: bool) {
	raw, err := os.read_entire_file_from_path(path, context.temp_allocator)
	if err != nil {return {}, false}
	defer delete(raw, context.temp_allocator)
	return fos_parse(raw, allocator)
}

fos_destroy :: proc(save: ^FOS_Save) {
	alloc := save.allocator
	if alloc.procedure == nil {alloc = context.allocator}
	delete(save.player_name, alloc)
	delete(save.player_location, alloc)
	delete(save.game_date, alloc)
	delete(save.player_race, alloc)
	delete(save.game_version, alloc)
	for p in save.plugins {delete(p, alloc)}
	delete(save.plugins, alloc)
	save^ = {}
}
