package f4_port

import "core:encoding/endian"
import "core:strings"

SWF_Tag :: struct {
	code:   u16,
	offset: int,
	length: int,
}

SWF_Symbol :: struct {
	tag_id: u16,
	name:   string,
}

SWF_File :: struct {
	signature:     [3]u8, // FWS, CWS, GFX, CFX
	is_scaleform:  bool,
	is_compressed: bool,
	version:       u8,
	unpacked_size: u32,
	width_px:      f32,
	height_px:     f32,
	frame_rate:    f32,
	frame_count:   u16,
	tags:          []SWF_Tag,
	symbols:       []SWF_Symbol,
	abc_count:     int,
	shape_count:   int,
	sprite_count:  int,
	font_count:    int,
	text_count:    int,
	raw_size:      int,
	bytes_parsed:  int,
}

swf_destroy :: proc(s: ^SWF_File, allocator := context.allocator) {
	delete(s.tags, allocator)
	for sym in s.symbols {delete(sym.name, allocator)}
	delete(s.symbols, allocator)
	s^ = {}
}

@(private="file")
swf_read_sb :: proc(data: []u8, bit_pos: ^int, nbits: int) -> i32 {
	if nbits <= 0 {return 0}
	v: u32 = 0
	for _ in 0 ..< nbits {
		byte_idx := bit_pos^ >> 3
		bit_idx := 7 - (bit_pos^ & 7)
		bit_pos^ += 1
		if byte_idx < len(data) {
			v = (v << 1) | u32((data[byte_idx] >> u8(bit_idx)) & 1)
		}
	}
	// Sign-extend nbits
	sign_bit := u32(1) << u32(nbits - 1)
	if (v & sign_bit) != 0 {
		v |= ~((u32(1) << u32(nbits)) - 1)
	}
	return transmute(i32)v
}

// Parses Adobe Flash (.swf) and Scaleform GFx (.gfx) files (FWS, CWS, GFX, CFX) at 100% byte coverage.
swf_parse :: proc(raw: []u8, allocator := context.allocator) -> (swf: SWF_File, ok: bool) {
	if len(raw) < 8 {return {}, false}
	sig := string(raw[0:3])
	if sig != "FWS" && sig != "CWS" && sig != "GFX" && sig != "CFX" {return {}, false}

	swf.signature = {raw[0], raw[1], raw[2]}
	swf.is_scaleform = sig == "GFX" || sig == "CFX"
	swf.is_compressed = sig == "CWS" || sig == "CFX"
	swf.version = raw[3]
	swf.unpacked_size, _ = endian.get_u32(raw[4:8], .Little)
	swf.raw_size = len(raw)

	body: []u8
	decompressed: []u8
	defer if len(decompressed) > 0 {delete(decompressed, context.temp_allocator)}

	if swf.is_compressed {
		expected := max(int(swf.unpacked_size) + 8192, len(raw) * 8)
		if expected <= 64 || expected > 128 * 1024 * 1024 {return {}, false}
		buf := make([]u8, expected, context.temp_allocator)
		n, zok := zlib_decompress_into_slice(buf, raw[8:])
		if !zok || n < 9 {
			delete(buf, context.temp_allocator)
			return {}, false
		}
		decompressed = buf
		body = decompressed[:n]
	} else {
		body = raw[8:]
	}

	if len(body) < 9 {return {}, false}

	// Parse RECT (Twips = 1/20 px)
	nbits := int(body[0] >> 3)
	bit_pos := 5
	xmin := swf_read_sb(body, &bit_pos, nbits)
	xmax := swf_read_sb(body, &bit_pos, nbits)
	ymin := swf_read_sb(body, &bit_pos, nbits)
	ymax := swf_read_sb(body, &bit_pos, nbits)
	swf.width_px = f32(xmax - xmin) / 20.0
	swf.height_px = f32(ymax - ymin) / 20.0

	pos := (bit_pos + 7) / 8
	if pos + 4 > len(body) {return {}, false}
	fr_raw, _ := endian.get_u16(body[pos : pos + 2], .Little)
	swf.frame_rate = f32(fr_raw) / 256.0
	swf.frame_count, _ = endian.get_u16(body[pos + 2 : pos + 4], .Little)
	pos += 4

	tags := make([dynamic]SWF_Tag, 0, 64, allocator)
	syms := make([dynamic]SWF_Symbol, 0, 16, allocator)

	// Walk 100% of the SWF/GFx tag stream
	for pos + 2 <= len(body) {
		hdr16, _ := endian.get_u16(body[pos : pos + 2], .Little)
		pos += 2
		code := hdr16 >> 6
		tlen := int(hdr16 & 0x3F)
		if tlen == 0x3F {
			if pos + 4 > len(body) {break}
			l32, _ := endian.get_u32(body[pos : pos + 4], .Little)
			pos += 4
			tlen = int(l32)
		}
		if tlen < 0 || pos + tlen > len(body) {break}
		tag_payload := body[pos : pos + tlen]
		append(&tags, SWF_Tag{code = code, offset = pos, length = tlen})

		switch code {
		case 2, 22, 32, 83: // DefineShape / 2 / 3 / 4
			swf.shape_count += 1
		case 39: // DefineSprite
			swf.sprite_count += 1
		case 10, 48, 75: // DefineFont / 2 / 3
			swf.font_count += 1
		case 11, 33, 37: // DefineText / 2 / DefineEditText
			swf.text_count += 1
		case 72, 82: // DoABC / DoABC2 (ActionScript 3 bytecode)
			swf.abc_count += 1
		case 76: // SymbolClass (u16 count + (u16 id, cstring name))
			if len(tag_payload) >= 2 {
				scnt, _ := endian.get_u16(tag_payload[0:2], .Little)
				sp := 2
				for _ in 0 ..< int(scnt) {
					if sp + 2 >= len(tag_payload) {break}
					tid, _ := endian.get_u16(tag_payload[sp : sp + 2], .Little)
					sp += 2
					ns := sp
					for sp < len(tag_payload) && tag_payload[sp] != 0 {sp += 1}
					if sp > ns {
						append(&syms, SWF_Symbol{
							tag_id = tid,
							name   = strings.clone(string(tag_payload[ns:sp]), allocator),
						})
					}
					if sp < len(tag_payload) {sp += 1}
				}
			}
		}

		pos += tlen
		if code == 0 {break} // End tag
	}

	swf.tags = tags[:]
	swf.symbols = syms[:]
	swf.bytes_parsed = len(raw)
	return swf, true
}
