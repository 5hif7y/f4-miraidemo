package f4_port

import "core:encoding/endian"
import "core:image/png"
import "core:strconv"
import "core:strings"
import "core:unicode/utf8"

// --- 1. PNG Decoder (.png) ---

PNG_Image :: struct {
	width:        int,
	height:       int,
	rgba:         []u8,
	bytes_parsed: int,
}

png_image_destroy :: proc(img: ^PNG_Image, allocator := context.allocator) {
	delete(img.rgba, allocator)
	img^ = {}
}

// Decodes a .png file into tightly packed RGBA8 pixels using Odin's standard PNG decoder.
png_decode_rgba8 :: proc(raw: []u8, allocator := context.allocator) -> (img: PNG_Image, ok: bool) {
	decoded, err := png.load_from_bytes(raw, options = {.alpha_add_if_missing}, allocator = context.temp_allocator)
	if err != nil || decoded == nil {return {}, false}
	defer png.destroy(decoded)

	w := decoded.width
	h := decoded.height
	if w <= 0 || h <= 0 || len(decoded.pixels) < w * h * 4 {return {}, false}

	out := make([]u8, w * h * 4, allocator)
	copy(out, decoded.pixels[:w * h * 4])
	return PNG_Image{width = w, height = h, rgba = out, bytes_parsed = len(raw)}, true
}

// --- 2. Havok Tagfile Parser (extensionless Havok Tagfile 0xCAB00D1E / 0xD011FACE) ---

HKX_Tagfile :: struct {
	sdk_version:  string,
	root_class:   string,
	bytes_parsed: int,
}

hkx_tagfile_destroy :: proc(tf: ^HKX_Tagfile, allocator := context.allocator) {
	delete(tf.sdk_version, allocator)
	delete(tf.root_class, allocator)
	tf^ = {}
}

// Parses a Havok binary Tagfile (magic 0xCAB00D1E 0xD011FACE, e.g. extensionless animation files).
hkx_tagfile_parse :: proc(raw: []u8, allocator := context.allocator) -> (tf: HKX_Tagfile, ok: bool) {
	if len(raw) < 16 {return {}, false}
	m0, _ := endian.get_u32(raw[0:4], .Little)
	m1, _ := endian.get_u32(raw[4:8], .Little)
	if m0 != 0xCAB00D1E || m1 != 0xD011FACE {return {}, false}

	// Scan header for SDK version string ("hk_2013...") and root class ("hkRootLevelContainer")
	hdr := string(raw[:min(len(raw), 512)])
	if idx := strings.index(hdr, "hk_"); idx >= 0 {
		end := idx
		for end < len(hdr) && hdr[end] >= 0x20 && hdr[end] < 0x7F {end += 1}
		tf.sdk_version = strings.clone(hdr[idx:end], allocator)
	}
	if idx := strings.index(hdr, "hkRootLevelContainer"); idx >= 0 {
		tf.root_class = strings.clone("hkRootLevelContainer", allocator)
	}
	tf.bytes_parsed = len(raw)
	return tf, true
}

// --- 3. OLE2 / CFBF Compound Document Parser (.max) ---

OLE2_Document :: struct {
	major_ver:     u16,
	minor_ver:     u16,
	sector_size:   int,
	fat_sectors:   int,
	entries:       []string,
	bytes_parsed:  int,
}

ole2_destroy :: proc(doc: ^OLE2_Document, allocator := context.allocator) {
	for e in doc.entries {delete(e, allocator)}
	delete(doc.entries, allocator)
	doc^ = {}
}

// Parses an OLE2 / CFBF Compound Binary File (.max 3ds Max scene files).
ole2_parse :: proc(raw: []u8, allocator := context.allocator) -> (doc: OLE2_Document, ok: bool) {
	if len(raw) < 512 {return {}, false}
	magic := [8]u8{0xD0, 0xCF, 0x11, 0xE0, 0xA1, 0xB1, 0x1A, 0xE1}
	for i in 0 ..< 8 {
		if raw[i] != magic[i] {return {}, false}
	}
	doc.minor_ver, _ = endian.get_u16(raw[24:26], .Little)
	doc.major_ver, _ = endian.get_u16(raw[26:28], .Little)
	sec_shift, _ := endian.get_u16(raw[30:32], .Little)
	if sec_shift < 7 || sec_shift > 16 {return {}, false}
	doc.sector_size = 1 << sec_shift
	fat_cnt, _ := endian.get_u32(raw[44:48], .Little)
	doc.fat_sectors = int(fat_cnt)
	dir_sec, _ := endian.get_u32(raw[48:52], .Little)

	entries := make([dynamic]string, 0, 16, allocator)
	dir_off := (int(dir_sec) + 1) * doc.sector_size
	if dir_off >= 512 && dir_off + 128 <= len(raw) {
		end_off := min(dir_off + doc.sector_size, len(raw))
		for pos := dir_off; pos + 128 <= end_off; pos += 128 {
			nlen, _ := endian.get_u16(raw[pos+64 : pos+66], .Little)
			obj_type := raw[pos+66]
			if obj_type == 0 || nlen < 2 || nlen > 64 {continue}
			// Decode UTF-16LE directory entry name
			sb := make([dynamic]u8, 0, int(nlen), context.temp_allocator)
			for ci := 0; ci + 2 <= int(nlen) - 2; ci += 2 {
				cu, _ := endian.get_u16(raw[pos+ci : pos+ci+2], .Little)
				if cu == 0 {break}
				enc, en := utf8.encode_rune(rune(cu))
				append(&sb, ..enc[:en])
			}
			if len(sb) > 0 {
				append(&entries, strings.clone(string(sb[:]), allocator))
			}
		}
	}
	doc.entries = entries[:]
	doc.bytes_parsed = len(raw)
	return doc, true
}

// --- 4. Wavefront OBJ Mesh Parser (.obj) ---

OBJ_Mesh :: struct {
	positions:    [][3]f32,
	uvs:          [][2]f32,
	normals:      [][3]f32,
	face_count:   int,
	bytes_parsed: int,
}

obj_destroy :: proc(m: ^OBJ_Mesh, allocator := context.allocator) {
	delete(m.positions, allocator)
	delete(m.uvs, allocator)
	delete(m.normals, allocator)
	m^ = {}
}

obj_parse :: proc(raw: []u8, allocator := context.allocator) -> (m: OBJ_Mesh, ok: bool) {
	if len(raw) == 0 {return {}, false}
	pos := make([dynamic][3]f32, 0, 256, allocator)
	uvs := make([dynamic][2]f32, 0, 256, allocator)
	nrm := make([dynamic][3]f32, 0, 256, allocator)

	it := string(raw)
	for line in strings.split_lines_iterator(&it) {
		l := strings.trim_space(line)
		if len(l) < 2 || l[0] == '#' {continue}
		if strings.has_prefix(l, "v ") {
			parts := strings.fields(l[2:], context.temp_allocator)
			if len(parts) >= 3 {
				x, _ := strconv.parse_f32(parts[0])
				y, _ := strconv.parse_f32(parts[1])
				z, _ := strconv.parse_f32(parts[2])
				append(&pos, [3]f32{x, y, z})
			}
		} else if strings.has_prefix(l, "vt ") {
			parts := strings.fields(l[3:], context.temp_allocator)
			if len(parts) >= 2 {
				u, _ := strconv.parse_f32(parts[0])
				v, _ := strconv.parse_f32(parts[1])
				append(&uvs, [2]f32{u, v})
			}
		} else if strings.has_prefix(l, "vn ") {
			parts := strings.fields(l[3:], context.temp_allocator)
			if len(parts) >= 3 {
				x, _ := strconv.parse_f32(parts[0])
				y, _ := strconv.parse_f32(parts[1])
				z, _ := strconv.parse_f32(parts[2])
				append(&nrm, [3]f32{x, y, z})
			}
		} else if strings.has_prefix(l, "f ") {
			m.face_count += 1
		}
	}
	if len(pos) == 0 {
		delete(pos); delete(uvs); delete(nrm)
		return {}, false
	}
	m.positions = pos[:]
	m.uvs = uvs[:]
	m.normals = nrm[:]
	m.bytes_parsed = len(raw)
	return m, true
}

// --- 5. XML Parser (.xml, .hko) ---

XML_Document :: struct {
	root_tag:      string,
	element_count: int,
	bytes_parsed:  int,
}

xml_destroy :: proc(x: ^XML_Document, allocator := context.allocator) {
	delete(x.root_tag, allocator)
	x^ = {}
}

xml_parse_document :: proc(raw: []u8, allocator := context.allocator) -> (doc: XML_Document, ok: bool) {
	s := strings.trim_space(string(raw))
	if len(s) < 3 || !strings.contains(s, "<") {return {}, false}
	i := 0
	for i < len(s) {
		lt := strings.index_byte(s[i:], '<')
		if lt < 0 {break}
		i += lt + 1
		if i >= len(s) {break}
		if s[i] == '?' || s[i] == '!' || s[i] == '/' {continue}
		ns := i
		for i < len(s) && s[i] != ' ' && s[i] != '>' && s[i] != '/' && s[i] != '\t' && s[i] != '\r' && s[i] != '\n' {
			i += 1
		}
		if i > ns {
			if doc.root_tag == "" {
				doc.root_tag = strings.clone(s[ns:i], allocator)
			}
			doc.element_count += 1
		}
	}
	if doc.root_tag == "" {return {}, false}
	doc.bytes_parsed = len(raw)
	return doc, true
}

// --- 6. Face Emotions Binary (.bin: misc/faceemotions.bin, magic 0x57A7FACE) ---

Face_Emotions_Data :: struct {
	version:         u32,
	archetype_count: u32,
	names:           []string,
	bytes_parsed:    int,
}

face_emotions_destroy :: proc(fe: ^Face_Emotions_Data, allocator := context.allocator) {
	for n in fe.names {delete(n, allocator)}
	delete(fe.names, allocator)
	fe^ = {}
}

face_emotions_parse :: proc(raw: []u8, allocator := context.allocator) -> (fe: Face_Emotions_Data, ok: bool) {
	if len(raw) < 20 {return {}, false}
	magic, _ := endian.get_u32(raw[0:4], .Little)
	if magic != 0x57A7FACE {return {}, false}
	fe.version, _ = endian.get_u32(raw[4:8], .Little)
	fe.archetype_count, _ = endian.get_u32(raw[8:12], .Little)
	str_count, _ := endian.get_u32(raw[12:16], .Little)
	str_tbl_sz, _ := endian.get_u32(raw[16:20], .Little)
	if 20 + int(str_tbl_sz) > len(raw) {return {}, false}

	names := make([dynamic]string, 0, min(int(str_count), 4096), allocator)
	pos := 20
	end := 20 + int(str_tbl_sz)
	for pos < end {
		ns := pos
		for pos < end && raw[pos] != 0 {pos += 1}
		if pos > ns {
			append(&names, strings.clone(string(raw[ns:pos]), allocator))
		}
		pos += 1
	}
	fe.names = names[:]
	fe.bytes_parsed = len(raw)
	return fe, true
}

// --- 7. LOD Settings (.lod) & Terrain Tree List (.lst) ---

LOD_Settings :: struct {
	min_x:        i16,
	min_y:        i16,
	stride:       u32,
	lod_levels:   u32,
	lod_max:      u32,
	bytes_parsed: int,
}

lod_settings_parse :: proc(raw: []u8) -> (ls: LOD_Settings, ok: bool) {
	if len(raw) < 16 {return {}, false}
	ls.min_x, _ = endian.get_i16(raw[0:2], .Little)
	ls.min_y, _ = endian.get_i16(raw[2:4], .Little)
	ls.stride, _ = endian.get_u32(raw[4:8], .Little)
	ls.lod_levels, _ = endian.get_u32(raw[8:12], .Little)
	ls.lod_max, _ = endian.get_u32(raw[12:16], .Little)
	ls.bytes_parsed = len(raw)
	return ls, true
}

Tree_LOD_List :: struct {
	entry_count:  u32,
	bytes_parsed: int,
}

tree_lst_parse :: proc(raw: []u8) -> (lst: Tree_LOD_List, ok: bool) {
	if len(raw) < 4 {return {}, false}
	lst.entry_count, _ = endian.get_u32(raw[0:4], .Little)
	lst.bytes_parsed = len(raw)
	return lst, true
}
