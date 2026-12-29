package f4_port

import "core:compress/deflate"
import "core:encoding/endian"
import "core:os"
import "core:strings"

FourCC :: [4]u8

TAG_TES4 :: FourCC{'T', 'E', 'S', '4'}
TAG_GRUP :: FourCC{'G', 'R', 'U', 'P'}
TAG_XXXX :: FourCC{'X', 'X', 'X', 'X'}
TAG_WRLD :: FourCC{'W', 'R', 'L', 'D'}
TAG_CELL :: FourCC{'C', 'E', 'L', 'L'}
TAG_REFR :: FourCC{'R', 'E', 'F', 'R'}
TAG_ACHR :: FourCC{'A', 'C', 'H', 'R'}
TAG_LAND :: FourCC{'L', 'A', 'N', 'D'}
TAG_STAT :: FourCC{'S', 'T', 'A', 'T'}
TAG_WEAP :: FourCC{'W', 'E', 'A', 'P'}
TAG_ARMO :: FourCC{'A', 'R', 'M', 'O'}
TAG_NPC  :: FourCC{'N', 'P', 'C', '_'}
TAG_QUST :: FourCC{'Q', 'U', 'S', 'T'}
TAG_CONT :: FourCC{'C', 'O', 'N', 'T'}
TAG_DOOR :: FourCC{'D', 'O', 'O', 'R'}
TAG_ACTI :: FourCC{'A', 'C', 'T', 'I'}
TAG_MISC :: FourCC{'M', 'I', 'S', 'C'}
TAG_ALCH :: FourCC{'A', 'L', 'C', 'H'}
TAG_KYWD :: FourCC{'K', 'Y', 'W', 'D'}
TAG_VMAD :: FourCC{'V', 'M', 'A', 'D'}
TAG_EDID :: FourCC{'E', 'D', 'I', 'D'}
TAG_FULL :: FourCC{'F', 'U', 'L', 'L'}
TAG_MODL :: FourCC{'M', 'O', 'D', 'L'}
TAG_NAME :: FourCC{'N', 'A', 'M', 'E'}
TAG_XSCL :: FourCC{'X', 'S', 'C', 'L'}
TAG_DATA :: FourCC{'D', 'A', 'T', 'A'}
TAG_XCLC :: FourCC{'X', 'C', 'L', 'C'}
TAG_VHGT :: FourCC{'V', 'H', 'G', 'T'}

RECORD_FLAG_COMPRESSED :: u32(0x0004_0000)
RECORD_FLAG_DELETED    :: u32(0x0000_0020)
RECORD_FLAG_DISABLED   :: u32(0x0000_0800)

Form_Record :: struct {
	form_id:      u32,
	kind:         FourCC,
	flags:        u32,
	parent_cell:  u32,
	parent_world: u32,
	edid:         string,
	full_id:      u32,    // localized string ID (or 0)
	full_text:    string, // inline FULL text if non-localized
	model_path:   string, // MODL subrecord if present
	file_offset:  u32,    // offset of record payload inside raw ESM buffer
	data_size:    u32,    // raw payload size in ESM buffer
}

Cell_Info :: struct {
	form_id:     u32,
	world_id:    u32,
	edid:        string,
	grid_x:      i32,
	grid_y:      i32,
	is_interior: bool,
	ref_start:   u32,
	ref_count:   u32,
}

Ref_Info :: struct {
	form_id:  u32,
	base_id:  u32,
	cell_id:  u32,
	world_id: u32,
	pos:      [3]f32,
	rot:      [3]f32,
	scale:    f32,
	flags:    u32,
	is_actor: bool,
}

Land_Info :: struct {
	form_id:     u32,
	cell_id:     u32,
	world_id:    u32,
	record_idx:  u32,
}

Form_Store :: struct {
	raw:         []u8, // entire ESM file buffer (read-only)
	localized:   bool, // TES4 localized strings flag (0x80)
	records:     [dynamic]Form_Record,
	by_id:       map[u32]u32,    // form_id -> index in records
	by_edid:     map[string]u32, // lowercase EDID -> form_id
	cells:       [dynamic]Cell_Info,
	cell_by_id:  map[u32]u32,    // cell form_id -> index in cells
	refs:        [dynamic]Ref_Info,
	lands:       [dynamic]Land_Info,
	kind_counts: map[FourCC]u32,
	// Owns copies of strings that came from compressed records.
	owned_strings: [dynamic]string,
}

Subrecord_Cursor :: struct {
	payload:      []u8,
	pos:          int,
	pending_size: u32,
}

subrecord_cursor :: proc(payload: []u8) -> Subrecord_Cursor {
	return Subrecord_Cursor{payload = payload}
}

// Advances to the next ESM4 subrecord, handling XXXX extended lengths automatically.
subrecord_next :: proc(c: ^Subrecord_Cursor) -> (tag: FourCC, data: []u8, ok: bool) {
	for c.pos + 6 <= len(c.payload) {
		copy(tag[:], c.payload[c.pos:c.pos+4])
		sz16, _ := endian.get_u16(c.payload[c.pos+4:c.pos+6], .Little)
		c.pos += 6

		sz := int(sz16)
		if c.pending_size > 0 {
			sz = int(c.pending_size)
			c.pending_size = 0
		}
		if c.pos + sz > len(c.payload) {return {}, nil, false}

		if tag == TAG_XXXX && sz == 4 {
			ext, _ := endian.get_u32(c.payload[c.pos:c.pos+4], .Little)
			c.pending_size = ext
			c.pos += 4
			continue
		}

		data = c.payload[c.pos:c.pos+sz]
		c.pos += sz
		return tag, data, true
	}
	return {}, nil, false
}

@(private="file")
cstr_slice :: proc(b: []u8) -> string {
	end := len(b)
	for end > 0 && b[end-1] == 0 {end -= 1}
	return string(b[:end])
}

@(private="file")
get_u32le :: proc(b: []u8, off: int) -> u32 {
	v, _ := endian.get_u32(b[off:off+4], .Little)
	return v
}

@(private="file")
get_i32le :: proc(b: []u8, off: int) -> i32 {
	v, _ := endian.get_i32(b[off:off+4], .Little)
	return v
}

@(private="file")
get_f32le :: proc(b: []u8, off: int) -> f32 {
	v, _ := endian.get_f32(b[off:off+4], .Little)
	return v
}

// Returns the uncompressed payload slice for a Form_Record.
// If the record is compressed, decompresses into `scratch` (caller owns/reuses scratch).
esm_record_payload :: proc(
	store: ^Form_Store,
	rec: Form_Record,
	scratch: ^[dynamic]u8,
) -> (payload: []u8, ok: bool) {
	start := int(rec.file_offset)
	end := start + int(rec.data_size)
	if start < 0 || end > len(store.raw) {return nil, false}
	raw_slice := store.raw[start:end]

	if (rec.flags & RECORD_FLAG_COMPRESSED) == 0 {
		return raw_slice, true
	}
	if len(raw_slice) < 4 {return nil, false}
	unpacked := int(get_u32le(raw_slice, 0))
	clear(scratch)
	if err := deflate.decompress_zlib(scratch, raw_slice[4:], unpacked, allocator = scratch.allocator); err != nil {
		return nil, false
	}
	return scratch[:], true
}

@(private="file")
intern_record_string :: proc(store: ^Form_Store, s: string, from_compressed: bool, allocator := context.allocator) -> string {
	if !from_compressed {return s}
	cloned := strings.clone(s, allocator)
	append(&store.owned_strings, cloned)
	return cloned
}

@(private="file")
parse_group_range :: proc(
	store: ^Form_Store,
	start, end: int,
	parent_world: u32,
	parent_cell: u32,
	scratch: ^[dynamic]u8,
	allocator := context.allocator,
) {
	pos := start
	cur_world := parent_world
	cur_cell := parent_cell

	for pos + 24 <= end {
		tag: FourCC
		copy(tag[:], store.raw[pos:pos+4])

		if tag == TAG_GRUP {
			grup_size := int(get_u32le(store.raw, pos + 4))
			if grup_size < 24 || pos + grup_size > end {break}
			label := get_u32le(store.raw, pos + 8)
			grup_type := get_i32le(store.raw, pos + 12)

			child_world := cur_world
			child_cell := cur_cell
			switch grup_type {
			case 1: // World Children -> label is WRLD form_id
				child_world = label
			case 6, 8, 9: // Cell Children / Persistent / Temporary -> label is CELL form_id
				child_cell = label
			}

			parse_group_range(store, pos + 24, pos + grup_size, child_world, child_cell, scratch, allocator)
			pos += grup_size
			continue
		}

		// Standard ESM4 record header (24 bytes):
		// 0..4 type, 4..8 data_size, 8..12 flags, 12..16 form_id, 16..20 revision, 20..22 version, 22..24 unknown
		data_size := int(get_u32le(store.raw, pos + 4))
		flags := get_u32le(store.raw, pos + 8)
		form_id := get_u32le(store.raw, pos + 12)
		payload_off := pos + 24
		next_pos := payload_off + data_size
		if next_pos > end {break}

		if tag == TAG_TES4 {
			store.localized = (flags & 0x80) != 0
			pos = next_pos
			continue
		}

		if tag == TAG_WRLD {
			cur_world = form_id
		} else if tag == TAG_CELL {
			cur_cell = form_id
		}

		rec := Form_Record{
			form_id      = form_id,
			kind         = tag,
			flags        = flags,
			parent_cell  = cur_cell,
			parent_world = cur_world,
			file_offset  = u32(payload_off),
			data_size    = u32(data_size),
		}

		compressed := (flags & RECORD_FLAG_COMPRESSED) != 0
		need_scan := tag == TAG_CELL ||
			tag == TAG_REFR ||
			tag == TAG_ACHR ||
			tag == TAG_STAT ||
			tag == TAG_WRLD ||
			tag == TAG_WEAP ||
			tag == TAG_ARMO ||
			tag == TAG_NPC ||
			tag == TAG_QUST ||
			tag == TAG_CONT ||
			tag == TAG_DOOR ||
			tag == TAG_ACTI ||
			tag == TAG_MISC ||
			tag == TAG_ALCH ||
			tag == TAG_KYWD

		if need_scan {
			payload, pok := esm_record_payload(store, rec, scratch)
			if pok {
				cur := subrecord_cursor(payload)
				cell_grid_x, cell_grid_y: i32
				cell_flags: u16
				ref_base: u32
				ref_pos, ref_rot: [3]f32
				ref_scale := f32(1.0)
				has_data := false

				for {
					stag, sdata, sok := subrecord_next(&cur)
					if !sok {break}

					switch stag {
					case TAG_EDID:
						s := intern_record_string(store, cstr_slice(sdata), compressed, allocator)
						rec.edid = s
					case TAG_FULL:
						if store.localized && len(sdata) == 4 {
							rec.full_id = get_u32le(sdata, 0)
						} else if len(sdata) > 0 {
							rec.full_text = intern_record_string(store, cstr_slice(sdata), compressed, allocator)
						}
					case TAG_MODL:
						rec.model_path = intern_record_string(store, cstr_slice(sdata), compressed, allocator)
					case TAG_NAME:
						if len(sdata) >= 4 {ref_base = get_u32le(sdata, 0)}
					case TAG_XSCL:
						if len(sdata) >= 4 {ref_scale = get_f32le(sdata, 0)}
					case TAG_DATA:
						if (tag == TAG_REFR || tag == TAG_ACHR) && len(sdata) >= 24 {
							ref_pos = {get_f32le(sdata, 0), get_f32le(sdata, 4), get_f32le(sdata, 8)}
							ref_rot = {get_f32le(sdata, 12), get_f32le(sdata, 16), get_f32le(sdata, 20)}
							has_data = true
						} else if tag == TAG_CELL && len(sdata) >= 2 {
							v, _ := endian.get_u16(sdata[0:2], .Little)
							cell_flags = v
						}
					case TAG_XCLC:
						if tag == TAG_CELL && len(sdata) >= 8 {
							cell_grid_x = get_i32le(sdata, 0)
							cell_grid_y = get_i32le(sdata, 4)
						}
					}
				}

				if tag == TAG_CELL {
					cidx := u32(len(store.cells))
					append(&store.cells, Cell_Info{
						form_id     = form_id,
						world_id    = cur_world,
						edid        = rec.edid,
						grid_x      = cell_grid_x,
						grid_y      = cell_grid_y,
						is_interior = (cell_flags & 0x0001) != 0,
					})
					store.cell_by_id[form_id] = cidx
				} else if (tag == TAG_REFR || tag == TAG_ACHR) && ref_base != 0 && has_data {
					append(&store.refs, Ref_Info{
						form_id  = form_id,
						base_id  = ref_base,
						cell_id  = cur_cell,
						world_id = cur_world,
						pos      = ref_pos,
						rot      = ref_rot,
						scale    = ref_scale,
						flags    = flags,
						is_actor = tag == TAG_ACHR,
					})
				}
			}
		}

		rec_idx := u32(len(store.records))
		append(&store.records, rec)
		store.by_id[form_id] = rec_idx
		if rec.edid != "" {
			low := strings.to_lower(rec.edid, allocator)
			append(&store.owned_strings, low)
			store.by_edid[low] = form_id
		}
		store.kind_counts[tag] = store.kind_counts[tag] + 1

		if tag == TAG_LAND {
			append(&store.lands, Land_Info{
				form_id    = form_id,
				cell_id    = cur_cell,
				world_id   = cur_world,
				record_idx = rec_idx,
			})
		}

		pos = next_pos
	}
}

// Loads and indexes an ESM4 file (e.g. Data/Fallout4.esm) from disk in read-only mode.
esm_load_file :: proc(path: string, allocator := context.allocator) -> (store: Form_Store, ok: bool) {
	raw, err := os.read_entire_file_from_path(path, allocator)
	if err != nil {return {}, false}
	return esm_load_buffer(raw, allocator)
}

// Parses an ESM4 buffer (taking ownership of `raw`).
esm_load_buffer :: proc(raw: []u8, allocator := context.allocator) -> (store: Form_Store, ok: bool) {
	if len(raw) < 24 || string(raw[0:4]) != "TES4" {
		delete(raw, allocator)
		return {}, false
	}

	store.raw = raw
	store.records = make([dynamic]Form_Record, 0, 16384, allocator)
	store.by_id = make(map[u32]u32, 16384, allocator)
	store.by_edid = make(map[string]u32, 4096, allocator)
	store.cells = make([dynamic]Cell_Info, 0, 1024, allocator)
	store.cell_by_id = make(map[u32]u32, 1024, allocator)
	store.refs = make([dynamic]Ref_Info, 0, 32768, allocator)
	store.lands = make([dynamic]Land_Info, 0, 1024, allocator)
	store.kind_counts = make(map[FourCC]u32, 128, allocator)
	store.owned_strings = make([dynamic]string, 0, 4096, allocator)

	scratch := make([dynamic]u8, 0, 65536, context.temp_allocator)
	defer delete(scratch)

	parse_group_range(&store, 0, len(raw), 0, 0, &scratch, allocator)
	return store, true
}

esm_destroy :: proc(store: ^Form_Store) {
	delete(store.raw)
	delete(store.records)
	delete(store.by_id)
	delete(store.by_edid)
	delete(store.cells)
	delete(store.cell_by_id)
	delete(store.refs)
	delete(store.lands)
	delete(store.kind_counts)
	for s in store.owned_strings {delete(s)}
	delete(store.owned_strings)
	store^ = {}
}

esm_find_by_id :: proc(store: ^Form_Store, form_id: u32) -> (Form_Record, bool) {
	idx, ok := store.by_id[form_id]
	if !ok {return {}, false}
	return store.records[idx], true
}

esm_find_by_edid :: proc(store: ^Form_Store, edid: string) -> (Form_Record, bool) {
	low := strings.to_lower(edid, context.temp_allocator)
	fid, ok := store.by_edid[low]
	if !ok {return {}, false}
	return esm_find_by_id(store, fid)
}

LAND_GRID_SIZE :: 33

// Decodes a LAND record's VHGT subrecord into a 33x33 height grid (in world units, *8 per step).
esm_decode_land_heights :: proc(
	store: ^Form_Store,
	land: Land_Info,
	heights: ^[LAND_GRID_SIZE * LAND_GRID_SIZE]f32,
	scratch: ^[dynamic]u8,
) -> bool {
	if int(land.record_idx) >= len(store.records) {return false}
	rec := store.records[land.record_idx]
	payload, ok := esm_record_payload(store, rec, scratch)
	if !ok {return false}

	cur := subrecord_cursor(payload)
	for {
		tag, data, sok := subrecord_next(&cur)
		if !sok {break}
		if tag != TAG_VHGT || len(data) < 4 + LAND_GRID_SIZE * LAND_GRID_SIZE {continue}

		base_offset := get_f32le(data, 0)
		row_base := base_offset
		for y in 0..<LAND_GRID_SIZE {
			row_base += f32(i8(data[4 + y * LAND_GRID_SIZE]))
			h := row_base
			heights[y * LAND_GRID_SIZE] = h * 8.0
			for x in 1..<LAND_GRID_SIZE {
				h += f32(i8(data[4 + y * LAND_GRID_SIZE + x]))
				heights[y * LAND_GRID_SIZE + x] = h * 8.0
			}
		}
		return true
	}
	return false
}

// Extracts attached Papyrus script names from a record's VMAD subrecord (FO4 v6 format).
esm_extract_vmad_scripts :: proc(
	store: ^Form_Store,
	rec: Form_Record,
	out: ^[dynamic]string,
	scratch: ^[dynamic]u8,
	allocator := context.temp_allocator,
) -> int {
	payload, ok := esm_record_payload(store, rec, scratch)
	if !ok {return 0}

	cur := subrecord_cursor(payload)
	found := 0
	for {
		tag, data, sok := subrecord_next(&cur)
		if !sok {break}
		if tag != TAG_VMAD || len(data) < 6 {continue}

		// VMAD header: version (u16), object_format (u16), script_count (u16)
		script_count, _ := endian.get_u16(data[4:6], .Little)
		pos := 6
		for _ in 0..<int(script_count) {
			if pos + 2 > len(data) {break}
			slen, _ := endian.get_u16(data[pos:pos+2], .Little)
			pos += 2
			if slen == 0 || pos + int(slen) > len(data) {break}
			sname := strings.clone(string(data[pos:pos+int(slen)]), allocator)
			append(out, sname)
			found += 1
			pos += int(slen)
			// Skip status byte + property count; stop safely if complex properties follow.
			if pos + 3 > len(data) {break}
			prop_count, _ := endian.get_u16(data[pos+1:pos+3], .Little)
			pos += 3
			if prop_count > 0 {break}
		}
		break
	}
	return found
}
