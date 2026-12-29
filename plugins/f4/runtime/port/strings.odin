package f4_port

import "base:runtime"
import "core:encoding/endian"
import "core:fmt"
import "core:strings"

Strings_Table :: struct {
	entries:   map[u32]string,
	blobs:     [dynamic][]u8, // backing buffers owned by the table
	allocator: runtime.Allocator,
}

strings_init :: proc(allocator := context.allocator) -> Strings_Table {
	return Strings_Table{
		entries   = make(map[u32]string, 4096, allocator),
		blobs     = make([dynamic][]u8, 0, 8, allocator),
		allocator = allocator,
	}
}

strings_destroy :: proc(st: ^Strings_Table) {
	alloc := st.allocator
	if alloc.procedure == nil {alloc = context.allocator}
	delete(st.entries)
	for b in st.blobs {delete(b, alloc)}
	delete(st.blobs)
	st^ = {}
}

// Parses a Bethesda .strings (length_prefixed = false) or .dlstrings/.ilstrings
// (length_prefixed = true) buffer. Takes ownership of `buf` when `take_ownership` is true.
strings_load_buffer :: proc(
	st: ^Strings_Table,
	buf: []u8,
	length_prefixed: bool,
	take_ownership := false,
) -> (loaded: int, ok: bool) {
	if len(buf) < 8 {return 0, false}
	count, _ := endian.get_u32(buf[0:4], .Little)
	data_size, _ := endian.get_u32(buf[4:8], .Little)
	dir_end := 8 + int(count) * 8
	if dir_end > len(buf) {return 0, false}
	data_end := min(dir_end + int(data_size), len(buf))
	data := buf[dir_end:data_end]

	if take_ownership {append(&st.blobs, buf)}

	for i in 0..<int(count) {
		doff := 8 + i * 8
		id, _ := endian.get_u32(buf[doff:doff+4], .Little)
		rel, _ := endian.get_u32(buf[doff+4:doff+8], .Little)
		if int(rel) >= len(data) {continue}

		if length_prefixed {
			if int(rel) + 4 > len(data) {continue}
			slen, _ := endian.get_u32(data[rel:rel+4], .Little)
			start := int(rel) + 4
			end := min(start + int(slen), len(data))
			if end > start && data[end-1] == 0 {end -= 1}
			st.entries[id] = string(data[start:end])
		} else {
			start := int(rel)
			end := start
			for end < len(data) && data[end] != 0 {end += 1}
			st.entries[id] = string(data[start:end])
		}
		loaded += 1
	}
	return loaded, true
}

// Loads Fallout4_<lang>.{strings,dlstrings,ilstrings} from VFS.
strings_load_from_vfs :: proc(
	st: ^Strings_Table,
	vfs: ^VFS,
	plugin_stem := "fallout4",
	lang := "en",
	allocator := context.allocator,
) -> int {
	total := 0
	Spec :: struct {
		ext:             string,
		length_prefixed: bool,
	}
	specs := [3]Spec{
		{"strings", false},
		{"dlstrings", true},
		{"ilstrings", true},
	}

	// Try requested language first, then fallback to common Fallout 4 localizations.
	langs := [?]string{lang, "en", "es", "esmx", "fr", "de", "it", "ptbr", "ru", "ja"}
	chosen := ""
	for l in langs {
		probe := fmt.tprintf("strings/%s_%s.%s", plugin_stem, l, "strings")
		if vfs_has(vfs, probe) {
			chosen = l
			break
		}
	}
	if chosen == "" {return 0}

	for sp in specs {
		vpath := fmt.tprintf("strings/%s_%s.%s", plugin_stem, chosen, sp.ext)
		buf, ok := vfs_read(vfs, vpath, allocator)
		if !ok {continue}
		n, pok := strings_load_buffer(st, buf, sp.length_prefixed, take_ownership = true)
		if !pok {
			delete(buf, allocator)
			continue
		}
		total += n
	}
	return total
}

strings_lookup :: proc(st: ^Strings_Table, id: u32) -> (string, bool) {
	if id == 0 {return "", false}
	return st.entries[id]
}
