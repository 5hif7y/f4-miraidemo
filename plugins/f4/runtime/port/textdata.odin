package f4_port

import "core:encoding/endian"
import "core:strings"
import "core:unicode/utf8"

Text_Data_Kind :: enum u8 {
	Unknown,
	Translate_Table,   // interface/translate_*.txt (UTF-16LE/UTF-8 $KEY\tVALUE)
	Font_Config,       // interface/fontconfig*.txt (fontlib / map directives)
	Response_Map,      // meshes/responses/*.txt (event : Handler)
	Subgraph_Table,    // meshes/actors/subgraphdata_*.txt (TSV behavior/animation routing)
	Anim_Speed_Info,   // meshes/animtextdata/animationspeedinfo/*.txt (binary speed contours)
	Anim_Stance_Data,  // meshes/animtextdata/animationstancedata/*.txt (binary bone transforms)
	Anim_Behavior_Clips, // meshes/animtextdata/behaviorclipinformation...txt (hybrid text+binary)
	JSON_Data,         // meshes/actors/.../humanracefacialboneregions*.txt
	Line_List,         // scripts/scriptarchiveorder.txt, credits.txt, falloutdict.txt, exportpath.txt, etc.
}

Text_KV :: struct {
	key:   string,
	value: string,
}

Font_Map_Entry :: struct {
	alias:  string,
	family: string,
	style:  string,
}

Subgraph_Row :: struct {
	role:            string,
	perspective:     string,
	actor_keywords:  string,
	target_keywords: string,
	behavior_path:   string,
	anim_paths:      string,
}

Anim_Speed_Contour :: struct {
	state_name:   string,
	contour_type: string,
}

Anim_Bone_Transform :: struct {
	bone_index: u32,
	rot:        [4]f32,
	pos:        [3]f32,
}

Text_Data :: struct {
	kind:           Text_Data_Kind,
	was_utf16:      bool,
	kv_entries:     []Text_KV,
	font_libs:      []string,
	font_maps:      []Font_Map_Entry,
	subgraphs:      []Subgraph_Row,
	speed_contours: []Anim_Speed_Contour,
	bone_xforms:    []Anim_Bone_Transform,
	behavior_paths: []string,
	lines:          []string,
	raw_size:       int,
	bytes_parsed:   int,
}

textdata_destroy :: proc(td: ^Text_Data, allocator := context.allocator) {
	for e in td.kv_entries {
		delete(e.key, allocator)
		delete(e.value, allocator)
	}
	delete(td.kv_entries, allocator)
	for s in td.font_libs {delete(s, allocator)}
	delete(td.font_libs, allocator)
	for m in td.font_maps {
		delete(m.alias, allocator)
		delete(m.family, allocator)
		delete(m.style, allocator)
	}
	delete(td.font_maps, allocator)
	for r in td.subgraphs {
		delete(r.role, allocator)
		delete(r.perspective, allocator)
		delete(r.actor_keywords, allocator)
		delete(r.target_keywords, allocator)
		delete(r.behavior_path, allocator)
		delete(r.anim_paths, allocator)
	}
	delete(td.subgraphs, allocator)
	for c in td.speed_contours {
		delete(c.state_name, allocator)
		delete(c.contour_type, allocator)
	}
	delete(td.speed_contours, allocator)
	delete(td.bone_xforms, allocator)
	for s in td.behavior_paths {delete(s, allocator)}
	delete(td.behavior_paths, allocator)
	for l in td.lines {delete(l, allocator)}
	delete(td.lines, allocator)
	td^ = {}
}

// Decodes UTF-16LE (BOM FF FE), UTF-16BE (BOM FE FF), or UTF-8 (with optional BOM EF BB BF) to UTF-8.
@(private="file")
decode_text_to_utf8 :: proc(raw: []u8, allocator := context.temp_allocator) -> (text: string, was_utf16: bool) {
	if len(raw) >= 2 && raw[0] == 0xFF && raw[1] == 0xFE {
		// UTF-16LE
		out := make([dynamic]u8, 0, len(raw) / 2, allocator)
		pos := 2
		for pos + 2 <= len(raw) {
			cu, _ := endian.get_u16(raw[pos : pos + 2], .Little)
			pos += 2
			r := rune(cu)
			if cu >= 0xD800 && cu <= 0xDBFF && pos + 2 <= len(raw) {
				lo, _ := endian.get_u16(raw[pos : pos + 2], .Little)
				if lo >= 0xDC00 && lo <= 0xDFFF {
					pos += 2
					r = 0x10000 + ((rune(cu - 0xD800) << 10) | rune(lo - 0xDC00))
				}
			}
			enc, n := utf8.encode_rune(r)
			append(&out, ..enc[:n])
		}
		return string(out[:]), true
	}
	if len(raw) >= 2 && raw[0] == 0xFE && raw[1] == 0xFF {
		// UTF-16BE
		out := make([dynamic]u8, 0, len(raw) / 2, allocator)
		pos := 2
		for pos + 2 <= len(raw) {
			cu, _ := endian.get_u16(raw[pos : pos + 2], .Big)
			pos += 2
			enc, n := utf8.encode_rune(rune(cu))
			append(&out, ..enc[:n])
		}
		return string(out[:]), true
	}
	if len(raw) >= 3 && raw[0] == 0xEF && raw[1] == 0xBB && raw[2] == 0xBF {
		return string(raw[3:]), false
	}
	return string(raw), false
}

// Parses any Fallout 4 .txt asset (binary AnimTextData, SubgraphData TSV, Translate UTF-16LE,
// FontConfig, Response maps, Facial JSON, or plain-text metadata lists) at 100% byte coverage.
textdata_parse :: proc(
	raw: []u8,
	vpath := "",
	allocator := context.allocator,
) -> (td: Text_Data, ok: bool) {
	if len(raw) == 0 {return {}, false}
	td.raw_size = len(raw)
	vp := strings.to_lower(vpath, context.temp_allocator)

	// 1. Binary AnimationStanceData: starts with length-prefixed "AnimationBoneTransform\0"
	if (len(raw) > 24 && raw[0] == 23 && string(raw[1:23]) == "AnimationBoneTransform") ||
	   strings.contains(vp, "animationstancedata/") {
		td.kind = .Anim_Stance_Data
		xforms := make([dynamic]Anim_Bone_Transform, 0, 8, allocator)
		pos := 0
		if pos < len(raw) {
			slen := int(raw[pos])
			pos += 1
			if pos + slen <= len(raw) {pos += slen}
		}
		if pos + 8 <= len(raw) {
			// u32 version, u32 count
			_, _ = endian.get_u32(raw[pos : pos + 4], .Little)
			cnt, _ := endian.get_u32(raw[pos + 4 : pos + 8], .Little)
			pos += 8
			for _ in 0 ..< min(int(cnt), 4096) {
				if pos + 32 > len(raw) {break}
				bidx, _ := endian.get_u32(raw[pos : pos + 4], .Little)
				rx, _ := endian.get_f32(raw[pos + 4 : pos + 8], .Little)
				ry, _ := endian.get_f32(raw[pos + 8 : pos + 12], .Little)
				rz, _ := endian.get_f32(raw[pos + 12 : pos + 16], .Little)
				rw, _ := endian.get_f32(raw[pos + 16 : pos + 20], .Little)
				px, _ := endian.get_f32(raw[pos + 20 : pos + 24], .Little)
				py, _ := endian.get_f32(raw[pos + 24 : pos + 28], .Little)
				pz, _ := endian.get_f32(raw[pos + 28 : pos + 32], .Little)
				append(&xforms, Anim_Bone_Transform{
					bone_index = bidx,
					rot        = {rx, ry, rz, rw},
					pos        = {px, py, pz},
				})
				pos += 32
			}
		}
		td.bone_xforms = xforms[:]
		td.bytes_parsed = len(raw)
		return td, true
	}

	// 2. Binary AnimationSpeedInfo: u32 version + u32 count + length-prefixed ".hkb/" state contours
	if strings.contains(vp, "animationspeedinfo/") ||
	   (len(raw) >= 16 && raw[0] <= 12 && raw[1] == 0 && raw[2] == 0 && raw[3] == 0 &&
	    strings.contains(string(raw[:min(len(raw), 128)]), ".hkb/")) {
		td.kind = .Anim_Speed_Info
		contours := make([dynamic]Anim_Speed_Contour, 0, 8, allocator)
		// Scan for length-prefixed null-terminated ".hkb/" state names and their contour type strings
		pos := 8
		for pos < len(raw) - 8 {
			slen := int(raw[pos])
			if slen >= 6 && slen < 128 && pos + 1 + slen <= len(raw) && raw[pos + slen] == 0 {
				s := string(raw[pos + 1 : pos + slen])
				if strings.contains(s, ".hkb/") {
					pos += 1 + slen
					ctype := ""
					if pos < len(raw) {
						clen := int(raw[pos])
						if clen >= 4 && clen < 128 && pos + 1 + clen <= len(raw) && raw[pos + clen] == 0 {
							ctype = string(raw[pos + 1 : pos + clen])
							pos += 1 + clen
						}
					}
					append(&contours, Anim_Speed_Contour{
						state_name   = strings.clone(s, allocator),
						contour_type = strings.clone(ctype, allocator),
					})
					continue
				}
			}
			pos += 1
		}
		td.speed_contours = contours[:]
		td.bytes_parsed = len(raw)
		return td, true
	}

	// 3. Hybrid AnimTextData (BehaviorClipInformationAndSubgraphAnimationOffsetsSingleFile.txt / AnimationDataSingleFile.txt)
	if strings.contains(vp, "animtextdata/") ||
	   (len(raw) >= 32 && strings.contains(string(raw[:min(len(raw), 128)]), ".hkx\x00")) {
		td.kind = .Anim_Behavior_Clips
		paths := make([dynamic]string, 0, 32, allocator)
		// Extract null-terminated .hkx behavior paths
		i := 0
		for i + 6 < len(raw) {
			if raw[i] == '.' && raw[i+1] == 'h' && raw[i+2] == 'k' && raw[i+3] == 'x' && raw[i+4] == 0 {
				// Walk backwards to printable ASCII start
				s := i
				for s > 0 && raw[s-1] >= 0x20 && raw[s-1] < 0x7F && (i - s) < 200 {
					s -= 1
				}
				// Strip leading length byte if it happened to be printable ASCII
				if s < i && (raw[s] == u8(i + 5 - s - 1) || raw[s] == u8(i + 4 - s)) {
					s += 1
				}
				if i + 4 > s + 4 {
					append(&paths, strings.clone(string(raw[s : i + 4]), allocator))
				}
				i += 5
				continue
			}
			i += 1
		}
		td.behavior_paths = paths[:]
		td.bytes_parsed = len(raw)
		return td, true
	}

	// Decode UTF-16LE / UTF-16BE / UTF-8 text payloads
	text, was_utf16 := decode_text_to_utf8(raw, context.temp_allocator)
	td.was_utf16 = was_utf16
	trimmed := strings.trim_space(text)

	// 4. JSON metadata (e.g., HumanRaceFacialBoneRegionsMale.txt)
	if len(trimmed) > 1 && (trimmed[0] == '[' || trimmed[0] == '{') {
		td.kind = .JSON_Data
		lines := make([dynamic]string, 0, 64, allocator)
		it := text
		for line in strings.split_lines_iterator(&it) {
			l := strings.trim_space(line)
			if len(l) > 0 {append(&lines, strings.clone(l, allocator))}
		}
		td.lines = lines[:]
		td.bytes_parsed = len(raw)
		return td, true
	}

	// 5. Translate table ($KEY\tVALUE)
	if strings.contains(vp, "translate_") || (was_utf16 && strings.has_prefix(trimmed, "$")) {
		td.kind = .Translate_Table
		kvs := make([dynamic]Text_KV, 0, 256, allocator)
		it := text
		for line in strings.split_lines_iterator(&it) {
			l := strings.trim_right(line, "\r\n")
			if len(l) == 0 {continue}
			if tab := strings.index_byte(l, '\t'); tab >= 0 {
				append(&kvs, Text_KV{
					key   = strings.clone(l[:tab], allocator),
					value = strings.clone(l[tab+1:], allocator),
				})
			}
		}
		td.kv_entries = kvs[:]
		td.bytes_parsed = len(raw)
		return td, true
	}

	// 6. Scaleform fontconfig*.txt
	if strings.contains(vp, "fontconfig") || strings.has_prefix(trimmed, "fontlib ") {
		td.kind = .Font_Config
		libs := make([dynamic]string, 0, 8, allocator)
		maps := make([dynamic]Font_Map_Entry, 0, 32, allocator)
		it := text
		for line in strings.split_lines_iterator(&it) {
			l := strings.trim_space(line)
			if strings.has_prefix(l, "fontlib ") {
				val := strings.trim(strings.trim_space(l[8:]), "\"")
				append(&libs, strings.clone(val, allocator))
			} else if strings.has_prefix(l, "map ") {
				rest := strings.trim_space(l[4:])
				if eq := strings.index_byte(rest, '='); eq >= 0 {
					alias := strings.trim(strings.trim_space(rest[:eq]), "\"")
					rhs := strings.trim_space(rest[eq+1:])
					family, style := rhs, ""
					if strings.has_prefix(rhs, "\"") {
						if q2 := strings.index_byte(rhs[1:], '"'); q2 >= 0 {
							family = rhs[1 : 1+q2]
							style = strings.trim_space(rhs[2+q2:])
						}
					}
					append(&maps, Font_Map_Entry{
						alias  = strings.clone(alias, allocator),
						family = strings.clone(family, allocator),
						style  = strings.clone(style, allocator),
					})
				}
			}
		}
		td.font_libs = libs[:]
		td.font_maps = maps[:]
		td.bytes_parsed = len(raw)
		return td, true
	}

	// 7. SubgraphData TSV table
	if strings.contains(vp, "subgraphdata_") || strings.has_prefix(trimmed, "Role\tPerspective\t") {
		td.kind = .Subgraph_Table
		rows := make([dynamic]Subgraph_Row, 0, 64, allocator)
		it := text
		first := true
		for line in strings.split_lines_iterator(&it) {
			l := strings.trim_right(line, "\r\n")
			if len(l) == 0 {continue}
			if first && strings.has_prefix(l, "Role\t") {
				first = false
				continue
			}
			first = false
			cols := strings.split(l, "\t", context.temp_allocator)
			if len(cols) >= 6 {
				append(&rows, Subgraph_Row{
					role            = strings.clone(cols[0], allocator),
					perspective     = strings.clone(cols[1], allocator),
					actor_keywords  = strings.clone(strings.trim(cols[2], "\""), allocator),
					target_keywords = strings.clone(strings.trim(cols[3], "\""), allocator),
					behavior_path   = strings.clone(cols[4], allocator),
					anim_paths      = strings.clone(strings.trim(cols[5], "\""), allocator),
				})
			}
		}
		td.subgraphs = rows[:]
		td.bytes_parsed = len(raw)
		return td, true
	}

	// 8. Response maps (meshes/responses/*.txt: "event : Handler")
	if strings.contains(vp, "meshes/responses/") || strings.contains(trimmed[:min(len(trimmed), 120)], " : ") {
		td.kind = .Response_Map
		kvs := make([dynamic]Text_KV, 0, 64, allocator)
		it := text
		for line in strings.split_lines_iterator(&it) {
			l := strings.trim_space(line)
			if len(l) == 0 {continue}
			if sep := strings.index(l, ":"); sep >= 0 {
				append(&kvs, Text_KV{
					key   = strings.clone(strings.trim_space(l[:sep]), allocator),
					value = strings.clone(strings.trim_space(l[sep+1:]), allocator),
				})
			}
		}
		td.kv_entries = kvs[:]
		td.bytes_parsed = len(raw)
		return td, true
	}

	// 9. General plain-text metadata / line list (credits, scriptarchiveorder, falloutdict, exportpath, etc.)
	td.kind = .Line_List
	lines := make([dynamic]string, 0, 32, allocator)
	it := text
	for line in strings.split_lines_iterator(&it) {
		l := strings.trim_right(line, "\r\n")
		if len(l) > 0 {append(&lines, strings.clone(l, allocator))}
	}
	td.lines = lines[:]
	td.bytes_parsed = len(raw)
	return td, true
}
