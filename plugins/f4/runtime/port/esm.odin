package f4_port

import "base:runtime"
import "core:encoding/endian"
import "core:os"
import "core:strings"

ESM_MAX_GRUP_DEPTH :: 16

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
TAG_ARMA :: FourCC{'A', 'R', 'M', 'A'}
TAG_NPC  :: FourCC{'N', 'P', 'C', '_'}
TAG_QUST :: FourCC{'Q', 'U', 'S', 'T'}
TAG_CONT :: FourCC{'C', 'O', 'N', 'T'}
TAG_DOOR :: FourCC{'D', 'O', 'O', 'R'}
TAG_ACTI :: FourCC{'A', 'C', 'T', 'I'}
TAG_MISC :: FourCC{'M', 'I', 'S', 'C'}
TAG_ALCH :: FourCC{'A', 'L', 'C', 'H'}
TAG_AMMO :: FourCC{'A', 'M', 'M', 'O'}
TAG_LVLI :: FourCC{'L', 'V', 'L', 'I'}
TAG_PERK :: FourCC{'P', 'E', 'R', 'K'}
TAG_MGEF :: FourCC{'M', 'G', 'E', 'F'}
TAG_CNTO :: FourCC{'C', 'N', 'T', 'O'}
TAG_EFID :: FourCC{'E', 'F', 'I', 'D'}
TAG_EFIT :: FourCC{'E', 'F', 'I', 'T'}
TAG_ENIT :: FourCC{'E', 'N', 'I', 'T'}
TAG_LVLO :: FourCC{'L', 'V', 'L', 'O'}
TAG_LVLF :: FourCC{'L', 'V', 'L', 'F'}
TAG_EPFD :: FourCC{'E', 'P', 'F', 'D'}
TAG_KYWD :: FourCC{'K', 'Y', 'W', 'D'}
TAG_LIGH :: FourCC{'L', 'I', 'G', 'H'}
TAG_MSTT :: FourCC{'M', 'S', 'T', 'T'}
TAG_FURN :: FourCC{'F', 'U', 'R', 'N'}
TAG_TREE :: FourCC{'T', 'R', 'E', 'E'}
TAG_VMAD :: FourCC{'V', 'M', 'A', 'D'}
TAG_EDID :: FourCC{'E', 'D', 'I', 'D'}
TAG_FULL :: FourCC{'F', 'U', 'L', 'L'}
TAG_MODL :: FourCC{'M', 'O', 'D', 'L'}
TAG_MOD2 :: FourCC{'M', 'O', 'D', '2'}
TAG_MOD3 :: FourCC{'M', 'O', 'D', '3'}
TAG_NAME :: FourCC{'N', 'A', 'M', 'E'}
TAG_XSCL :: FourCC{'X', 'S', 'C', 'L'}
TAG_XESP :: FourCC{'X', 'E', 'S', 'P'}
TAG_DATA :: FourCC{'D', 'A', 'T', 'A'}
TAG_XCLC :: FourCC{'X', 'C', 'L', 'C'}
TAG_XCLL :: FourCC{'X', 'C', 'L', 'L'}
TAG_XCLW :: FourCC{'X', 'C', 'L', 'W'}
TAG_LTMP :: FourCC{'L', 'T', 'M', 'P'}
TAG_XMSP :: FourCC{'X', 'M', 'S', 'P'}
TAG_XPRM :: FourCC{'X', 'P', 'R', 'M'}
TAG_XTEL :: FourCC{'X', 'T', 'E', 'L'}
TAG_DNAM :: FourCC{'D', 'N', 'A', 'M'}
TAG_WATR :: FourCC{'W', 'A', 'T', 'R'}
TAG_VHGT :: FourCC{'V', 'H', 'G', 'T'}
TAG_VNML :: FourCC{'V', 'N', 'M', 'L'}
TAG_VCLR :: FourCC{'V', 'C', 'L', 'R'}
TAG_BTXT :: FourCC{'B', 'T', 'X', 'T'}
TAG_ATXT :: FourCC{'A', 'T', 'X', 'T'}
TAG_VTXT :: FourCC{'V', 'T', 'X', 'T'}
TAG_NAVM :: FourCC{'N', 'A', 'V', 'M'}
TAG_NVNM :: FourCC{'N', 'V', 'N', 'M'}
TAG_WTHR :: FourCC{'W', 'T', 'H', 'R'}
TAG_NAM0 :: FourCC{'N', 'A', 'M', '0'}
TAG_FNAM :: FourCC{'F', 'N', 'A', 'M'}
TAG_MSWP :: FourCC{'M', 'S', 'W', 'P'}
TAG_BNAM :: FourCC{'B', 'N', 'A', 'M'}
TAG_SNAM :: FourCC{'S', 'N', 'A', 'M'}
TAG_OMOD :: FourCC{'O', 'M', 'O', 'D'}
TAG_SCOL :: FourCC{'S', 'C', 'O', 'L'}
TAG_ONAM :: FourCC{'O', 'N', 'A', 'M'}
TAG_LTEX :: FourCC{'L', 'T', 'E', 'X'}
TAG_TXST :: FourCC{'T', 'X', 'S', 'T'}
TAG_TNAM :: FourCC{'T', 'N', 'A', 'M'}
TAG_TX00 :: FourCC{'T', 'X', '0', '0'}
TAG_TX01 :: FourCC{'T', 'X', '0', '1'}
TAG_TX07 :: FourCC{'T', 'X', '0', '7'}
TAG_PROJ :: FourCC{'P', 'R', 'O', 'J'}
TAG_EXPL :: FourCC{'E', 'X', 'P', 'L'}
TAG_FACT :: FourCC{'F', 'A', 'C', 'T'}
TAG_OTFT :: FourCC{'O', 'T', 'F', 'T'}
TAG_PACK :: FourCC{'P', 'A', 'C', 'K'}
TAG_SNDR :: FourCC{'S', 'N', 'D', 'R'}
TAG_SOUN :: FourCC{'S', 'O', 'U', 'N'}
TAG_RACE :: FourCC{'R', 'A', 'C', 'E'}
TAG_ACBS :: FourCC{'A', 'C', 'B', 'S'}
TAG_AIDT :: FourCC{'A', 'I', 'D', 'T'}
TAG_DOFT :: FourCC{'D', 'O', 'F', 'T'}
TAG_PKID :: FourCC{'P', 'K', 'I', 'D'}
TAG_RNAM :: FourCC{'R', 'N', 'A', 'M'}
TAG_INAM :: FourCC{'I', 'N', 'A', 'M'}
TAG_XNAM :: FourCC{'X', 'N', 'A', 'M'}
TAG_CRDT :: FourCC{'C', 'R', 'D', 'T'}
TAG_ANAM :: FourCC{'A', 'N', 'A', 'M'}
TAG_TERM :: FourCC{'T', 'E', 'R', 'M'}
TAG_XLOC :: FourCC{'X', 'L', 'O', 'C'}
TAG_ITXT :: FourCC{'I', 'T', 'X', 'T'}
TAG_UNAM :: FourCC{'U', 'N', 'A', 'M'}
TAG_WNAM :: FourCC{'W', 'N', 'A', 'M'}

RECORD_FLAG_ESM        :: u32(0x0000_0001)
RECORD_FLAG_ESL        :: u32(0x0000_0200)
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
	model_path:   string, // MODL subrecord if present (or ARMA MOD2 male model)
	female_model: string, // ARMA MOD3 female model if present
	arma_ids:     [3]u32, // up to 3 ARMA FormIDs referenced by ARMO MODL
	light_radius: f32,    // LIGH DATA radius (FO4 units)
	light_color:  [3]f32, // LIGH DATA RGB [0..1]
	light_fade:   f32,    // LIGH DATA fade intensity multiplier
	file_offset:  u64,    // offset of record payload inside raw ESM buffer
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
	form_id:          u32,
	base_id:          u32,
	cell_id:          u32,
	world_id:         u32,
	pos:              [3]f32,
	rot:              [3]f32,
	scale:            f32,
	flags:            u32,
	enable_parent:    u32,
	enable_opposite:  bool,
	material_swap_id: u32,
	is_actor:         bool,
	has_xtel:         bool,
	xtel_door_id:     u32,
	xtel_pos:         [3]f32,
	xtel_rot:         [3]f32,
	lock_level:       u8, // XLOC lock level (0=unlocked, 25=Novice, 50=Advanced, 75=Expert, 100=Master)
	lock_key_id:      u32,
}

Land_Info :: struct {
	form_id:     u32,
	cell_id:     u32,
	world_id:    u32,
	record_idx:  u32,
}

Navm_Info :: struct {
	form_id:     u32,
	cell_id:     u32,
	world_id:    u32,
	record_idx:  u32,
}

Cell_Grup_Span :: struct {
	start:    int,
	end:      int,
	world_id: u32,
	cell_id:  u32,
}

Form_Store :: struct {
	raw:                []u8, // entire ESM/ESP/ESL file buffer (read-only)
	localized:          bool, // TES4 localized strings flag (0x80)
	is_light_plugin:    bool, // TES4 ESL flag (0x200)
	lazy_cells:         bool, // defer parsing CELL child GRUPs until materialized
	allocator:          runtime.Allocator,
	records:            [dynamic]Form_Record,
	by_id:              map[u32]u32,    // form_id -> index in records
	by_edid:            map[string]u32, // lowercase EDID -> form_id
	cells:              [dynamic]Cell_Info,
	cell_by_id:         map[u32]u32,    // cell form_id -> index in cells
	cell_grups:         map[u32][dynamic]Cell_Grup_Span,
	materialized_cells: map[u32]bool,
	refs:               [dynamic]Ref_Info,
	lands:              [dynamic]Land_Info,
	navms:              [dynamic]Navm_Info,
	world_water_height: map[u32]f32, // world_id -> default water Z (FO4 units)
	kind_counts:        map[FourCC]u32,
	// Owns copies of strings that came from compressed records.
	owned_strings:      [dynamic]string,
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
	if !zlib_decompress_into_dyn(scratch, raw_slice[4:], unpacked) {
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
	depth: int,
	defer_cell_children: bool,
	scratch: ^[dynamic]u8,
	allocator := context.allocator,
) {
	if depth > ESM_MAX_GRUP_DEPTH {return}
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

			if defer_cell_children && (grup_type == 6 || grup_type == 8 || grup_type == 9) && child_cell != 0 {
				spans := &store.cell_grups[child_cell]
				if spans == nil {
					store.cell_grups[child_cell] = make([dynamic]Cell_Grup_Span, 0, 2, allocator)
					spans = &store.cell_grups[child_cell]
				}
				append(spans, Cell_Grup_Span{
					start    = pos + 24,
					end      = pos + grup_size,
					world_id = child_world,
					cell_id  = child_cell,
				})
				pos += grup_size
				continue
			}

			parse_group_range(store, pos + 24, pos + grup_size, child_world, child_cell, depth + 1, defer_cell_children, scratch, allocator)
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
			store.is_light_plugin = (flags & RECORD_FLAG_ESL) != 0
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
			file_offset  = u64(payload_off),
			data_size    = u32(data_size),
		}

		compressed := (flags & RECORD_FLAG_COMPRESSED) != 0
		// Scan all record types (except LAND/NAVM which are decoded on-demand via dedicated decoders)
		need_scan := tag != TAG_LAND && tag != TAG_NAVM

		if need_scan {
			payload, pok := esm_record_payload(store, rec, scratch)
			if pok {
				cur := subrecord_cursor(payload)
				cell_grid_x, cell_grid_y: i32
				cell_flags: u16
				ref_base: u32
				ref_pos, ref_rot: [3]f32
				ref_scale := f32(1.0)
				ref_enable_parent := u32(0)
				ref_enable_opposite := false
				ref_mat_swap := u32(0)
				ref_has_xtel := false
				ref_xtel_door := u32(0)
				ref_xtel_pos, ref_xtel_rot: [3]f32
				ref_lock_level := u8(0)
				ref_lock_key := u32(0)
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
						if tag == TAG_ARMO && len(sdata) == 4 {
							for &slot in rec.arma_ids {
								if slot == 0 {
									slot = get_u32le(sdata, 0)
									break
								}
							}
						} else if tag != TAG_ARMA {
							rec.model_path = intern_record_string(store, cstr_slice(sdata), compressed, allocator)
						}
					case TAG_MOD2:
						if tag == TAG_ARMA {
							rec.model_path = intern_record_string(store, cstr_slice(sdata), compressed, allocator)
						}
					case TAG_MOD3:
						if tag == TAG_ARMA {
							rec.female_model = intern_record_string(store, cstr_slice(sdata), compressed, allocator)
						}
					case TAG_NAME:
						if len(sdata) >= 4 {ref_base = get_u32le(sdata, 0)}
					case TAG_XSCL:
						if len(sdata) >= 4 {ref_scale = get_f32le(sdata, 0)}
					case TAG_XESP:
						if len(sdata) >= 8 {
							ref_enable_parent = get_u32le(sdata, 0)
							ref_enable_opposite = (get_u32le(sdata, 4) & 0x01) != 0
						}
					case TAG_XMSP:
						if len(sdata) >= 4 {ref_mat_swap = get_u32le(sdata, 0)}
					case TAG_XTEL:
						if tag == TAG_REFR && len(sdata) >= 28 {
							ref_xtel_door = get_u32le(sdata, 0)
							ref_xtel_pos = {get_f32le(sdata, 4), get_f32le(sdata, 8), get_f32le(sdata, 12)}
							ref_xtel_rot = {get_f32le(sdata, 16), get_f32le(sdata, 20), get_f32le(sdata, 24)}
							ref_has_xtel = ref_xtel_door != 0
						}
					case TAG_XLOC:
						if tag == TAG_REFR && len(sdata) >= 8 {
							ref_lock_level = sdata[0]
							ref_lock_key = get_u32le(sdata, 4)
						}
					case TAG_DNAM:
						if tag == TAG_WRLD && len(sdata) >= 8 {
							store.world_water_height[form_id] = get_f32le(sdata, 4)
						}
					case TAG_DATA:
						if (tag == TAG_REFR || tag == TAG_ACHR) && len(sdata) >= 24 {
							ref_pos = {get_f32le(sdata, 0), get_f32le(sdata, 4), get_f32le(sdata, 8)}
							ref_rot = {get_f32le(sdata, 12), get_f32le(sdata, 16), get_f32le(sdata, 20)}
							has_data = true
						} else if tag == TAG_CELL && len(sdata) >= 2 {
							v, _ := endian.get_u16(sdata[0:2], .Little)
							cell_flags = v
						} else if tag == TAG_LIGH && len(sdata) >= 12 {
							rec.light_radius = f32(get_u32le(sdata, 4))
							rec.light_color = {f32(sdata[8]) / 255.0, f32(sdata[9]) / 255.0, f32(sdata[10]) / 255.0}
							rec.light_fade = len(sdata) >= 48 ? get_f32le(sdata, 44) : 1.0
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
						form_id          = form_id,
						base_id          = ref_base,
						cell_id          = cur_cell,
						world_id         = cur_world,
						pos              = ref_pos,
						rot              = ref_rot,
						scale            = ref_scale,
						flags            = flags,
						enable_parent    = ref_enable_parent,
						enable_opposite  = ref_enable_opposite,
						material_swap_id = ref_mat_swap,
						is_actor         = tag == TAG_ACHR,
						has_xtel         = ref_has_xtel,
						xtel_door_id     = ref_xtel_door,
						xtel_pos         = ref_xtel_pos,
						xtel_rot         = ref_xtel_rot,
						lock_level       = ref_lock_level,
						lock_key_id      = ref_lock_key,
					})
					if cidx, cok := store.cell_by_id[cur_cell]; cok {
						store.cells[cidx].ref_count += 1
					}
				}
			}
		}

		rec_idx := u32(len(store.records))
		append(&store.records, rec)
		store.by_id[form_id] = rec_idx
		if rec.edid != "" {
			low := ascii_to_lower(rec.edid, allocator)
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
		} else if tag == TAG_NAVM {
			append(&store.navms, Navm_Info{
				form_id    = form_id,
				cell_id    = cur_cell,
				world_id   = cur_world,
				record_idx = rec_idx,
			})
		}

		pos = next_pos
	}
}

// Materializes deferred CELL child GRUPs (REFR/ACHR/LAND) for a single cell on demand.
esm_materialize_cell :: proc(store: ^Form_Store, cell_id: u32) {
	if !store.lazy_cells || cell_id == 0 {return}
	if store.materialized_cells[cell_id] {return}
	store.materialized_cells[cell_id] = true

	spans, has := store.cell_grups[cell_id]
	if !has || len(spans) == 0 {return}

	alloc := store.allocator
	if alloc.procedure == nil {alloc = context.allocator}
	scratch := make([dynamic]u8, 0, 65536, context.temp_allocator)
	defer delete(scratch)
	for sp in spans {
		parse_group_range(store, sp.start, sp.end, sp.world_id, sp.cell_id, 1, false, &scratch, alloc)
	}
}

// Loads and indexes an ESM4 file (e.g. Data/Fallout4.esm) from disk in read-only mode.
esm_load_file :: proc(path: string, allocator := context.allocator, lazy_cells := false) -> (store: Form_Store, ok: bool) {
	raw, err := os.read_entire_file_from_path(path, allocator)
	if err != nil {return {}, false}
	return esm_load_buffer(raw, allocator, lazy_cells)
}

// Parses an ESM4 buffer (taking ownership of `raw`).
esm_load_buffer :: proc(raw: []u8, allocator := context.allocator, lazy_cells := false) -> (store: Form_Store, ok: bool) {
	if len(raw) < 24 || string(raw[0:4]) != "TES4" {
		delete(raw, allocator)
		return {}, false
	}

	store.raw = raw
	store.lazy_cells = lazy_cells
	store.allocator = allocator
	rec_cap := lazy_cells ? 262144 : 524288
	ref_cap := lazy_cells ? 4096 : 262144
	store.records = make([dynamic]Form_Record, 0, rec_cap, allocator)
	store.by_id = make(map[u32]u32, rec_cap, allocator)
	store.by_edid = make(map[string]u32, 65536, allocator)
	store.cells = make([dynamic]Cell_Info, 0, 32768, allocator)
	store.cell_by_id = make(map[u32]u32, 32768, allocator)
	store.cell_grups = make(map[u32][dynamic]Cell_Grup_Span, lazy_cells ? 32768 : 16, allocator)
	store.materialized_cells = make(map[u32]bool, 64, allocator)
	store.refs = make([dynamic]Ref_Info, 0, ref_cap, allocator)
	store.lands = make([dynamic]Land_Info, 0, 1024, allocator)
	store.navms = make([dynamic]Navm_Info, 0, 1024, allocator)
	store.world_water_height = make(map[u32]f32, 64, allocator)
	store.kind_counts = make(map[FourCC]u32, 128, allocator)
	store.owned_strings = make([dynamic]string, 0, 65536, allocator)

	scratch := make([dynamic]u8, 0, 65536, context.temp_allocator)
	defer delete(scratch)

	parse_group_range(&store, 0, len(raw), 0, 0, 0, lazy_cells, &scratch, allocator)
	return store, true
}

esm_destroy :: proc(store: ^Form_Store) {
	alloc := store.allocator
	if alloc.procedure == nil {alloc = context.allocator}
	delete(store.raw, alloc)
	delete(store.records)
	delete(store.by_id)
	delete(store.by_edid)
	delete(store.cells)
	delete(store.cell_by_id)
	for _, spans in store.cell_grups {delete(spans)}
	delete(store.cell_grups)
	delete(store.materialized_cells)
	delete(store.refs)
	delete(store.lands)
	delete(store.navms)
	delete(store.world_water_height)
	delete(store.kind_counts)
	for s in store.owned_strings {delete(s, alloc)}
	delete(store.owned_strings)
	store^ = {}
}

esm_find_by_id :: proc(store: ^Form_Store, form_id: u32) -> (Form_Record, bool) {
	idx, ok := store.by_id[form_id]
	if !ok {return {}, false}
	return store.records[idx], true
}

esm_find_by_edid :: proc(store: ^Form_Store, edid: string) -> (Form_Record, bool) {
	low := ascii_to_lower(edid, context.temp_allocator)
	fid, ok := store.by_edid[low]
	if !ok {return {}, false}
	return esm_find_by_id(store, fid)
}

@(private="file")
scan_grup_headers_for_form :: proc(raw: []u8, start, end: int, target_id: u32, depth: int) -> bool {
	if depth > ESM_MAX_GRUP_DEPTH {return false}
	pos := start
	for pos + 24 <= end {
		tag: FourCC
		copy(tag[:], raw[pos:pos+4])
		if tag == TAG_GRUP {
			gsz := int(get_u32le(raw, pos + 4))
			if gsz < 24 || pos + gsz > end {break}
			if scan_grup_headers_for_form(raw, pos + 24, pos + gsz, target_id, depth + 1) {
				return true
			}
			pos += gsz
			continue
		}
		dsz := int(get_u32le(raw, pos + 4))
		fid := get_u32le(raw, pos + 12)
		if fid == target_id {return true}
		next_pos := pos + 24 + dsz
		if next_pos > end {break}
		pos = next_pos
	}
	return false
}

// Resolves which CELL (and WRLD) owns a given REFR/ACHR FormID, even if that cell is still lazy/unmaterialized.
esm_find_ref_cell :: proc(store: ^Form_Store, ref_id: u32) -> (cell_id: u32, world_id: u32, ok: bool) {
	if ref_id == 0 {return 0, 0, false}
	if rec, rok := esm_find_by_id(store, ref_id); rok && rec.parent_cell != 0 {
		return rec.parent_cell, rec.parent_world, true
	}
	for cid, spans in store.cell_grups {
		if store.materialized_cells[cid] {continue}
		for sp in spans {
			if scan_grup_headers_for_form(store.raw, sp.start, sp.end, ref_id, 0) {
				return sp.cell_id, sp.world_id, true
			}
		}
	}
	return 0, 0, false
}

// Returns effective water height (in FO4 units) for a CELL (using XCLW or parent WRLD DNAM default).
esm_get_cell_water_height :: proc(store: ^Form_Store, cell_id: u32, scratch: ^[dynamic]u8) -> (water_z: f32, has_water: bool) {
	cidx, cok := store.cell_by_id[cell_id]
	if !cok {return 0, false}
	cell := store.cells[cidx]
	if rec, rok := esm_find_by_id(store, cell_id); rok {
		if cl, clok := esm_decode_cell_lighting(store, rec, scratch); clok && cl.has_water {
			// Sentinel > 1e20 (e.g. 2147483648.0 / FLT_MAX) means "inherit world default / no custom water"
			if abs(cl.water_height) < 1_000_000.0 {
				return cl.water_height, true
			}
		}
	}
	if !cell.is_interior {
		if wz, wok := store.world_water_height[cell.world_id]; wok && abs(wz) < 1_000_000.0 {
			return wz, true
		}
		return 0.0, true
	}
	return 0, false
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

// ============================================================================
// Full Subrecord, Graphics, Terrain, NavMesh, Weather, MSWP, OMOD & SCOL Decoders
// ============================================================================

Subrecord_View :: struct {
	tag:  FourCC,
	data: []u8,
}

// Parses 100% of subrecords of any ESM/ESP/ESL record into a slice of Subrecord_View.
esm_parse_all_subrecords :: proc(
	store: ^Form_Store,
	rec: Form_Record,
	scratch: ^[dynamic]u8,
	allocator := context.temp_allocator,
) -> (subs: []Subrecord_View, ok: bool) {
	payload := esm_record_payload(store, rec, scratch) or_return
	out := make([dynamic]Subrecord_View, 0, 16, allocator)
	cur := subrecord_cursor(payload)
	for {
		tag, sdata, sok := subrecord_next(&cur)
		if !sok {break}
		append(&out, Subrecord_View{tag = tag, data = sdata})
	}
	return out[:], true
}

Land_Alpha_Layer :: struct {
	texture_id: u32,
	quadrant:   u8,
	layer:      u16,
	opacity:    [LAND_GRID_SIZE * LAND_GRID_SIZE]f32,
}

Land_Full_Data :: struct {
	heights:       [LAND_GRID_SIZE * LAND_GRID_SIZE]f32,
	normals:       [LAND_GRID_SIZE * LAND_GRID_SIZE][3]f32,
	colors:        [LAND_GRID_SIZE * LAND_GRID_SIZE][3]u8,
	base_textures: [4]u32, // per quadrant 0..3
	has_heights:   bool,
	has_normals:   bool,
	has_colors:    bool,
	alpha_layers:  []Land_Alpha_Layer,
}

land_full_destroy :: proc(l: ^Land_Full_Data, allocator := context.allocator) {
	delete(l.alpha_layers, allocator)
	l^ = {}
}

// Decodes all LAND subrecords: VHGT heights, VNML normals, VCLR vertex colors, BTXT/ATXT/VTXT texture splatting.
esm_decode_land_full :: proc(
	store: ^Form_Store,
	land: Land_Info,
	scratch: ^[dynamic]u8,
	allocator := context.allocator,
) -> (out: Land_Full_Data, ok: bool) {
	if int(land.record_idx) >= len(store.records) {return {}, false}
	rec := store.records[land.record_idx]
	payload := esm_record_payload(store, rec, scratch) or_return

	layers := make([dynamic]Land_Alpha_Layer, 0, 8, allocator)
	cur := subrecord_cursor(payload)
	for {
		tag, sdata, sok := subrecord_next(&cur)
		if !sok {break}
		switch tag {
		case TAG_VHGT:
			if len(sdata) >= 4 + LAND_GRID_SIZE * LAND_GRID_SIZE {
				base_offset := get_f32le(sdata, 0)
				row_base := base_offset
				for y in 0 ..< LAND_GRID_SIZE {
					row_base += f32(i8(sdata[4 + y * LAND_GRID_SIZE]))
					h := row_base
					out.heights[y * LAND_GRID_SIZE] = h * 8.0
					for x in 1 ..< LAND_GRID_SIZE {
						h += f32(i8(sdata[4 + y * LAND_GRID_SIZE + x]))
						out.heights[y * LAND_GRID_SIZE + x] = h * 8.0
					}
				}
				out.has_heights = true
			}
		case TAG_VNML:
			if len(sdata) >= LAND_GRID_SIZE * LAND_GRID_SIZE * 3 {
				for i in 0 ..< LAND_GRID_SIZE * LAND_GRID_SIZE {
					out.normals[i] = {
						f32(i8(sdata[i*3 + 0])) / 127.0,
						f32(i8(sdata[i*3 + 1])) / 127.0,
						f32(i8(sdata[i*3 + 2])) / 127.0,
					}
				}
				out.has_normals = true
			}
		case TAG_VCLR:
			if len(sdata) >= LAND_GRID_SIZE * LAND_GRID_SIZE * 3 {
				for i in 0 ..< LAND_GRID_SIZE * LAND_GRID_SIZE {
					out.colors[i] = {sdata[i*3 + 0], sdata[i*3 + 1], sdata[i*3 + 2]}
				}
				out.has_colors = true
			}
		case TAG_BTXT:
			if len(sdata) >= 8 {
				tid := get_u32le(sdata, 0)
				quad := sdata[4]
				if quad < 4 {out.base_textures[quad] = tid}
			}
		case TAG_ATXT:
			if len(sdata) >= 8 {
				tid := get_u32le(sdata, 0)
				quad := sdata[4]
				layer_idx, _ := endian.get_u16(sdata[6:8], .Little)
				append(&layers, Land_Alpha_Layer{texture_id = tid, quadrant = quad, layer = layer_idx})
			}
		case TAG_VTXT:
			if len(layers) > 0 {
				cur_layer := &layers[len(layers)-1]
				n := len(sdata) / 8
				for i in 0 ..< n {
					pt_idx, _ := endian.get_u16(sdata[i*8 : i*8+2], .Little)
					op := get_f32le(sdata, i*8 + 4)
					if int(pt_idx) < LAND_GRID_SIZE * LAND_GRID_SIZE {
						cur_layer.opacity[pt_idx] = op
					}
				}
			}
		}
	}
	out.alpha_layers = layers[:]
	return out, out.has_heights || out.has_normals || out.has_colors
}

Land_Tex_Paths :: struct {
	diffuse: string,
	normal:  string,
	smooth:  string,
}

// Resolves a LAND BTXT/ATXT LTEX FormID -> TNAM (TXST FormID) -> TX00/TX01/TX07 DDS paths.
esm_resolve_ltex_textures :: proc(
	store: ^Form_Store,
	ltex_id: u32,
	scratch: ^[dynamic]u8,
	allocator := context.allocator,
) -> (out: Land_Tex_Paths, ok: bool) {
	if ltex_id == 0 {return {}, false}
	lrec, lok := esm_find_by_id(store, ltex_id)
	if !lok || lrec.kind != TAG_LTEX {return {}, false}
	lpayload := esm_record_payload(store, lrec, scratch) or_return

	txst_id := u32(0)
	lcur := subrecord_cursor(lpayload)
	for {
		tag, sdata, sok := subrecord_next(&lcur)
		if !sok {break}
		if tag == TAG_TNAM && len(sdata) >= 4 {
			txst_id = get_u32le(sdata, 0)
			break
		}
	}
	if txst_id == 0 {return {}, false}

	trec, tok := esm_find_by_id(store, txst_id)
	if !tok || trec.kind != TAG_TXST {return {}, false}
	tpayload := esm_record_payload(store, trec, scratch) or_return

	fix_tex :: proc(raw: []u8, alloc: runtime.Allocator) -> string {
		s := cstr_slice(raw)
		if s == "" {return ""}
		norm := normalize_path(s, alloc)
		if !strings.has_prefix(norm, "textures/") {
			pref := strings.concatenate({"textures/", norm}, alloc)
			delete(norm, alloc)
			return pref
		}
		return norm
	}

	tcur := subrecord_cursor(tpayload)
	for {
		tag, sdata, sok := subrecord_next(&tcur)
		if !sok {break}
		switch tag {
		case TAG_TX00:
			if out.diffuse == "" {out.diffuse = fix_tex(sdata, allocator)}
		case TAG_TX01:
			if out.normal == "" {out.normal = fix_tex(sdata, allocator)}
		case TAG_TX07:
			if out.smooth == "" {out.smooth = fix_tex(sdata, allocator)}
		}
	}
	return out, out.diffuse != ""
}

NavMesh_Tri :: struct {
	v:     [3]u16,
	edges: [3]i16,
	flags: u16,
}

NavMesh_Data :: struct {
	version:    u32,
	world_id:   u32,
	cell_id:    u32,
	vertices:   [][3]f32,
	triangles:  []NavMesh_Tri,
}

navmesh_destroy :: proc(nm: ^NavMesh_Data, allocator := context.allocator) {
	delete(nm.vertices, allocator)
	delete(nm.triangles, allocator)
	nm^ = {}
}

// Decodes a Fallout 4 NAVM record's NVNM subrecord (navigation mesh vertices and triangles).
esm_decode_navm :: proc(
	store: ^Form_Store,
	rec: Form_Record,
	scratch: ^[dynamic]u8,
	allocator := context.allocator,
) -> (nm: NavMesh_Data, ok: bool) {
	if rec.kind != TAG_NAVM {return {}, false}
	payload := esm_record_payload(store, rec, scratch) or_return
	cur := subrecord_cursor(payload)
	for {
		tag, sdata, sok := subrecord_next(&cur)
		if !sok {break}
		if tag != TAG_NVNM || len(sdata) < 20 {continue}

		nm.version = get_u32le(sdata, 0)
		// Skip magic (u32), parent worldspace (u32), parent cell/grid (u32)
		nm.world_id = get_u32le(sdata, 8)
		nm.cell_id = get_u32le(sdata, 12)
		pos := 16
		if pos + 4 > len(sdata) {return {}, false}
		num_verts := int(get_u32le(sdata, pos)); pos += 4
		if num_verts < 0 || num_verts > 65535 || pos + num_verts * 12 > len(sdata) {return {}, false}
		nm.vertices = make([][3]f32, num_verts, allocator)
		for i in 0 ..< num_verts {
			nm.vertices[i] = {get_f32le(sdata, pos), get_f32le(sdata, pos + 4), get_f32le(sdata, pos + 8)}
			pos += 12
		}
		if pos + 4 <= len(sdata) {
			num_tris := int(get_u32le(sdata, pos)); pos += 4
			if num_tris >= 0 && num_tris <= 131072 && pos + num_tris * 16 <= len(sdata) {
				nm.triangles = make([]NavMesh_Tri, num_tris, allocator)
				for i in 0 ..< num_tris {
					v0, _ := endian.get_u16(sdata[pos+0:pos+2], .Little)
					v1, _ := endian.get_u16(sdata[pos+2:pos+4], .Little)
					v2, _ := endian.get_u16(sdata[pos+4:pos+6], .Little)
					e0, _ := endian.get_i16(sdata[pos+6:pos+8], .Little)
					e1, _ := endian.get_i16(sdata[pos+8:pos+10], .Little)
					e2, _ := endian.get_i16(sdata[pos+10:pos+12], .Little)
					fl, _ := endian.get_u16(sdata[pos+12:pos+14], .Little)
					nm.triangles[i] = NavMesh_Tri{v = {v0, v1, v2}, edges = {e0, e1, e2}, flags = fl}
					pos += 16
				}
			}
		}
		return nm, true
	}
	return {}, false
}

Weather_Data :: struct {
	sky_upper:   [4][3]f32, // 0=Sunrise, 1=Day, 2=Sunset, 3=Night
	fog_near:    [4][3]f32,
	sun_color:   [4][3]f32,
	ambient:     [4][3]f32,
	fog_day_near:   f32,
	fog_day_far:    f32,
	fog_night_near: f32,
	fog_night_far:  f32,
	wind_speed:     u8,
}

// Decodes a WTHR record's NAM0 color table and FNAM fog distances.
esm_decode_wthr :: proc(store: ^Form_Store, rec: Form_Record, scratch: ^[dynamic]u8) -> (w: Weather_Data, ok: bool) {
	if rec.kind != TAG_WTHR {return {}, false}
	payload := esm_record_payload(store, rec, scratch) or_return
	cur := subrecord_cursor(payload)
	found := false
	for {
		tag, sdata, sok := subrecord_next(&cur)
		if !sok {break}
		switch tag {
		case TAG_NAM0:
			// Each component has 8 x RGBA (32 bytes) in FO4 (or 4 x RGBA = 16 bytes)
			stride := len(sdata) >= 17 * 32 ? 32 : 16
			read_rgba :: proc(b: []u8, comp, tod, st: int) -> [3]f32 {
				o := comp * st + tod * 4
				if o + 3 > len(b) {return {0.5, 0.5, 0.5}}
				return {f32(b[o])/255.0, f32(b[o+1])/255.0, f32(b[o+2])/255.0}
			}
			for tod in 0 ..< 4 {
				w.sky_upper[tod] = read_rgba(sdata, 0, tod, stride)
				w.fog_near[tod] = read_rgba(sdata, 1, tod, stride)
				w.ambient[tod] = read_rgba(sdata, 3, tod, stride)
				w.sun_color[tod] = read_rgba(sdata, 5, tod, stride)
			}
			found = true
		case TAG_FNAM:
			if len(sdata) >= 16 {
				w.fog_day_near = get_f32le(sdata, 0)
				w.fog_day_far = get_f32le(sdata, 4)
				w.fog_night_near = get_f32le(sdata, 8)
				w.fog_night_far = get_f32le(sdata, 12)
				found = true
			}
		case TAG_DATA:
			if len(sdata) >= 1 {w.wind_speed = sdata[0]; found = true}
		}
	}
	return w, found
}

Material_Swap_Entry :: struct {
	original_path:    string,
	replacement_path: string,
}

// Decodes a MSWP record's BNAM -> SNAM material swap pairs.
esm_decode_mswp :: proc(
	store: ^Form_Store,
	rec: Form_Record,
	scratch: ^[dynamic]u8,
	allocator := context.allocator,
) -> (entries: []Material_Swap_Entry, ok: bool) {
	if rec.kind != TAG_MSWP {return nil, false}
	payload := esm_record_payload(store, rec, scratch) or_return
	out := make([dynamic]Material_Swap_Entry, 0, 4, allocator)
	cur := subrecord_cursor(payload)
	cur_orig := ""
	for {
		tag, sdata, sok := subrecord_next(&cur)
		if !sok {break}
		if tag == TAG_BNAM {
			cur_orig = cstr_slice(sdata)
		} else if tag == TAG_SNAM && cur_orig != "" {
			append(&out, Material_Swap_Entry{
				original_path    = normalize_material_path(cur_orig, allocator),
				replacement_path = normalize_material_path(cstr_slice(sdata), allocator),
			})
			cur_orig = ""
		}
	}
	return out[:], len(out) > 0
}

SCOL_Part :: struct {
	static_id: u32,
	pos:       [3]f32,
	rot:       [3]f32,
	scale:     f32,
}

// Decodes a SCOL (Static Collection) record's ONAM + DATA part placements.
esm_decode_scol :: proc(
	store: ^Form_Store,
	rec: Form_Record,
	scratch: ^[dynamic]u8,
	allocator := context.allocator,
) -> (parts: []SCOL_Part, ok: bool) {
	if rec.kind != TAG_SCOL {return nil, false}
	payload := esm_record_payload(store, rec, scratch) or_return
	out := make([dynamic]SCOL_Part, 0, 16, allocator)
	cur := subrecord_cursor(payload)
	cur_stat: u32 = 0
	for {
		tag, sdata, sok := subrecord_next(&cur)
		if !sok {break}
		if tag == TAG_ONAM && len(sdata) >= 4 {
			cur_stat = get_u32le(sdata, 0)
		} else if tag == TAG_DATA && cur_stat != 0 {
			n := len(sdata) / 28
			for i in 0 ..< n {
				o := i * 28
				append(&out, SCOL_Part{
					static_id = cur_stat,
					pos       = {get_f32le(sdata, o), get_f32le(sdata, o+4), get_f32le(sdata, o+8)},
					rot       = {get_f32le(sdata, o+12), get_f32le(sdata, o+16), get_f32le(sdata, o+20)},
					scale     = get_f32le(sdata, o+24),
				})
			}
		}
	}
	return out[:], len(out) > 0
}

Cell_Lighting :: struct {
	ambient_color:     [3]f32,
	directional_color: [3]f32,
	fog_color:         [3]f32,
	fog_near:          f32,
	fog_far:           f32,
	water_height:      f32,
	lighting_template: u32,
	has_lighting:      bool,
	has_water:         bool,
}

// Decodes CELL XCLL lighting, XCLW water height, and LTMP lighting template.
esm_decode_cell_lighting :: proc(store: ^Form_Store, rec: Form_Record, scratch: ^[dynamic]u8) -> (cl: Cell_Lighting, ok: bool) {
	if rec.kind != TAG_CELL {return {}, false}
	payload := esm_record_payload(store, rec, scratch) or_return
	cur := subrecord_cursor(payload)
	for {
		tag, sdata, sok := subrecord_next(&cur)
		if !sok {break}
		switch tag {
		case TAG_XCLL:
			if len(sdata) >= 20 {
				cl.ambient_color = {f32(sdata[0])/255.0, f32(sdata[1])/255.0, f32(sdata[2])/255.0}
				cl.directional_color = {f32(sdata[4])/255.0, f32(sdata[5])/255.0, f32(sdata[6])/255.0}
				cl.fog_color = {f32(sdata[8])/255.0, f32(sdata[9])/255.0, f32(sdata[10])/255.0}
				cl.fog_near = get_f32le(sdata, 12)
				cl.fog_far = get_f32le(sdata, 16)
				cl.has_lighting = true
			}
		case TAG_XCLW:
			if len(sdata) >= 4 {
				cl.water_height = get_f32le(sdata, 0)
				cl.has_water = true
			}
		case TAG_LTMP:
			if len(sdata) >= 4 {
				cl.lighting_template = get_u32le(sdata, 0)
			}
		}
	}
	return cl, cl.has_lighting || cl.has_water || cl.lighting_template != 0
}

TAG_OBTS :: FourCC{'O', 'B', 'T', 'S'}

// Extracts the default OMOD FormIDs from a modular WEAP record's OBTS (Object Template) subrecords.
esm_decode_weap_default_omods :: proc(
	store: ^Form_Store,
	rec: Form_Record,
	scratch: ^[dynamic]u8,
	allocator := context.allocator,
) -> (omods: []u32, ok: bool) {
	if rec.kind != TAG_WEAP {return nil, false}
	payload := esm_record_payload(store, rec, scratch) or_return
	cur := subrecord_cursor(payload)
	best := make([dynamic]u32, 0, 8, allocator)
	for {
		tag, sdata, sok := subrecord_next(&cur)
		if !sok {break}
		if tag != TAG_OBTS || len(sdata) < 18 {continue}
		inc_count := int(get_u32le(sdata, 0))
		if inc_count <= 0 || inc_count > 32 {continue}
		is_default := sdata[14] != 0
		kw_count := int(sdata[15])
		off := 18 + kw_count * 4
		if off + inc_count * 7 > len(sdata) {continue}
		if is_default || len(best) == 0 {
			clear(&best)
			for i in 0 ..< inc_count {
				fid := get_u32le(sdata, off + i * 7)
				if fid != 0 {append(&best, fid)}
			}
			if is_default {break}
		}
	}
	if len(best) == 0 {
		delete(best)
		return nil, false
	}
	return best[:], true
}

Item_Stats :: struct {
	weight:       f32,
	value:        u32,
	damage:       f32,
	armor_rating: f32,
	ammo_id:      u32,
}

// Decodes weight, value, base damage, armor rating, and ammo FormID for WEAP/ARMO/ALCH/MISC/AMMO.
esm_decode_item_stats :: proc(store: ^Form_Store, rec: Form_Record, scratch: ^[dynamic]u8) -> (st: Item_Stats, ok: bool) {
	payload := esm_record_payload(store, rec, scratch) or_return
	cur := subrecord_cursor(payload)
	for {
		tag, sdata, sok := subrecord_next(&cur)
		if !sok {break}
		switch rec.kind {
		case TAG_WEAP:
			if tag == TAG_DNAM && len(sdata) >= 54 {
				st.ammo_id = get_u32le(sdata, 0)
				st.weight = get_f32le(sdata, 44)
				st.value = get_u32le(sdata, 48)
				dmg16, _ := endian.get_u16(sdata[52:54], .Little)
				st.damage = f32(dmg16)
				ok = true
			}
		case TAG_ARMO:
			if tag == TAG_DATA && len(sdata) >= 8 {
				st.value = get_u32le(sdata, 0)
				st.weight = get_f32le(sdata, 4)
				ok = true
			} else if (tag == TAG_FNAM || tag == TAG_DNAM) && len(sdata) >= 2 {
				ar16, _ := endian.get_u16(sdata[0:2], .Little)
				if ar16 > 0 {st.armor_rating = f32(ar16)}
				ok = true
			}
		case TAG_ALCH:
			if tag == TAG_DATA && len(sdata) >= 4 {
				st.weight = get_f32le(sdata, 0)
				ok = true
			} else if tag == TAG_ENIT && len(sdata) >= 4 {
				st.value = get_u32le(sdata, 0)
				ok = true
			}
		case TAG_MISC, TAG_AMMO:
			if tag == TAG_DATA && len(sdata) >= 8 {
				st.value = get_u32le(sdata, 0)
				st.weight = get_f32le(sdata, 4)
				ok = true
			}
		}
	}
	if st.weight < 0 || st.weight > 1000.0 {st.weight = 0.5}
	return st, ok
}

ALCH_Effect :: struct {
	mgef_id:   u32,
	magnitude: f32,
	area:      u32,
	duration:  u32,
}

// Decodes EFID + EFIT magic effect entries from an ALCH (consumable/chem/food) record.
esm_decode_alch_effects :: proc(
	store: ^Form_Store,
	rec: Form_Record,
	scratch: ^[dynamic]u8,
	allocator := context.allocator,
) -> (effects: []ALCH_Effect, ok: bool) {
	if rec.kind != TAG_ALCH {return nil, false}
	payload := esm_record_payload(store, rec, scratch) or_return
	out := make([dynamic]ALCH_Effect, 0, 4, allocator)
	cur := subrecord_cursor(payload)
	cur_mgef := u32(0)
	for {
		tag, sdata, sok := subrecord_next(&cur)
		if !sok {break}
		if tag == TAG_EFID && len(sdata) >= 4 {
			cur_mgef = get_u32le(sdata, 0)
		} else if tag == TAG_EFIT && len(sdata) >= 12 && cur_mgef != 0 {
			append(&out, ALCH_Effect{
				mgef_id   = cur_mgef,
				magnitude = get_f32le(sdata, 0),
				area      = get_u32le(sdata, 4),
				duration  = get_u32le(sdata, 8),
			})
			cur_mgef = 0
		}
	}
	return out[:], len(out) > 0
}

MGEF_Info :: struct {
	flags:          u32,
	is_detrimental: bool,
	is_recover:     bool,
	primary_av:     u32,
}

// Decodes MGEF DATA flags and primary ActorValue FormID.
esm_decode_mgef :: proc(store: ^Form_Store, rec: Form_Record, scratch: ^[dynamic]u8) -> (info: MGEF_Info, ok: bool) {
	if rec.kind != TAG_MGEF {return {}, false}
	payload := esm_record_payload(store, rec, scratch) or_return
	cur := subrecord_cursor(payload)
	for {
		tag, sdata, sok := subrecord_next(&cur)
		if !sok {break}
		if tag == TAG_DATA && len(sdata) >= 64 {
			info.flags = get_u32le(sdata, 0)
			info.is_detrimental = (info.flags & 0x0000_0004) != 0
			info.is_recover = (info.flags & 0x0000_0008) != 0
			info.primary_av = get_u32le(sdata, 60)
			return info, true
		}
	}
	return {}, false
}

Container_Entry :: struct {
	item_id: u32,
	count:   i32,
}

// Decodes CNTO item entries from a CONT or NPC_ record.
esm_decode_container_items :: proc(
	store: ^Form_Store,
	rec: Form_Record,
	scratch: ^[dynamic]u8,
	allocator := context.allocator,
) -> (entries: []Container_Entry, ok: bool) {
	if rec.kind != TAG_CONT && rec.kind != TAG_NPC {return nil, false}
	payload := esm_record_payload(store, rec, scratch) or_return
	out := make([dynamic]Container_Entry, 0, 8, allocator)
	cur := subrecord_cursor(payload)
	for {
		tag, sdata, sok := subrecord_next(&cur)
		if !sok {break}
		if tag == TAG_CNTO && len(sdata) >= 8 {
			iid := get_u32le(sdata, 0)
			cnt := get_i32le(sdata, 4)
			if iid != 0 && cnt > 0 {
				append(&out, Container_Entry{item_id = iid, count = cnt})
			}
		}
	}
	return out[:], len(out) > 0
}

// Resolves a LVLI (Leveled Item) FormID recursively into concrete items for the given player level.
esm_resolve_lvli :: proc(
	store: ^Form_Store,
	lvli_id: u32,
	player_level: i32,
	seed: ^u32,
	out: ^[dynamic]Container_Entry,
	depth := 0,
) {
	if depth > 8 || lvli_id == 0 {return}
	rec, rok := esm_find_by_id(store, lvli_id)
	if !rok || rec.kind != TAG_LVLI {return}

	scratch := make([dynamic]u8, 0, 1024, context.temp_allocator)
	payload, pok := esm_record_payload(store, rec, &scratch)
	if !pok {return}

	LVLO_Entry :: struct {
		level:   i32,
		form_id: u32,
		count:   i32,
	}
	entries := make([dynamic]LVLO_Entry, 0, 16, context.temp_allocator)
	lvlf: u8 = 0
	cur := subrecord_cursor(payload)
	for {
		tag, sdata, sok := subrecord_next(&cur)
		if !sok {break}
		if tag == TAG_LVLF && len(sdata) >= 1 {
			lvlf = sdata[0]
		} else if tag == TAG_LVLO && len(sdata) >= 12 {
			lv16, _ := endian.get_u16(sdata[0:2], .Little)
			fid := get_u32le(sdata, 4)
			cnt16, _ := endian.get_u16(sdata[8:10], .Little)
			if fid != 0 {
				append(&entries, LVLO_Entry{
					level   = i32(lv16),
					form_id = fid,
					count   = max(i32(cnt16), 1),
				})
			}
		}
	}
	if len(entries) == 0 {return}

	// Filter to entries <= player_level (fallback to lowest level if none qualify)
	eligible := make([dynamic]LVLO_Entry, 0, len(entries), context.temp_allocator)
	for e in entries {
		if e.level <= max(player_level, 1) {append(&eligible, e)}
	}
	if len(eligible) == 0 {append(&eligible, entries[0])}

	use_all := (lvlf & 0x04) != 0
	if use_all {
		for e in eligible {
			if erec, eok := esm_find_by_id(store, e.form_id); eok && erec.kind == TAG_LVLI {
				esm_resolve_lvli(store, e.form_id, player_level, seed, out, depth + 1)
			} else {
				append(out, Container_Entry{item_id = e.form_id, count = e.count})
			}
		}
		return
	}

	// Pick one deterministic entry using LCG seed
	seed^ = seed^ * 1664525 + 1013904223
	pick := eligible[int(seed^ % u32(len(eligible)))]
	if erec, eok := esm_find_by_id(store, pick.form_id); eok && erec.kind == TAG_LVLI {
		esm_resolve_lvli(store, pick.form_id, player_level, seed, out, depth + 1)
	} else {
		append(out, Container_Entry{item_id = pick.form_id, count = pick.count})
	}
}

PERK_Info :: struct {
	form_id:     u32,
	float_mod:   f32,
	has_float:   bool,
}

// Decodes PERK float entry-point modifier (EPFD) when present.
esm_decode_perk :: proc(store: ^Form_Store, rec: Form_Record, scratch: ^[dynamic]u8) -> (info: PERK_Info, ok: bool) {
	if rec.kind != TAG_PERK {return {}, false}
	info.form_id = rec.form_id
	payload := esm_record_payload(store, rec, scratch) or_return
	cur := subrecord_cursor(payload)
	for {
		tag, sdata, sok := subrecord_next(&cur)
		if !sok {break}
		if tag == TAG_EPFD && len(sdata) == 4 {
			v := get_f32le(sdata, 0)
			if v > 0 && v < 1000.0 {
				info.float_mod = v
				info.has_float = true
				return info, true
			}
		}
	}
	return info, true
}

Weapon_Stats :: struct {
	ammo_id:       u32,
	proj_id:       u32,
	fire_sound_id: u32,
	damage:        f32,
	attack_delay:  f32,
	reload_speed:  f32,
	reach:         f32,
	min_range:     f32,
	max_range:     f32,
	weight:        f32,
	value:         u32,
	ap_cost:       f32,
	mag_capacity:  i32,
	crit_mult:     f32,
	is_automatic:  bool,
	is_melee:      bool,
}

// Decodes full WEAP combat statistics (DNAM + CRDT + SNAM + AMMO.DATA + default OMOD bonuses).
esm_decode_weapon_stats :: proc(store: ^Form_Store, rec: Form_Record, scratch: ^[dynamic]u8) -> (ws: Weapon_Stats, ok: bool) {
	if rec.kind != TAG_WEAP {return {}, false}
	ws.attack_delay = 0.28
	ws.reload_speed = 1.0
	ws.reach = 1.8
	ws.min_range = 10.0
	ws.max_range = 90.0
	ws.ap_cost = 25.0
	ws.mag_capacity = 12
	ws.crit_mult = 2.0

	payload := esm_record_payload(store, rec, scratch) or_return
	cur := subrecord_cursor(payload)
	for {
		tag, sdata, sok := subrecord_next(&cur)
		if !sok {break}
		switch tag {
		case TAG_DNAM:
			if len(sdata) >= 54 {
				ws.ammo_id = get_u32le(sdata, 0)
				spd := get_f32le(sdata, 4)
				rspd := get_f32le(sdata, 8)
				reach := get_f32le(sdata, 12)
				min_r := get_f32le(sdata, 16)
				max_r := get_f32le(sdata, 20)
				delay := get_f32le(sdata, 24)
				ws.weight = get_f32le(sdata, 44)
				ws.value = get_u32le(sdata, 48)
				dmg16, _ := endian.get_u16(sdata[52:54], .Little)
				if dmg16 > 0 {ws.damage = f32(dmg16)}
				if delay >= 0.05 && delay <= 5.0 {
					ws.attack_delay = delay
				} else if spd > 0.1 && spd < 20.0 {
					ws.attack_delay = clamp(0.45 / spd, 0.08, 2.0)
				}
				if rspd >= 0.2 && rspd <= 5.0 {ws.reload_speed = rspd}
				if reach > 0.2 && reach < 10.0 {ws.reach = reach}
				if min_r > 0 && min_r < 20000 {ws.min_range = min_r * (1.0 / 70.0)}
				if max_r > 10 && max_r < 40000 {ws.max_range = clamp(max_r * (1.0 / 70.0), 15.0, 180.0)}
				if len(sdata) >= 58 {
					fl := get_u32le(sdata, 54)
					ws.is_automatic = (fl & 0x0000_0020) != 0
				}
				if len(sdata) >= 72 {
					ap := get_f32le(sdata, 68)
					if ap >= 5.0 && ap <= 80.0 {ws.ap_cost = ap}
				}
				if len(sdata) >= 112 {
					cap16, _ := endian.get_u16(sdata[108:110], .Little)
					if cap16 >= 1 && cap16 <= 500 {
						ws.mag_capacity = i32(cap16)
					} else {
						cap16b, _ := endian.get_u16(sdata[110:112], .Little)
						if cap16b >= 1 && cap16b <= 500 {ws.mag_capacity = i32(cap16b)}
					}
				}
				ok = true
			}
		case TAG_CRDT:
			if len(sdata) >= 4 {
				cm := get_f32le(sdata, 0)
				if cm >= 1.2 && cm <= 5.0 {ws.crit_mult = cm}
			}
		case TAG_SNAM:
			if len(sdata) >= 4 && ws.fire_sound_id == 0 {
				ws.fire_sound_id = get_u32le(sdata, 0)
			}
		}
	}

	low := ascii_to_lower(rec.edid, context.temp_allocator)
	if ws.ammo_id == 0 || strings.contains(low, "baton") || strings.contains(low, "knife") ||
		strings.contains(low, "sword") || strings.contains(low, "sledge") || strings.contains(low, "bat") ||
		strings.contains(low, "wrench") || strings.contains(low, "machete") || strings.contains(low, "tireiron") ||
		strings.contains(low, "unarmed") {
		if ws.ammo_id == 0 {ws.is_melee = true}
	}
	if ws.damage <= 0 {ws.damage = ws.is_melee ? 16.0 : 18.0}

	// Resolve projectile FormID from AMMO.DATA (offset 0 = PROJ FormID)
	if ws.ammo_id != 0 {
		if arec, aok := esm_find_by_id(store, ws.ammo_id); aok && arec.kind == TAG_AMMO {
			ascratch := make([dynamic]u8, 0, 512, context.temp_allocator)
			if apay, pok := esm_record_payload(store, arec, &ascratch); pok {
				acur := subrecord_cursor(apay)
				for {
					atag, adata, asok := subrecord_next(&acur)
					if !asok {break}
					if atag == TAG_DATA && len(adata) >= 4 {
						ws.proj_id = get_u32le(adata, 0)
						break
					}
				}
			}
		}
	}

	// Apply default OMOD attachment modifiers (OBTS -> OMOD EDID/DATA bonuses)
	oscratch := make([dynamic]u8, 0, 2048, context.temp_allocator)
	if omods, ook := esm_decode_weap_default_omods(store, rec, &oscratch, context.temp_allocator); ook {
		for oid in omods {
			orec, orok := esm_find_by_id(store, oid)
			if !orok || orec.kind != TAG_OMOD {continue}
			oed := ascii_to_lower(orec.edid, context.temp_allocator)
			if strings.contains(oed, "auto") {ws.is_automatic = true; ws.attack_delay = min(ws.attack_delay, 0.13)}
			if strings.contains(oed, "heavy") || strings.contains(oed, "powerful") || strings.contains(oed, "hardened") {
				ws.damage *= 1.2
			}
			if strings.contains(oed, "large") || strings.contains(oed, "drum") {
				ws.mag_capacity = max(ws.mag_capacity, 24)
			}
		}
	}
	return ws, ok
}

Proj_Info :: struct {
	flags:        u16,
	proj_type:    u16, // 1=Missile, 2=Lobber, 4=Beam, 8=Flame, 16=Cone, 64=Arrow
	gravity:      f32,
	speed:        f32,
	range:        f32,
	explosion_id: u32,
	sound_id:     u32,
	is_hitscan:   bool,
	is_beam:      bool,
	is_explosive: bool,
}

esm_decode_proj :: proc(store: ^Form_Store, rec: Form_Record, scratch: ^[dynamic]u8) -> (p: Proj_Info, ok: bool) {
	if rec.kind != TAG_PROJ {return {}, false}
	payload := esm_record_payload(store, rec, scratch) or_return
	cur := subrecord_cursor(payload)
	for {
		tag, sdata, sok := subrecord_next(&cur)
		if !sok {break}
		if (tag == TAG_DNAM || tag == TAG_DATA) && len(sdata) >= 24 {
			p.flags, _ = endian.get_u16(sdata[0:2], .Little)
			p.proj_type, _ = endian.get_u16(sdata[2:4], .Little)
			p.gravity = get_f32le(sdata, 4)
			p.speed = get_f32le(sdata, 8)
			p.range = get_f32le(sdata, 12)
			if len(sdata) >= 28 {
				p.explosion_id = get_u32le(sdata, 20)
				p.sound_id = get_u32le(sdata, 24)
			}
			p.is_hitscan = (p.flags & 0x0001) != 0
			p.is_explosive = (p.flags & 0x0002) != 0 || p.explosion_id != 0
			p.is_beam = p.proj_type == 4 || (p.flags & 0x0020) != 0
			return p, true
		}
	}
	return {}, false
}

Expl_Info :: struct {
	force:    f32,
	damage:   f32,
	radius:   f32,
	sound_id: u32,
}

esm_decode_expl :: proc(store: ^Form_Store, rec: Form_Record, scratch: ^[dynamic]u8) -> (e: Expl_Info, ok: bool) {
	if rec.kind != TAG_EXPL {return {}, false}
	payload := esm_record_payload(store, rec, scratch) or_return
	cur := subrecord_cursor(payload)
	for {
		tag, sdata, sok := subrecord_next(&cur)
		if !sok {break}
		if tag == TAG_DATA && len(sdata) >= 36 {
			e.sound_id = get_u32le(sdata, 12)
			e.force = get_f32le(sdata, 24)
			e.damage = get_f32le(sdata, 28)
			e.radius = get_f32le(sdata, 32)
			return e, true
		}
	}
	return {}, false
}

NPC_Profile :: struct {
	is_female:     bool,
	is_essential:  bool,
	level:         i32,
	aggression:    u8, // 0=Unaggressive, 1=Aggressive, 2=VeryAggressive, 3=Frenzied
	confidence:    u8,
	outfit_id:     u32,
	race_id:       u32,
	weapon_id:     u32,
	faction_count: i32,
	factions:      [8]u32,
	package_count: i32,
	packages:      [4]u32,
}

// Decodes NPC_ ACBS, AIDT, DOFT (outfit), RNAM (race), SNAM (factions), PKID (packages), and CNTO weapon.
esm_decode_npc_profile :: proc(store: ^Form_Store, rec: Form_Record, scratch: ^[dynamic]u8) -> (np: NPC_Profile, ok: bool) {
	if rec.kind != TAG_NPC {return {}, false}
	np.level = 1
	payload := esm_record_payload(store, rec, scratch) or_return
	cur := subrecord_cursor(payload)
	for {
		tag, sdata, sok := subrecord_next(&cur)
		if !sok {break}
		switch tag {
		case TAG_ACBS:
			if len(sdata) >= 16 {
				fl := get_u32le(sdata, 0)
				np.is_female = (fl & 0x0000_0001) != 0
				np.is_essential = (fl & 0x0000_0002) != 0
				lv16, _ := endian.get_u16(sdata[12:14], .Little)
				if lv16 > 0 && lv16 < 500 {np.level = i32(lv16)}
				ok = true
			}
		case TAG_AIDT:
			if len(sdata) >= 4 {
				np.aggression = sdata[0]
				np.confidence = sdata[1]
				ok = true
			}
		case TAG_DOFT:
			if len(sdata) >= 4 {np.outfit_id = get_u32le(sdata, 0)}
		case TAG_RNAM:
			if len(sdata) >= 4 {np.race_id = get_u32le(sdata, 0)}
		case TAG_SNAM:
			if len(sdata) >= 4 && int(np.faction_count) < len(np.factions) {
				np.factions[np.faction_count] = get_u32le(sdata, 0)
				np.faction_count += 1
			}
		case TAG_PKID:
			if len(sdata) >= 4 && int(np.package_count) < len(np.packages) {
				np.packages[np.package_count] = get_u32le(sdata, 0)
				np.package_count += 1
			}
		case TAG_CNTO:
			if len(sdata) >= 4 && np.weapon_id == 0 {
				iid := get_u32le(sdata, 0)
				if irec, iok := esm_find_by_id(store, iid); iok && irec.kind == TAG_WEAP {
					np.weapon_id = iid
				}
			}
		}
	}
	return np, ok
}

// Decodes OTFT.INAM list of ARMO FormIDs for an NPC outfit.
esm_decode_outfit_armors :: proc(
	store: ^Form_Store,
	otft_id: u32,
	scratch: ^[dynamic]u8,
	allocator := context.allocator,
) -> (armors: []u32, ok: bool) {
	if otft_id == 0 {return nil, false}
	rec, rok := esm_find_by_id(store, otft_id)
	if !rok || rec.kind != TAG_OTFT {return nil, false}
	payload := esm_record_payload(store, rec, scratch) or_return
	out := make([dynamic]u32, 0, 8, allocator)
	cur := subrecord_cursor(payload)
	for {
		tag, sdata, sok := subrecord_next(&cur)
		if !sok {break}
		if tag == TAG_INAM {
			n := len(sdata) / 4
			for i in 0 ..< n {
				fid := get_u32le(sdata, i * 4)
				if fid != 0 {append(&out, fid)}
			}
		}
	}
	return out[:], len(out) > 0
}

Faction_Relation :: struct {
	faction_id:      u32,
	modifier:        i32,
	combat_reaction: u32, // 0=Neutral, 1=Enemy, 2=Ally, 3=Friend
}

// Decodes FACT.XNAM inter-faction combat reactions.
esm_decode_faction_relations :: proc(
	store: ^Form_Store,
	fact_id: u32,
	scratch: ^[dynamic]u8,
	allocator := context.allocator,
) -> (rels: []Faction_Relation, ok: bool) {
	if fact_id == 0 {return nil, false}
	rec, rok := esm_find_by_id(store, fact_id)
	if !rok || rec.kind != TAG_FACT {return nil, false}
	payload := esm_record_payload(store, rec, scratch) or_return
	out := make([dynamic]Faction_Relation, 0, 8, allocator)
	cur := subrecord_cursor(payload)
	for {
		tag, sdata, sok := subrecord_next(&cur)
		if !sok {break}
		if tag == TAG_XNAM && len(sdata) >= 12 {
			append(&out, Faction_Relation{
				faction_id      = get_u32le(sdata, 0),
				modifier        = get_i32le(sdata, 4),
				combat_reaction = get_u32le(sdata, 8),
			})
		}
	}
	return out[:], len(out) > 0
}

// Decodes an audio path hint from a SNDR record's ANAM subrecord (e.g. sound/fx/wpn/...).
esm_decode_sndr_path :: proc(
	store: ^Form_Store,
	sndr_id: u32,
	scratch: ^[dynamic]u8,
	allocator := context.allocator,
) -> (path: string, ok: bool) {
	if sndr_id == 0 {return "", false}
	rec, rok := esm_find_by_id(store, sndr_id)
	if !rok || rec.kind != TAG_SNDR {return "", false}
	payload := esm_record_payload(store, rec, scratch) or_return
	cur := subrecord_cursor(payload)
	for {
		tag, sdata, sok := subrecord_next(&cur)
		if !sok {break}
		if tag == TAG_ANAM && len(sdata) >= 4 {
			s := cstr_slice(sdata)
			if s != "" {
				norm := normalize_path(s, allocator)
				if !strings.has_prefix(norm, "sound/") {
					pref := strings.concatenate({"sound/", norm}, allocator)
					delete(norm, allocator)
					return pref, true
				}
				return norm, true
			}
		}
	}
	return "", false
}

Term_Item :: struct {
	title_id:  u32,
	title_txt: string,
	body_id:   u32,
	body_txt:  string,
}

Term_Data :: struct {
	header_id:   u32,
	header_txt:  string,
	welcome_id:  u32,
	welcome_txt: string,
	item_count:  i32,
	items:       [6]Term_Item,
}

// Decodes a Fallout 4 TERM record (NAM0 header, WNAM welcome text, ITXT/UNAM menu entries).
esm_decode_term :: proc(
	store: ^Form_Store,
	rec: Form_Record,
	scratch: ^[dynamic]u8,
	allocator := context.temp_allocator,
) -> (td: Term_Data, ok: bool) {
	if rec.kind != TAG_TERM {return {}, false}
	payload := esm_record_payload(store, rec, scratch) or_return
	cur := subrecord_cursor(payload)
	read_lstring :: proc(store: ^Form_Store, sdata: []u8, alloc: runtime.Allocator) -> (id: u32, txt: string) {
		if store.localized && len(sdata) == 4 {
			return get_u32le(sdata, 0), ""
		}
		return 0, strings.clone(cstr_slice(sdata), alloc)
	}
	for {
		tag, sdata, sok := subrecord_next(&cur)
		if !sok {break}
		switch tag {
		case TAG_NAM0:
			td.header_id, td.header_txt = read_lstring(store, sdata, allocator)
			ok = true
		case TAG_WNAM:
			td.welcome_id, td.welcome_txt = read_lstring(store, sdata, allocator)
			ok = true
		case TAG_ITXT:
			if int(td.item_count) < len(td.items) {
				td.items[td.item_count].title_id, td.items[td.item_count].title_txt = read_lstring(store, sdata, allocator)
				td.item_count += 1
				ok = true
			}
		case TAG_UNAM:
			if td.item_count > 0 {
				idx := td.item_count - 1
				td.items[idx].body_id, td.items[idx].body_txt = read_lstring(store, sdata, allocator)
				ok = true
			}
		}
	}
	return td, ok
}
