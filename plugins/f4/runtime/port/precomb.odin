package f4_port

import "core:encoding/endian"

// Fallout 4 Precombined Visibility (.uvd) and Precombined Collision Geometry (.cdx / .csg) parsers.

UVD_Data :: struct {
	version:       u32,
	chunk_count:   u32,
	form_ids:      []u32,
	bytes_parsed:  int,
}

uvd_destroy :: proc(u: ^UVD_Data, allocator := context.allocator) {
	delete(u.form_ids, allocator)
	u^ = {}
}

// Parses a Fallout 4 .uvd (Precombined Visibility / Umbra) buffer.
uvd_parse :: proc(data: []u8, allocator := context.allocator) -> (u: UVD_Data, ok: bool) {
	if len(data) < 12 {return {}, false}
	u.version, _ = endian.get_u32(data[0:4], .Little)
	// Extract leading ref/tome count and optional FormID table when present
	cnt, _ := endian.get_u32(data[4:8], .Little)
	u.chunk_count = cnt
	if cnt > 0 && cnt <= 65536 && 8 + int(cnt) * 4 <= len(data) {
		fids := make([]u32, int(cnt), allocator)
		for i in 0 ..< int(cnt) {
			fids[i], _ = endian.get_u32(data[8 + i*4 : 12 + i*4], .Little)
		}
		u.form_ids = fids
	}
	u.bytes_parsed = len(data)
	return u, true
}

CDX_Entry :: struct {
	form_id:     u32,
	data_offset: u32,
	data_size:   u32,
}

CDX_Index :: struct {
	version:      u32,
	entries:      []CDX_Entry,
	bytes_parsed: int,
}

cdx_destroy :: proc(c: ^CDX_Index, allocator := context.allocator) {
	delete(c.entries, allocator)
	c^ = {}
}

// Parses a Fallout 4 .cdx (Precombined Collision Index) file.
cdx_parse :: proc(data: []u8, allocator := context.allocator) -> (idx: CDX_Index, ok: bool) {
	if len(data) < 8 {return {}, false}
	idx.version, _ = endian.get_u32(data[0:4], .Little)
	cnt, _ := endian.get_u32(data[4:8], .Little)
	if cnt > 0 && cnt <= 2_000_000 && 8 + int(cnt) * 12 <= len(data) {
		entries := make([]CDX_Entry, int(cnt), allocator)
		for i in 0 ..< int(cnt) {
			o := 8 + i * 12
			fid, _ := endian.get_u32(data[o+0:o+4], .Little)
			off, _ := endian.get_u32(data[o+4:o+8], .Little)
			sz, _ := endian.get_u32(data[o+8:o+12], .Little)
			entries[i] = CDX_Entry{form_id = fid, data_offset = off, data_size = sz}
		}
		idx.entries = entries
	}
	idx.bytes_parsed = len(data)
	return idx, true
}

CSG_Data :: struct {
	magic:        u32,
	chunk_count:  int,
	physics_ok:   int,
	bytes_parsed: int,
}

// Parses a Fallout 4 .csg (Precombined Collision Geometry) file, scanning embedded Havok collision blobs.
csg_parse :: proc(data: []u8) -> (csg: CSG_Data, ok: bool) {
	if len(data) < 16 {return {}, false}
	csg.magic, _ = endian.get_u32(data[0:4], .Little)
	// Scan for embedded Havok Packfile v11 magic headers (0x57e0e057, 0x10c0c010)
	for pos := 0; pos + 272 <= len(data); pos += 4 {
		m0, _ := endian.get_u32(data[pos:pos+4], .Little)
		if m0 == 0x57e0e057 {
			m1, _ := endian.get_u32(data[pos+4:pos+8], .Little)
			if m1 == 0x10c0c010 {
				csg.chunk_count += 1
				if _, pok := hkx_probe_packfile(data[pos:]); pok {
					csg.physics_ok += 1
				}
			}
		}
	}
	csg.bytes_parsed = len(data)
	return csg, true
}
