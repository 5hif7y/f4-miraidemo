package f4_port

import "core:compress/deflate"
import "core:encoding/endian"
import "core:fmt"
import "core:os"
import "core:slice"
import "core:strings"

BA2_Kind :: enum u8 {
	General, // GNRL
	DX10,    // DX10
}

BA2_Chunk :: struct {
	offset:        u64,
	packed_size:   u32,
	unpacked_size: u32,
	start_mip:     u16,
	end_mip:       u16,
}

BA2_Entry :: struct {
	name:          string,
	kind:          BA2_Kind,
	// GNRL fields
	offset:        u64,
	packed_size:   u32,
	unpacked_size: u32,
	// DX10 fields
	width:         u16,
	height:        u16,
	num_mips:      u8,
	dxgi_format:   u8,
	is_cubemap:    u16,
	chunk_start:   u32,
	chunk_count:   u16,
}

BA2_Archive :: struct {
	path:    string,
	version: u32,
	kind:    BA2_Kind,
	entries: [dynamic]BA2_Entry,
	chunks:  [dynamic]BA2_Chunk,
	index:   map[string]u32, // normalized lowercase path -> entry index
}

VFS_Location :: struct {
	archive_idx: u16,
	entry_idx:   u32,
}

VFS :: struct {
	data_dir: string,
	archives: [dynamic]BA2_Archive,
	index:    map[string]VFS_Location,
}

// Normalizes a Bethesda virtual path to lowercase with forward slashes and no leading slash.
normalize_path :: proc(path: string, allocator := context.allocator) -> string {
	s := strings.trim_space(path)
	for len(s) > 0 && (s[0] == '/' || s[0] == '\\') {s = s[1:]}
	buf := make([]u8, len(s), allocator)
	for i in 0..<len(s) {
		c := s[i]
		if c == '\\' {c = '/'}
		if c >= 'A' && c <= 'Z' {c += 32}
		buf[i] = c
	}
	return string(buf)
}

@(private="file")
read_u16le :: proc(b: []u8, off: int) -> (u16, bool) {
	if off < 0 || off + 2 > len(b) {return 0, false}
	return endian.get_u16(b[off:off+2], .Little)
}

@(private="file")
read_u32le :: proc(b: []u8, off: int) -> (u32, bool) {
	if off < 0 || off + 4 > len(b) {return 0, false}
	return endian.get_u32(b[off:off+4], .Little)
}

@(private="file")
read_u64le :: proc(b: []u8, off: int) -> (u64, bool) {
	if off < 0 || off + 8 > len(b) {return 0, false}
	return endian.get_u64(b[off:off+8], .Little)
}

@(private="file")
put_u32le :: proc(b: []u8, off: int, v: u32) {
	endian.put_u32(b[off:off+4], .Little, v)
}

// Parses a BA2 (BTDX v1/v7/v8) archive header and file table without loading payloads into RAM.
ba2_open :: proc(path: string, allocator := context.allocator) -> (ar: BA2_Archive, ok: bool) {
	f, err := os.open(path)
	if err != nil {return {}, false}
	defer os.close(f)

	size, size_err := os.file_size(f)
	if size_err != nil || size < 24 {return {}, false}

	hdr: [24]u8
	if n, rerr := os.read_at(f, hdr[:], 0); rerr != nil || n != 24 {return {}, false}
	if string(hdr[0:4]) != "BTDX" {return {}, false}

	version, _ := read_u32le(hdr[:], 4)
	if version != 1 && version != 7 && version != 8 {return {}, false}

	kind_tag := string(hdr[8:12])
	kind: BA2_Kind
	switch kind_tag {
	case "GNRL": kind = .General
	case "DX10": kind = .DX10
	case:        return {}, false
	}

	file_count, _ := read_u32le(hdr[:], 12)
	name_table_offset, _ := read_u64le(hdr[:], 16)
	if i64(name_table_offset) > size {return {}, false}

	ar.path = strings.clone(path, allocator)
	ar.version = version
	ar.kind = kind
	ar.entries = make([dynamic]BA2_Entry, 0, int(file_count), allocator)
	ar.chunks = make([dynamic]BA2_Chunk, 0, allocator)
	ar.index = make(map[string]u32, int(file_count), allocator)
	defer if !ok {ba2_destroy(&ar)}

	// Read directory table (between offset 24 and min data offset or name_table_offset).
	// For GNRL, size is exactly file_count * 36 bytes.
	// For DX10, read sequentially from file in buffered chunks.
	if kind == .General {
		table_bytes := int(file_count) * 36
		if 24 + i64(table_bytes) > size {return ar, false}
		buf := make([]u8, table_bytes, context.temp_allocator)
		if n, rerr := os.read_at(f, buf, 24); rerr != nil || n != table_bytes {return ar, false}
		for i in 0..<int(file_count) {
			off := i * 36
			data_off, _ := read_u64le(buf, off + 16)
			packed, _ := read_u32le(buf, off + 24)
			unpacked, _ := read_u32le(buf, off + 28)
			append(&ar.entries, BA2_Entry{
				kind          = .General,
				offset        = data_off,
				packed_size   = packed,
				unpacked_size = unpacked,
			})
		}
	} else {
		// DX10 table: each entry is 24 bytes + num_chunks * 24 bytes.
		// Stream in a 64 KiB read buffer starting at offset 24.
		cursor := i64(24)
		for _ in 0..<int(file_count) {
			ehdr: [24]u8
			if n, rerr := os.read_at(f, ehdr[:], cursor); rerr != nil || n != 24 {return ar, false}
			cursor += 24

			num_chunks := ehdr[13]
			height, _ := read_u16le(ehdr[:], 16)
			width, _ := read_u16le(ehdr[:], 18)
			num_mips := ehdr[20]
			dxgi_fmt := ehdr[21]
			is_cubemap, _ := read_u16le(ehdr[:], 22)

			chunk_start := u32(len(ar.chunks))
			cb_len := int(num_chunks) * 24
			if cb_len > 0 {
				cbuf := make([]u8, cb_len, context.temp_allocator)
				if n, rerr := os.read_at(f, cbuf, cursor); rerr != nil || n != cb_len {return ar, false}
				cursor += i64(cb_len)
				for c in 0..<int(num_chunks) {
					co := c * 24
					coff, _ := read_u64le(cbuf, co)
					cpack, _ := read_u32le(cbuf, co + 8)
					cunpack, _ := read_u32le(cbuf, co + 12)
					smip, _ := read_u16le(cbuf, co + 16)
					emip, _ := read_u16le(cbuf, co + 18)
					append(&ar.chunks, BA2_Chunk{
						offset        = coff,
						packed_size   = cpack,
						unpacked_size = cunpack,
						start_mip     = smip,
						end_mip       = emip,
					})
				}
			}

			append(&ar.entries, BA2_Entry{
				kind        = .DX10,
				width       = width,
				height      = height,
				num_mips    = num_mips,
				dxgi_format = dxgi_fmt,
				is_cubemap  = is_cubemap,
				chunk_start = chunk_start,
				chunk_count = u16(num_chunks),
			})
		}
	}

	// Read name table when present.
	if name_table_offset > 0 && i64(name_table_offset) < size {
		nt_size := int(size - i64(name_table_offset))
		nt_buf := make([]u8, nt_size, context.temp_allocator)
		if n, rerr := os.read_at(f, nt_buf, i64(name_table_offset)); rerr != nil || n != nt_size {
			return ar, false
		}
		pos := 0
		for i in 0..<int(file_count) {
			slen, sok := read_u16le(nt_buf, pos)
			if !sok || pos + 2 + int(slen) > len(nt_buf) {return ar, false}
			raw_name := string(nt_buf[pos+2 : pos+2+int(slen)])
			pos += 2 + int(slen)
			norm := normalize_path(raw_name, allocator)
			ar.entries[i].name = norm
			ar.index[norm] = u32(i)
		}
	}

	ok = true
	return ar, true
}

ba2_destroy :: proc(ar: ^BA2_Archive) {
	delete(ar.path)
	for e in ar.entries {delete(e.name)}
	delete(ar.entries)
	delete(ar.chunks)
	delete(ar.index)
	ar^ = {}
}

@(private="file")
build_dds_dx10_header :: proc(e: BA2_Entry, pitch_or_linear: u32) -> [148]u8 {
	hdr: [148]u8
	copy(hdr[0:4], "DDS ")
	put_u32le(hdr[:], 4, 124) // dwSize
	// DDSD_CAPS | DDSD_HEIGHT | DDSD_WIDTH | DDSD_PIXELFORMAT | DDSD_MIPMAPCOUNT | DDSD_LINEARSIZE
	put_u32le(hdr[:], 8, 0x1 | 0x2 | 0x4 | 0x1000 | 0x20000 | 0x80000)
	put_u32le(hdr[:], 12, u32(e.height))
	put_u32le(hdr[:], 16, u32(e.width))
	put_u32le(hdr[:], 20, pitch_or_linear)
	put_u32le(hdr[:], 28, max(u32(e.num_mips), 1))
	// DDS_PIXELFORMAT at offset 76: dwSize=32, dwFlags=DDPF_FOURCC (0x4), dwFourCC="DX10"
	put_u32le(hdr[:], 76, 32)
	put_u32le(hdr[:], 80, 0x4)
	copy(hdr[84:88], "DX10")
	// dwCaps at offset 108: DDSCAPS_TEXTURE | DDSCAPS_COMPLEX | DDSCAPS_MIPMAP
	caps := u32(0x1000)
	if e.num_mips > 1 || e.is_cubemap != 0 {caps |= 0x8 | 0x400000}
	put_u32le(hdr[:], 108, caps)
	if e.is_cubemap != 0 {put_u32le(hdr[:], 112, 0xFE00)} // DDSCAPS2_CUBEMAP_ALLFACES
	// DDS_HEADER_DXT10 at offset 128
	put_u32le(hdr[:], 128, u32(e.dxgi_format))
	put_u32le(hdr[:], 132, 3) // D3D10_RESOURCE_DIMENSION_TEXTURE2D
	if e.is_cubemap != 0 {put_u32le(hdr[:], 136, 0x4)} // DDS_RESOURCE_MISC_TEXTURECUBE
	put_u32le(hdr[:], 140, 1) // arraySize
	return hdr
}

// Reads and decompresses a single entry from a BA2 archive.
// For DX10 entries, prepends a standard 148-byte DDS+DX10 header.
// When max_dim > 0 on a DX10 texture, skips decompressing mip chunks strictly larger than max_dim.
ba2_extract_entry :: proc(ar: ^BA2_Archive, entry_idx: u32, allocator := context.allocator, max_dim := 0) -> (out: []u8, ok: bool) {
	if int(entry_idx) >= len(ar.entries) {return nil, false}
	e := ar.entries[entry_idx]

	f, err := os.open(ar.path)
	if err != nil {return nil, false}
	defer os.close(f)

	if e.kind == .General {
		if e.packed_size == 0 {
			buf := make([]u8, int(e.unpacked_size), allocator)
			if e.unpacked_size == 0 {return buf, true}
			if n, rerr := os.read_at(f, buf, i64(e.offset)); rerr != nil || n != int(e.unpacked_size) {
				delete(buf, allocator)
				return nil, false
			}
			return buf, true
		}

		packed := make([]u8, int(e.packed_size), context.temp_allocator)
		if n, rerr := os.read_at(f, packed, i64(e.offset)); rerr != nil || n != int(e.packed_size) {
			return nil, false
		}
		dyn := make([dynamic]u8, 0, int(e.unpacked_size), allocator)
		if derr := deflate.decompress_zlib(&dyn, packed, int(e.unpacked_size), allocator = allocator); derr != nil {
			delete(dyn)
			return nil, false
		}
		return dyn[:], true
	}

	// DX10 texture: concatenate chunks from the first chunk whose mip fits max_dim.
	c0 := int(e.chunk_start)
	c1 := c0 + int(e.chunk_count)
	if c1 > len(ar.chunks) || c0 >= c1 {return nil, false}

	start_ci := c0
	if max_dim > 0 && e.is_cubemap == 0 {
		for ci in c0..<c1 - 1 {
			sm := uint(ar.chunks[ci].start_mip)
			mw := max(1, int(e.width) >> sm)
			mh := max(1, int(e.height) >> sm)
			if mw <= max_dim && mh <= max_dim {break}
			start_ci = ci + 1
		}
	}

	skip_mip := ar.chunks[start_ci].start_mip
	adj_e := e
	if skip_mip > 0 {
		adj_e.width = u16(max(1, int(e.width) >> uint(skip_mip)))
		adj_e.height = u16(max(1, int(e.height) >> uint(skip_mip)))
		if e.num_mips > u8(skip_mip) {
			adj_e.num_mips = e.num_mips - u8(skip_mip)
		} else {
			adj_e.num_mips = 1
		}
	}

	total_payload := 0
	first_unpacked := ar.chunks[start_ci].unpacked_size
	for ci in start_ci..<c1 {
		total_payload += int(ar.chunks[ci].unpacked_size)
	}

	result := make([]u8, 148 + total_payload, allocator)
	hdr := build_dds_dx10_header(adj_e, first_unpacked)
	copy(result[0:148], hdr[:])

	dst_off := 148
	for ci in start_ci..<c1 {
		ch := ar.chunks[ci]
		if ch.packed_size == 0 {
			if n, rerr := os.read_at(f, result[dst_off:dst_off+int(ch.unpacked_size)], i64(ch.offset));
				rerr != nil || n != int(ch.unpacked_size) {
				delete(result, allocator)
				return nil, false
			}
		} else {
			packed := make([]u8, int(ch.packed_size), context.temp_allocator)
			if n, rerr := os.read_at(f, packed, i64(ch.offset)); rerr != nil || n != int(ch.packed_size) {
				delete(result, allocator)
				return nil, false
			}
			tmp := make([dynamic]u8, 0, int(ch.unpacked_size), context.temp_allocator)
			if derr := deflate.decompress_zlib(&tmp, packed, int(ch.unpacked_size), allocator = context.temp_allocator); derr != nil {
				delete(result, allocator)
				return nil, false
			}
			copy(result[dst_off:dst_off+len(tmp)], tmp[:])
		}
		dst_off += int(ch.unpacked_size)
	}

	return result, true
}

// Mounts all Fallout4*.ba2 archives in <install_dir>/Data in deterministic order.
vfs_init :: proc(install_dir: string, allocator := context.allocator) -> (v: VFS, ok: bool) {
	data_dir := fmt.tprintf("%s/Data", install_dir)
	if !os.exists(data_dir) {return {}, false}

	v.data_dir = strings.clone(data_dir, allocator)
	v.archives = make([dynamic]BA2_Archive, 0, 32, allocator)
	v.index = make(map[string]VFS_Location, 1024, allocator)
	defer if !ok {vfs_destroy(&v)}

	entries, derr := os.read_all_directory_by_path(data_dir, context.temp_allocator)
	if derr != nil {return v, false}

	ba2_paths := make([dynamic]string, 0, 32, context.temp_allocator)
	for fi in entries {
		if fi.type == .Directory {continue}
		low := strings.to_lower(fi.name, context.temp_allocator)
		if !strings.has_suffix(low, ".ba2") {continue}
		// Mount base Fallout4 archives first; DLC archives follow alphabetically.
		append(&ba2_paths, fmt.tprintf("%s/%s", data_dir, fi.name))
	}
	slice.sort(ba2_paths[:])

	for p in ba2_paths {
		ar, aok := ba2_open(p, allocator)
		if !aok {continue}
		ar_idx := u16(len(v.archives))
		append(&v.archives, ar)
		for k, eidx in v.archives[ar_idx].index {
			v.index[k] = VFS_Location{archive_idx = ar_idx, entry_idx = eidx}
		}
	}

	ok = true
	return v, true
}

vfs_destroy :: proc(v: ^VFS) {
	delete(v.data_dir)
	delete(v.index)
	for &ar in v.archives {ba2_destroy(&ar)}
	delete(v.archives)
	v^ = {}
}

// Reads a virtual path (e.g. "strings/fallout4_en.strings"), preferring loose files in Data/.
// When max_dim > 0 on a DX10 texture, skips decompressing oversized mip chunks.
vfs_read :: proc(v: ^VFS, virtual_path: string, allocator := context.allocator, max_dim := 0) -> (data: []u8, ok: bool) {
	norm := normalize_path(virtual_path, context.temp_allocator)

	// Loose file override in Data/.
	loose := fmt.tprintf("%s/%s", v.data_dir, norm)
	if os.exists(loose) {
		if bytes, err := os.read_entire_file_from_path(loose, allocator); err == nil {
			return bytes, true
		}
	}

	loc, found := v.index[norm]
	if !found {return nil, false}
	return ba2_extract_entry(&v.archives[loc.archive_idx], loc.entry_idx, allocator, max_dim)
}

vfs_has :: proc(v: ^VFS, virtual_path: string) -> bool {
	norm := normalize_path(virtual_path, context.temp_allocator)
	if norm in v.index {return true}
	return os.exists(fmt.tprintf("%s/%s", v.data_dir, norm))
}
