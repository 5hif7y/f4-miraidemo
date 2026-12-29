package f4_port

import "core:c"
import "core:compress/deflate"

when ODIN_OS == .Linux {
	foreign import libz "system:z"

	@(default_calling_convention="c")
	foreign libz {
		@(link_name="uncompress")
		c_zlib_uncompress :: proc(dest: [^]u8, destLen: ^c.ulong, source: [^]u8, sourceLen: c.ulong) -> c.int ---
	}
}

// Decompresses a zlib stream directly into a pre-allocated destination slice.
// Uses native system libz on Linux for zero-copy SIMD/C speed, with pure-Odin fallback elsewhere.
zlib_decompress_into_slice :: proc(dst: []u8, src: []u8) -> (n: int, ok: bool) {
	if len(dst) == 0 {return 0, len(src) == 0}
	if len(src) == 0 {return 0, false}
	when ODIN_OS == .Linux {
		dest_len := c.ulong(len(dst))
		rc := c_zlib_uncompress(raw_data(dst), &dest_len, raw_data(src), c.ulong(len(src)))
		if rc == 0 {
			return int(dest_len), true
		}
		// Fallback to pure-Odin decoder in case of truncated/non-standard trailer
	}
	tmp := make([dynamic]u8, 0, len(dst), context.temp_allocator)
	if err := deflate.decompress_zlib(&tmp, src, len(dst), allocator = context.temp_allocator); err != nil {
		return 0, false
	}
	copy_n := min(len(tmp), len(dst))
	copy(dst[:copy_n], tmp[:copy_n])
	return copy_n, true
}

// Decompresses a zlib stream into a caller-owned dynamic buffer (cleared and resized to expected_size).
zlib_decompress_into_dyn :: proc(dst: ^[dynamic]u8, src: []u8, expected_size: int) -> bool {
	clear(dst)
	if expected_size <= 0 {return len(src) == 0}
	if len(src) == 0 {return false}
	when ODIN_OS == .Linux {
		resize(dst, expected_size)
		dest_len := c.ulong(expected_size)
		rc := c_zlib_uncompress(raw_data(dst^), &dest_len, raw_data(src), c.ulong(len(src)))
		if rc == 0 {
			resize(dst, int(dest_len))
			return true
		}
		clear(dst)
	}
	if err := deflate.decompress_zlib(dst, src, expected_size, allocator = dst.allocator); err != nil {
		clear(dst)
		return false
	}
	return true
}
