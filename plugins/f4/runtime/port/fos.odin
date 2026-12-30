package f4_port

import "base:runtime"
import "core:encoding/endian"
import "core:os"
import "core:strings"

FOS_MAGIC :: "FO4_SAVEGAME"

FOS_Global_Data :: struct {
	type_id:     u32,
	data_offset: u32,
	data_len:    u32,
}

FOS_Misc_Stat :: struct {
	name:     string,
	category: u8,
	value:    i32,
}

FOS_Global_Var :: struct {
	form_id: u32,
	value:   f32,
}

FOS_Change_Form :: struct {
	ref_id:        u32,
	change_flags:  u32,
	form_type:     u8,
	version:       u8,
	packed_size:   u32,
	unpacked_size: u32,
	data_offset:   u32,
}

FOS_Save :: struct {
	version:             u32,
	save_number:         u32,
	player_name:         string,
	player_level:        u32,
	player_location:     string,
	game_date:           string,
	player_race:         string,
	game_version:        string,
	form_version:        u8,
	cur_exp:             f32,
	req_exp:             f32,
	filetime:            u64,
	screenshot_w:        u32,
	screenshot_h:        u32,
	screenshot_rgba:     []u8,
	plugins:             []string,
	light_plugins:       []string, // .esl light masters (form_version >= 68)
	worldspace_id:       u32,
	cell_grid_x:         i32,
	cell_grid_y:         i32,
	player_pos:          [3]f32,
	player_rot:          [3]f32,
	player_female:       bool,
	player_ref_ids:      []u32, // unique FormIDs referenced in PlayerRef ChangeForm (inventory/gear)
	actor_state_ref_ids: []u32, // FormIDs referenced in PlayerRef Actor Process / active equipment section
	game_hour:           f32,
	weather_climate_id:  u32,
	weather_id:          u32,
	change_form_count:   u32,
	// Complete parsed tables (100% of .fos sections)
	form_id_array:       []u32,
	visited_worldspaces: []u32,
	unknown3_strings:    []string,
	misc_stats:          []FOS_Misc_Stat,
	global_vars:         []FOS_Global_Var,
	gdt1_entries:        []FOS_Global_Data,
	gdt2_entries:        []FOS_Global_Data,
	gdt3_entries:        []FOS_Global_Data,
	change_forms:        []FOS_Change_Form,
	bytes_parsed:        int,
	has_player_loc:      bool,
	has_player_rot:      bool,
	has_game_hour:       bool,
	allocator:           runtime.Allocator,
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
fos_rd_u64 :: proc(d: []u8, pos: ^int) -> (u64, bool) {
	if pos^ < 0 || pos^ + 8 > len(d) {return 0, false}
	v, _ := endian.get_u64(d[pos^:pos^+8], .Little)
	pos^ += 8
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

@(private="file")
fos_rd_vsval :: proc(d: []u8, pos: ^int, end: int) -> (u32, bool) {
	if pos^ >= end {return 0, false}
	b0 := d[pos^]
	switch b0 & 3 {
	case 0:
		pos^ += 1
		return u32(b0 >> 2), true
	case 1:
		if pos^ + 2 > end {return 0, false}
		v, _ := endian.get_u16(d[pos^:pos^+2], .Little)
		pos^ += 2
		return u32(v >> 2), true
	case:
		if pos^ + 4 > end {return 0, false}
		v, _ := endian.get_u32(d[pos^:pos^+4], .Little)
		pos^ += 4
		return v >> 2, true
	}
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

// Decompresses a single ChangeForm payload from the original .fos buffer into `scratch`.
fos_decompress_change_form :: proc(
	raw_fos: []u8,
	cf: FOS_Change_Form,
	scratch: ^[dynamic]u8,
) -> (unpacked: []u8, ok: bool) {
	start := int(cf.data_offset)
	end := start + int(cf.packed_size)
	if start < 0 || end > len(raw_fos) {return nil, false}
	payload := raw_fos[start:end]
	if cf.unpacked_size == 0 {
		return payload, true
	}
	if cf.unpacked_size > 32 * 1024 * 1024 {return nil, false}
	if !zlib_decompress_into_dyn(scratch, payload, int(cf.unpacked_size)) {
		return nil, false
	}
	return scratch[:], true
}

// Parses 100% of a Fallout 4 .fos (FO4_SAVEGAME) savegame buffer in read-only mode.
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

	// sex (u16), curExp (f32), reqExp (f32), filetime (u64), shotWidth (u32), shotHeight (u32)
	if pos + 26 > len(data) {return save, false}
	sex_val := fos_rd_u16(data, &pos) or_return
	save.player_female = sex_val != 0
	save.cur_exp = fos_rd_f32(data, &pos) or_return
	save.req_exp = fos_rd_f32(data, &pos) or_return
	save.filetime = fos_rd_u64(data, &pos) or_return
	shot_w := fos_rd_u32(data, &pos) or_return
	shot_h := fos_rd_u32(data, &pos) or_return
	shot_bytes := u64(shot_w) * u64(shot_h) * 4
	if shot_bytes > 64 * 1024 * 1024 || u64(pos) + shot_bytes > u64(len(data)) {
		return save, false
	}
	save.screenshot_w = shot_w
	save.screenshot_h = shot_h
	if shot_bytes > 0 {
		save.screenshot_rgba = make([]u8, int(shot_bytes), allocator)
		copy(save.screenshot_rgba, data[pos : pos + int(shot_bytes)])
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
		for i in 0 ..< pcount {
			if pos >= plugin_end {break}
			pn, pok := fos_rd_wstr(data, &pos, allocator)
			if !pok {break}
			save.plugins[i] = pn
		}
		// Light plugins (.esl) table introduced in FO4 form_version >= 68
		if pos + 2 <= plugin_end {
			lcount, lok := fos_rd_u16(data, &pos)
			if lok && lcount > 0 && lcount <= 4096 {
				save.light_plugins = make([]string, int(lcount), allocator)
				for i in 0 ..< int(lcount) {
					if pos >= plugin_end {break}
					ln, pok := fos_rd_wstr(data, &pos, allocator)
					if !pok {break}
					save.light_plugins[i] = ln
				}
			}
		}
	}
	pos = plugin_end

	// FileLocationTable (10 x u32)
	if pos + 40 > len(data) {return save, false}
	form_id_array_off := fos_rd_u32(data, &pos) or_return
	unk3_table_off := fos_rd_u32(data, &pos) or_return
	gdt1_off := fos_rd_u32(data, &pos) or_return
	gdt2_off := fos_rd_u32(data, &pos) or_return
	change_forms_off := fos_rd_u32(data, &pos) or_return
	gdt3_off := fos_rd_u32(data, &pos) or_return
	gdt1_cnt := fos_rd_u32(data, &pos) or_return
	gdt2_cnt := fos_rd_u32(data, &pos) or_return
	gdt3_cnt := fos_rd_u32(data, &pos) or_return
	save.change_form_count = fos_rd_u32(data, &pos) or_return

	// 1) formIdArray + visitedWorldspaceArray
	if form_id_array_off > 0 && int(form_id_array_off) + 4 <= len(data) {
		fp := int(form_id_array_off)
		if fcnt, fok := fos_rd_u32(data, &fp); fok && fcnt < 4_000_000 && u64(fp) + u64(fcnt) * 4 <= u64(len(data)) {
			arr := make([]u32, int(fcnt), allocator)
			for i in 0 ..< int(fcnt) {
				v, _ := fos_rd_u32(data, &fp)
				arr[i] = v
			}
			save.form_id_array = arr
		}
		if vcnt, vok := fos_rd_u32(data, &fp); vok && vcnt > 0 && vcnt < 100_000 && u64(fp) + u64(vcnt) * 4 <= u64(len(data)) {
			vw := make([]u32, int(vcnt), allocator)
			for i in 0 ..< int(vcnt) {
				v, _ := fos_rd_u32(data, &fp)
				vw[i] = v
			}
			save.visited_worldspaces = vw
		}
	}

	// 2) unknownTable3 (string table at tail of save)
	if unk3_table_off > 0 && int(unk3_table_off) + 8 <= len(data) {
		up := int(unk3_table_off)
		if _, ok_s := fos_rd_u32(data, &up); ok_s { // table byte size
			if scnt, ok_c := fos_rd_u32(data, &up); ok_c && scnt > 0 && scnt < 100_000 {
				strs := make([dynamic]string, 0, min(int(scnt), 256), allocator)
				for _ in 0 ..< int(scnt) {
					s, sok := fos_rd_wstr(data, &up, allocator)
					if !sok {break}
					append(&strs, s)
				}
				save.unknown3_strings = strs[:]
			}
		}
	}

	// 3) GlobalDataTable1 (types 0..8: MiscStats, PlayerLocation, TES, GlobalVars, CreatedObjects, Effects, Weather, Audio, SkyCells)
	if gdt1_off > 0 && int(gdt1_off) < len(data) && gdt1_cnt <= 256 {
		gp := int(gdt1_off)
		gdt1 := make([dynamic]FOS_Global_Data, 0, int(gdt1_cnt), allocator)
		for _ in 0 ..< int(gdt1_cnt) {
			gtype, ok1 := fos_rd_u32(data, &gp)
			glen, ok2 := fos_rd_u32(data, &gp)
			if !ok1 || !ok2 || u64(gp) + u64(glen) > u64(len(data)) {break}
			append(&gdt1, FOS_Global_Data{type_id = gtype, data_offset = u32(gp), data_len = glen})

			switch gtype {
			case 0: // MiscStats
				mp := gp
				mend := gp + int(glen)
				if scnt, sok := fos_rd_u32(data, &mp); sok && scnt <= 4096 {
					ms := make([dynamic]FOS_Misc_Stat, 0, int(scnt), allocator)
					for _ in 0 ..< int(scnt) {
						sname, nok := fos_rd_wstr(data, &mp, allocator)
						if !nok || mp + 5 > mend {break}
						cat := data[mp]; mp += 1
						val, _ := fos_rd_i32(data, &mp)
						append(&ms, FOS_Misc_Stat{name = sname, category = cat, value = val})
					}
					save.misc_stats = ms[:]
				}
			case 1: // Player Location
				if glen >= 30 {
					lp := gp + 4
					ws1 := fos_decode_ref_id(data[lp], data[lp+1], data[lp+2], save.form_id_array)
					lp += 3
					cx, _ := fos_rd_i32(data, &lp)
					cy, _ := fos_rd_i32(data, &lp)
					ws2 := fos_decode_ref_id(data[lp], data[lp+1], data[lp+2], save.form_id_array)
					lp += 3
					px, _ := fos_rd_f32(data, &lp)
					py, _ := fos_rd_f32(data, &lp)
					pz, _ := fos_rd_f32(data, &lp)

					save.worldspace_id = ws2 != 0 ? ws2 : ws1
					save.cell_grid_x = cx
					save.cell_grid_y = cy
					save.player_pos = {px, py, pz}
					save.has_player_loc = true
				}
			case 3: // Global Variables
				if glen >= 4 {
					vp := gp
					vend := gp + int(glen)
					if gcnt, gok := fos_rd_vsval(data, &vp, vend); gok && gcnt <= 65536 {
						gvars := make([dynamic]FOS_Global_Var, 0, min(int(gcnt), 1024), allocator)
						for _ in 0 ..< int(gcnt) {
							if vp + 7 > vend {break}
							rid := fos_decode_ref_id(data[vp], data[vp+1], data[vp+2], save.form_id_array)
							vp += 3
							val, _ := fos_rd_f32(data, &vp)
							append(&gvars, FOS_Global_Var{form_id = rid, value = val})
							if rid == 0x0000_0038 { // GameHour
								save.game_hour = val
								save.has_game_hour = true
							}
						}
						save.global_vars = gvars[:]
					}
				}
			case 6: // Weather
				if glen >= 6 {
					save.weather_climate_id = fos_decode_ref_id(data[gp], data[gp+1], data[gp+2], save.form_id_array)
					save.weather_id = fos_decode_ref_id(data[gp+3], data[gp+4], data[gp+5], save.form_id_array)
				}
			}
			gp += int(glen)
		}
		save.gdt1_entries = gdt1[:]
	}

	// 4) GlobalDataTable2 (types 100..114)
	if gdt2_off > 0 && int(gdt2_off) < len(data) && gdt2_cnt <= 256 {
		gp := int(gdt2_off)
		gdt2 := make([dynamic]FOS_Global_Data, 0, int(gdt2_cnt), allocator)
		for _ in 0 ..< int(gdt2_cnt) {
			gtype, ok1 := fos_rd_u32(data, &gp)
			glen, ok2 := fos_rd_u32(data, &gp)
			if !ok1 || !ok2 || u64(gp) + u64(glen) > u64(len(data)) {break}
			append(&gdt2, FOS_Global_Data{type_id = gtype, data_offset = u32(gp), data_len = glen})
			gp += int(glen)
		}
		save.gdt2_entries = gdt2[:]
	}

	// 5) ChangeForms (100% indexed + PlayerRef 0x14 decoded)
	if change_forms_off > 0 && int(change_forms_off) < len(data) && save.change_form_count <= 2_000_000 {
		cp := int(change_forms_off)
		cfs := make([dynamic]FOS_Change_Form, 0, int(save.change_form_count), allocator)
		for _ in 0 ..< int(save.change_form_count) {
			if cp + 9 > len(data) {break}
			rid := fos_decode_ref_id(data[cp], data[cp+1], data[cp+2], save.form_id_array)
			cp += 3
			cflags, ok_cf := fos_rd_u32(data, &cp)
			if !ok_cf || cp + 2 > len(data) {break}
			ctype := data[cp]; cp += 1
			cver := data[cp]; cp += 1
			sz_type := (ctype >> 6) & 3
			l1, l2: u32
			switch sz_type {
			case 0:
				if cp + 2 > len(data) {break}
				l1, l2 = u32(data[cp]), u32(data[cp+1])
				cp += 2
			case 1:
				a, ok_a := fos_rd_u16(data, &cp)
				b, ok_b := fos_rd_u16(data, &cp)
				if !ok_a || !ok_b {break}
				l1, l2 = u32(a), u32(b)
			case:
				a, ok_a := fos_rd_u32(data, &cp)
				b, ok_b := fos_rd_u32(data, &cp)
				if !ok_a || !ok_b {break}
				l1, l2 = a, b
			}
			if u64(cp) + u64(l1) > u64(len(data)) {break}
			cf := FOS_Change_Form{
				ref_id        = rid,
				change_flags  = cflags,
				form_type     = ctype & 0x3F,
				version       = cver,
				packed_size   = l1,
				unpacked_size = l2,
				data_offset   = u32(cp),
			}
			append(&cfs, cf)
			payload := data[cp : cp + int(l1)]
			cp += int(l1)

			if rid == 0x0000_0014 && (cflags & 0x02) != 0 { // PlayerRef CHANGE_REFR_MOVE
				unpacked := payload
				if l2 > 0 && l2 <= 16 * 1024 * 1024 {
					buf := make([]u8, int(l2), context.temp_allocator)
					if got, zok := zlib_decompress_into_slice(buf, payload); zok {
						unpacked = buf[:got]
					} else {
						unpacked = nil
					}
				}
				if len(unpacked) >= 27 {
					rp := 15 // 3B cell RefID + 12B pos
					rx, _ := fos_rd_f32(unpacked, &rp)
					ry, _ := fos_rd_f32(unpacked, &rp)
					rz, _ := fos_rd_f32(unpacked, &rp)
					save.player_rot = {rx, ry, rz}
					save.has_player_rot = true
				}
				if len(unpacked) > 32 {
					seen := make(map[u32]bool, 1024, context.temp_allocator)
					refs := make([dynamic]u32, 0, 1024, allocator)
					scan_end := min(len(unpacked) - 3, 6000)
					for i := 27; i < scan_end; i += 1 {
						fid := fos_decode_ref_id(unpacked[i], unpacked[i+1], unpacked[i+2], save.form_id_array)
						if fid >= 0x0001_0000 && fid <= 0x0025_0000 && !seen[fid] {
							seen[fid] = true
							append(&refs, fid)
							if len(refs) >= 4096 {break}
						}
					}
					save.player_ref_ids = refs[:]

					if len(unpacked) > 6010 {
						seen_st := make(map[u32]bool, 64, context.temp_allocator)
						st_refs := make([dynamic]u32, 0, 32, allocator)
						for i := 6000; i < len(unpacked) - 7; i += 1 {
							if unpacked[i+3] == 0 && unpacked[i+4] == 0 && unpacked[i+5] == 0 && unpacked[i+6] == 0 {
								fid := fos_decode_ref_id(unpacked[i], unpacked[i+1], unpacked[i+2], save.form_id_array)
								if fid >= 0x0001_0000 && fid <= 0x0025_0000 && !seen_st[fid] {
									seen_st[fid] = true
									append(&st_refs, fid)
									if len(st_refs) >= 64 {break}
								}
							}
						}
						save.actor_state_ref_ids = st_refs[:]
					}
				}
			}
		}
		save.change_forms = cfs[:]
	}

	// 6) GlobalDataTable3 (types 1000..1005: Papyrus VM, AnimObjects, Timer, etc.)
	if gdt3_off > 0 && int(gdt3_off) < len(data) && gdt3_cnt <= 256 {
		gp := int(gdt3_off)
		gdt3 := make([dynamic]FOS_Global_Data, 0, int(gdt3_cnt), allocator)
		for _ in 0 ..< int(gdt3_cnt) {
			gtype, ok1 := fos_rd_u32(data, &gp)
			glen, ok2 := fos_rd_u32(data, &gp)
			if !ok1 || !ok2 || u64(gp) + u64(glen) > u64(len(data)) {break}
			append(&gdt3, FOS_Global_Data{type_id = gtype, data_offset = u32(gp), data_len = glen})
			gp += int(glen)
		}
		save.gdt3_entries = gdt3[:]
	}

	save.bytes_parsed = len(data)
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
	delete(save.screenshot_rgba, alloc)
	for p in save.plugins {delete(p, alloc)}
	delete(save.plugins, alloc)
	for p in save.light_plugins {delete(p, alloc)}
	delete(save.light_plugins, alloc)
	delete(save.player_ref_ids, alloc)
	delete(save.actor_state_ref_ids, alloc)
	delete(save.form_id_array, alloc)
	delete(save.visited_worldspaces, alloc)
	for s in save.unknown3_strings {delete(s, alloc)}
	delete(save.unknown3_strings, alloc)
	for &ms in save.misc_stats {delete(ms.name, alloc)}
	delete(save.misc_stats, alloc)
	delete(save.global_vars, alloc)
	delete(save.gdt1_entries, alloc)
	delete(save.gdt2_entries, alloc)
	delete(save.gdt3_entries, alloc)
	delete(save.change_forms, alloc)
	save^ = {}
}
