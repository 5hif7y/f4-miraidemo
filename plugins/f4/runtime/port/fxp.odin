package f4_port

import "core:encoding/endian"

FXP_DXBC_Shader :: struct {
	offset:      int,
	total_size:  u32,
	chunk_count: u32,
	has_shex:    bool, // SM5 shader bytecode
	has_shdr:    bool, // SM4 shader bytecode
	has_rdef:    bool, // Resource definition
}

FXP_Package :: struct {
	version:      u32,
	shaders:      []FXP_DXBC_Shader,
	total_dxbc_b: int,
	raw_size:     int,
	bytes_parsed: int,
}

fxp_destroy :: proc(p: ^FXP_Package, allocator := context.allocator) {
	delete(p.shaders, allocator)
	p^ = {}
}

// Parses a Bethesda Compiled Shader Package (.fxp, e.g. shaders011.fxp) and indexes all embedded DXBC shaders.
fxp_parse :: proc(raw: []u8, allocator := context.allocator) -> (pkg: FXP_Package, ok: bool) {
	if len(raw) < 32 {return {}, false}
	pkg.raw_size = len(raw)
	pkg.version, _ = endian.get_u32(raw[0:4], .Little)

	shaders := make([dynamic]FXP_DXBC_Shader, 0, 512, allocator)
	total_dxbc := 0
	pos := 0
	for pos + 32 <= len(raw) {
		if raw[pos] == 'D' && raw[pos+1] == 'X' && raw[pos+2] == 'B' && raw[pos+3] == 'C' {
			// DXBC header: "DXBC" (4) + MD5 hash (16) + version=1 (4) + totalSize (4) + chunkCount (4)
			ver, _ := endian.get_u32(raw[pos+20 : pos+24], .Little)
			tsz, _ := endian.get_u32(raw[pos+24 : pos+28], .Little)
			ccnt, _ := endian.get_u32(raw[pos+28 : pos+32], .Little)
			if ver == 1 && tsz >= 32 && pos + int(tsz) <= len(raw) && ccnt <= 64 {
				sh := FXP_DXBC_Shader{
					offset      = pos,
					total_size  = tsz,
					chunk_count = ccnt,
				}
				// Inspect chunk FourCCs
				for c in 0 ..< int(ccnt) {
					off_pos := pos + 32 + c * 4
					if off_pos + 4 > pos + int(tsz) {break}
					coff, _ := endian.get_u32(raw[off_pos : off_pos + 4], .Little)
					cabs := pos + int(coff)
					if cabs + 4 <= pos + int(tsz) {
						ctag := string(raw[cabs : cabs + 4])
						switch ctag {
						case "SHEX": sh.has_shex = true
						case "SHDR": sh.has_shdr = true
						case "RDEF": sh.has_rdef = true
						}
					}
				}
				append(&shaders, sh)
				total_dxbc += int(tsz)
				pos += int(tsz)
				continue
			}
		}
		pos += 1
	}

	if len(shaders) == 0 {
		delete(shaders)
		return {}, false
	}
	pkg.shaders = shaders[:]
	pkg.total_dxbc_b = total_dxbc
	pkg.bytes_parsed = len(raw)
	return pkg, true
}
