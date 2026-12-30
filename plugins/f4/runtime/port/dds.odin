package f4_port

import "core:encoding/endian"
import "core:math"

DDS_MAGIC :: u32(0x2053_4444) // "DDS "

DDS_Format :: enum u8 {
	Unknown,
	R8,
	RG8,
	RGBA8,
	BGRA8,
	RGBA16F,
	BC1,
	BC2,
	BC3,
	BC4,
	BC5,
	BC6H,
	BC7,
}

DDS_Header_Info :: struct {
	width:       int,
	height:      int,
	mip_count:   int,
	format:      DDS_Format,
	srgb:        bool,
	data_offset: int,
}

dds_parse_header :: proc(data: []u8) -> (info: DDS_Header_Info, ok: bool) {
	if len(data) < 128 {return {}, false}
	magic, _ := endian.get_u32(data[0:4], .Little)
	if magic != DDS_MAGIC {return {}, false}
	hdr_size, _ := endian.get_u32(data[4:8], .Little)
	if hdr_size != 124 {return {}, false}

	height, _ := endian.get_u32(data[12:16], .Little)
	width, _ := endian.get_u32(data[16:20], .Little)
	mips, _ := endian.get_u32(data[28:32], .Little)
	if width == 0 || height == 0 || width > 16384 || height > 16384 {return {}, false}
	if mips == 0 {mips = 1}

	pf_flags, _ := endian.get_u32(data[80:84], .Little)
	fourcc, _ := endian.get_u32(data[84:88], .Little)
	rgb_bits, _ := endian.get_u32(data[88:92], .Little)
	r_mask, _ := endian.get_u32(data[92:96], .Little)

	info.width = int(width)
	info.height = int(height)
	info.mip_count = int(mips)
	info.data_offset = 128

	if (pf_flags & 0x4) != 0 { // DDPF_FOURCC
		switch fourcc {
		case 0x3154_5844: info.format = .BC1 // DXT1
		case 0x3354_5844: info.format = .BC2 // DXT3
		case 0x3554_5844: info.format = .BC3 // DXT5
		case 0x3149_5441, 0x5534_4342: info.format = .BC4 // ATI1 / BC4U
		case 0x3249_5441, 0x5535_4342: info.format = .BC5 // ATI2 / BC5U
		case 0x3031_5844: // DX10
			if len(data) < 148 {return {}, false}
			dxgi, _ := endian.get_u32(data[128:132], .Little)
			info.data_offset = 148
			switch dxgi {
			case 10: info.format = .RGBA16F
			case 28: info.format = .RGBA8
			case 29: info.format = .RGBA8; info.srgb = true
			case 49: info.format = .RG8
			case 61, 65: info.format = .R8
			case 87: info.format = .BGRA8
			case 91: info.format = .BGRA8; info.srgb = true
			case 71: info.format = .BC1
			case 72: info.format = .BC1; info.srgb = true
			case 74: info.format = .BC2
			case 75: info.format = .BC2; info.srgb = true
			case 77: info.format = .BC3
			case 78: info.format = .BC3; info.srgb = true
			case 80, 81: info.format = .BC4
			case 83, 84: info.format = .BC5
			case 95, 96: info.format = .BC6H
			case 98: info.format = .BC7
			case 99: info.format = .BC7; info.srgb = true
			case: return {}, false
			}
		case:
			return {}, false
		}
	} else if (pf_flags & 0x40) != 0 && rgb_bits == 32 { // DDPF_RGB
		if r_mask == 0x00FF_0000 {
			info.format = .BGRA8
		} else {
			info.format = .RGBA8
		}
	} else if ((pf_flags & 0x20000) != 0 || (pf_flags & 0x2) != 0) && rgb_bits == 8 { // DDPF_LUMINANCE / DDPF_ALPHA
		info.format = .R8
	} else {
		return {}, false
	}
	return info, true
}

@(private="file")
dds_mip_bytes :: proc(fmt: DDS_Format, w, h: int) -> int {
	switch fmt {
	case .R8:
		return w * h
	case .RG8:
		return w * h * 2
	case .RGBA8, .BGRA8:
		return w * h * 4
	case .RGBA16F:
		return w * h * 8
	case .BC1, .BC4:
		return max(1, (w + 3) / 4) * max(1, (h + 3) / 4) * 8
	case .BC2, .BC3, .BC5, .BC6H, .BC7:
		return max(1, (w + 3) / 4) * max(1, (h + 3) / 4) * 16
	case .Unknown:
		return 0
	}
	return 0
}

// Extracts raw GPU-ready mip level slices from a DDS buffer without CPU decoding.
// Slices start at the first mip with max(w, h) <= max_dim (if max_dim > 0).
dds_extract_mips :: proc(
	data: []u8,
	max_dim := 512,
	allocator := context.temp_allocator,
) -> (levels: [][]u8, width, height: int, format: DDS_Format, srgb: bool, ok: bool) {
	info := dds_parse_header(data) or_return
	w, h := info.width, info.height
	off := info.data_offset
	start_mip := 0

	if max_dim > 0 && info.mip_count > 1 {
		for mip in 0 ..< info.mip_count - 1 {
			if w <= max_dim && h <= max_dim {break}
			step := dds_mip_bytes(info.format, w, h)
			nw := max(1, w / 2)
			nh := max(1, h / 2)
			next_step := dds_mip_bytes(info.format, nw, nh)
			if off + step + next_step > len(data) {break}
			off += step
			w, h = nw, nh
			start_mip = mip + 1
		}
	}

	out := make([dynamic][]u8, 0, max(1, info.mip_count - start_mip), allocator)
	lw, lh := w, h
	for _ in start_mip ..< info.mip_count {
		sz := dds_mip_bytes(info.format, lw, lh)
		if sz <= 0 || off + sz > len(data) {break}
		append(&out, data[off:off+sz])
		off += sz
		if lw == 1 && lh == 1 {break}
		lw = max(1, lw / 2)
		lh = max(1, lh / 2)
	}
	if len(out) == 0 {return nil, 0, 0, .Unknown, false, false}
	return out[:], w, h, info.format, info.srgb, true
}

// Decodes a DDS texture into top-down RGBA8 pixels.
// If max_dim > 0 and the DDS contains a mipmap chain, jumps directly to the first
// mip level with max(w, h) <= max_dim to avoid unnecessary CPU decode work.
dds_decode_rgba8 :: proc(
	data: []u8,
	max_dim := 512,
	allocator := context.allocator,
) -> (pixels: []u8, width, height: int, srgb: bool, ok: bool) {
	info := dds_parse_header(data) or_return
	w, h := info.width, info.height
	off := info.data_offset

	if max_dim > 0 && info.mip_count > 1 {
		for mip in 0 ..< info.mip_count - 1 {
			_ = mip
			if w <= max_dim && h <= max_dim {break}
			step := dds_mip_bytes(info.format, w, h)
			nw := max(1, w / 2)
			nh := max(1, h / 2)
			next_step := dds_mip_bytes(info.format, nw, nh)
			if off + step + next_step > len(data) {break}
			off += step
			w = nw
			h = nh
		}
	}

	needed := dds_mip_bytes(info.format, w, h)
	if needed <= 0 || off + needed > len(data) {return nil, 0, 0, false, false}
	src := data[off : off + needed]

	pixels = make([]u8, w * h * 4, allocator)
	switch info.format {
	case .R8:
		for i in 0 ..< w * h {
			v := src[i]
			q := i * 4
			pixels[q+0], pixels[q+1], pixels[q+2], pixels[q+3] = v, v, v, 255
		}
	case .RG8:
		for i in 0 ..< w * h {
			q := i * 4
			pixels[q+0], pixels[q+1], pixels[q+2], pixels[q+3] = src[i*2], src[i*2+1], 0, 255
		}
	case .RGBA8:
		copy(pixels, src)
	case .BGRA8:
		for i := 0; i < w * h * 4; i += 4 {
			pixels[i+0] = src[i+2]
			pixels[i+1] = src[i+1]
			pixels[i+2] = src[i+0]
			pixels[i+3] = src[i+3]
		}
	case .RGBA16F:
		for i in 0 ..< w * h {
			q := i * 4
			for c in 0 ..< 4 {
				h16, _ := endian.get_u16(src[i*8+c*2 : i*8+c*2+2], .Little)
				fv := half_to_f32(h16)
				// Reinhard tonemap for HDR values > 1
				if fv > 0 {fv = fv / (1.0 + fv)}
				pixels[q+c] = u8(clamp(fv * 255.0 + 0.5, 0.0, 255.0))
			}
		}
	case .BC1:
		decode_bc_grid(src, pixels, w, h, 8, decode_bc1_block)
	case .BC2:
		decode_bc_grid(src, pixels, w, h, 16, decode_bc2_block)
	case .BC3:
		decode_bc_grid(src, pixels, w, h, 16, decode_bc3_block)
	case .BC4:
		decode_bc_grid(src, pixels, w, h, 8, decode_bc4_block)
	case .BC5:
		decode_bc_grid(src, pixels, w, h, 16, decode_bc5_block)
	case .BC6H:
		decode_bc_grid(src, pixels, w, h, 16, decode_bc7_block)
	case .BC7:
		decode_bc_grid(src, pixels, w, h, 16, decode_bc7_block)
	case .Unknown:
		delete(pixels, allocator)
		return nil, 0, 0, false, false
	}

	return pixels, w, h, info.srgb, true
}

@(private="file")
Block_Decoder :: #type proc(src: []u8, out: ^[16][4]u8)

@(private="file")
decode_bc_grid :: proc(src, dst: []u8, w, h, bpb: int, fn: Block_Decoder) {
	bw := max(1, (w + 3) / 4)
	bh := max(1, (h + 3) / 4)
	blk: [16][4]u8
	for by in 0 ..< bh {
		for bx in 0 ..< bw {
			o := (by * bw + bx) * bpb
			fn(src[o : o + bpb], &blk)
			for i in 0 ..< 16 {
				px := bx * 4 + (i & 3)
				py := by * 4 + (i >> 2)
				if px >= w || py >= h {continue}
				q := (py * w + px) * 4
				dst[q+0] = blk[i][0]
				dst[q+1] = blk[i][1]
				dst[q+2] = blk[i][2]
				dst[q+3] = blk[i][3]
			}
		}
	}
}

@(private="file")
rgb565_expand :: #force_inline proc(c: u16) -> [3]u8 {
	r := u8((c >> 11) & 31)
	g := u8((c >> 5) & 63)
	b := u8(c & 31)
	return {(r << 3) | (r >> 2), (g << 2) | (g >> 4), (b << 3) | (b >> 2)}
}

@(private="file")
decode_bc1_color :: proc(b: []u8, out: ^[16][4]u8, alpha_punch: bool) {
	c0 := u16(b[0]) | (u16(b[1]) << 8)
	c1 := u16(b[2]) | (u16(b[3]) << 8)
	p: [4][4]u8
	a := rgb565_expand(c0)
	bb := rgb565_expand(c1)
	p[0] = {a[0], a[1], a[2], 255}
	p[1] = {bb[0], bb[1], bb[2], 255}
	if c0 > c1 || !alpha_punch {
		for i in 0 ..< 3 {
			p[2][i] = u8((2 * u32(a[i]) + u32(bb[i]) + 1) / 3)
			p[3][i] = u8((u32(a[i]) + 2 * u32(bb[i]) + 1) / 3)
		}
		p[2][3] = 255
		p[3][3] = 255
	} else {
		for i in 0 ..< 3 {
			p[2][i] = u8((u32(a[i]) + u32(bb[i])) / 2)
		}
		p[2][3] = 255
		p[3] = {0, 0, 0, 0}
	}
	bits := u32(b[4]) | (u32(b[5]) << 8) | (u32(b[6]) << 16) | (u32(b[7]) << 24)
	for i in 0 ..< 16 {
		out[i] = p[(bits >> (2 * u32(i))) & 3]
	}
}

@(private="file")
decode_bc4_channel :: proc(b: []u8, dst: ^[16]u8) {
	a0, a1 := u32(b[0]), u32(b[1])
	pal: [8]u32
	pal[0], pal[1] = a0, a1
	if a0 > a1 {
		for i in 1 ..< 7 {pal[i+1] = ((7 - u32(i)) * a0 + u32(i) * a1 + 3) / 7}
	} else {
		for i in 1 ..< 5 {pal[i+1] = ((5 - u32(i)) * a0 + u32(i) * a1 + 2) / 5}
		pal[6] = 0
		pal[7] = 255
	}
	bits := u64(0)
	for i in 0 ..< 6 {bits |= u64(b[2+i]) << (8 * u64(i))}
	for i in 0 ..< 16 {dst[i] = u8(pal[(bits >> (3 * u64(i))) & 7])}
}

@(private="file")
decode_bc1_block :: proc(b: []u8, out: ^[16][4]u8) {
	decode_bc1_color(b, out, true)
}

@(private="file")
decode_bc2_block :: proc(b: []u8, out: ^[16][4]u8) {
	decode_bc1_color(b[8:16], out, false)
	for i in 0 ..< 16 {
		nib := (b[i/2] >> (4 * u8(i & 1))) & 0xF
		out[i][3] = (nib << 4) | nib
	}
}

@(private="file")
decode_bc3_block :: proc(b: []u8, out: ^[16][4]u8) {
	decode_bc1_color(b[8:16], out, false)
	alpha: [16]u8
	decode_bc4_channel(b[0:8], &alpha)
	for i in 0 ..< 16 {out[i][3] = alpha[i]}
}

@(private="file")
decode_bc4_block :: proc(b: []u8, out: ^[16][4]u8) {
	ch: [16]u8
	decode_bc4_channel(b[0:8], &ch)
	for i in 0 ..< 16 {out[i] = {ch[i], ch[i], ch[i], 255}}
}

@(private="file")
decode_bc5_block :: proc(b: []u8, out: ^[16][4]u8) {
	rx, gy: [16]u8
	decode_bc4_channel(b[0:8], &rx)
	decode_bc4_channel(b[8:16], &gy)
	for i in 0 ..< 16 {
		// Reconstruct tangent-space Z from X,Y normal channels
		nx := f32(rx[i]) / 255.0 * 2.0 - 1.0
		ny := f32(gy[i]) / 255.0 * 2.0 - 1.0
		nz := math.sqrt(max(f32(0), 1.0 - nx*nx - ny*ny))
		bz := u8(clamp((nz * 0.5 + 0.5) * 255.0, 0, 255))
		out[i] = {rx[i], gy[i], bz, 255}
	}
}

// ============================================================================
// BC7 (BPTC) block decoder (modes 0..7)
// ============================================================================

@(private="file")
BC7_BitReader :: struct {
	lo, hi: u64,
	pos:    uint,
}

@(private="file")
bc7_read :: #force_inline proc(r: ^BC7_BitReader, n: uint) -> u32 {
	if n == 0 {return 0}
	val: u64
	if r.pos < 64 {
		val = r.lo >> r.pos
		if r.pos + n > 64 {
			val |= r.hi << (64 - r.pos)
		}
	} else {
		val = r.hi >> (r.pos - 64)
	}
	r.pos += n
	return u32(val & ((u64(1) << n) - 1))
}

@(private="file", rodata)
BC7_WEIGHT2 := [4]u32{0, 21, 43, 64}
@(private="file", rodata)
BC7_WEIGHT3 := [8]u32{0, 9, 18, 27, 37, 46, 55, 64}
@(private="file", rodata)
BC7_WEIGHT4 := [16]u32{0, 4, 9, 13, 17, 21, 26, 30, 34, 38, 43, 47, 51, 55, 60, 64}

// 2-subset partition table (64 entries, 16 1-bit subset IDs packed in u16)
@(private="file", rodata)
BC7_PART2 := [64]u16{
	0xCCCC, 0x8888, 0xEEEE, 0xECC8, 0xC880, 0xFEEC, 0xFEC8, 0xEC80,
	0xC800, 0xFFEC, 0xFE80, 0xE800, 0xFFE8, 0xFF00, 0xFFF0, 0xF000,
	0xF710, 0x008E, 0x7100, 0x08CE, 0x008C, 0x7310, 0x3100, 0x8CCE,
	0x088C, 0x3110, 0x6666, 0x366C, 0x17E8, 0x0FF0, 0x718E, 0x399C,
	0xAAAA, 0xF0F0, 0x5A5A, 0x33CC, 0x3C3C, 0x55AA, 0x9696, 0xA55A,
	0x73CE, 0x13C8, 0x324C, 0x3BDC, 0x6996, 0xC33C, 0x9966, 0x0660,
	0x0272, 0x04E4, 0x4E40, 0x2720, 0xC936, 0x936C, 0x39C6, 0x639C,
	0x9336, 0x9CC6, 0x817E, 0xE718, 0xCCF0, 0x0FCC, 0x7744, 0xEE22,
}

@(private="file", rodata)
BC7_ANCHOR2 := [64]u8{
	15, 15, 15, 15, 15, 15, 15, 15, 15, 15, 15, 15, 15, 15, 15, 15,
	15,  2,  8,  2,  2,  8,  8, 15,  2,  8,  2,  2,  8,  8,  2,  2,
	15, 15,  6,  8,  2,  8, 15, 15,  2,  8,  2,  2,  2, 15, 15,  6,
	 6,  2,  6,  8, 15, 15,  2,  2, 15, 15, 15, 15, 15,  2,  2, 15,
}

// 3-subset partition table (64 entries, 16 2-bit subset IDs packed in u32)
@(private="file", rodata)
BC7_PART3 := [64]u32{
	0xAA685050, 0x6A5A5040, 0x5A5A4200, 0x5450A0A8, 0xA5A50000, 0xA0A05050, 0x5555A0A0, 0x5A5A5050,
	0xAA550000, 0xAA555500, 0xAAAA5500, 0x90909090, 0x94949494, 0xA4A4A4A4, 0xA9A59450, 0x2A0A4250,
	0xA5945040, 0x0A425054, 0xA5A5A500, 0x55A0A0A0, 0xA8A85454, 0x6A6A4040, 0xA4A45000, 0x1A1A0500,
	0x0050A4A4, 0xAAA59090, 0x14696914, 0x69691400, 0xA08585A0, 0xAA821414, 0x50A4A450, 0x6A5A0200,
	0xA9A58000, 0x5090A0A8, 0xA8A09050, 0x24242424, 0x00AA5500, 0x24924924, 0x24499224, 0x50A50A50,
	0x500AA550, 0xAAAA4444, 0x66660000, 0xA5A0A5A0, 0x50A050A0, 0x69286928, 0x44AAAA44, 0x66666600,
	0xAA444444, 0x54A854A8, 0x95809580, 0x96969600, 0xA85454A8, 0x80959580, 0xAA141414, 0x96960000,
	0xAAAA1414, 0xA05050A0, 0xA0A5A5A0, 0x96000000, 0x40804080, 0xA9A8A9A8, 0xAAAAAA44, 0x2A4A5254,
}

@(private="file", rodata)
BC7_ANCHOR3_1 := [64]u8{
	 3,  3, 15, 15,  8,  3, 15, 15,  8,  8,  6,  6,  6,  5,  3,  3,
	 3,  3,  8, 15,  3,  3,  6, 10,  5,  8,  8,  6,  8,  5, 15, 15,
	 8, 15,  3,  5,  6, 10,  8, 15, 15,  3, 15,  5, 15, 15, 15, 15,
	 3, 15,  5,  5,  5,  8,  5, 10,  5, 10,  8, 13, 15, 12,  3,  3,
}

@(private="file", rodata)
BC7_ANCHOR3_2 := [64]u8{
	15,  8,  8,  3, 15, 15,  3,  8, 15, 15, 15, 15, 15, 15, 15,  8,
	15,  8, 15,  3, 15,  8, 15,  8,  3, 15,  6, 10, 15, 15, 10,  8,
	15,  3, 15, 10, 10,  8,  9, 10,  6, 15,  8, 15,  3,  6,  6,  8,
	15,  3, 15, 15, 15, 15, 15, 15, 15, 15, 15, 15,  3, 15, 15,  8,
}

@(private="file")
BC7_Mode_Desc :: struct {
	ns:      int,  // number of subsets (1..3)
	pb:      uint, // partition bits
	rb:      uint, // rotation bits
	isb:     uint, // index selection bit
	cb:      uint, // color bits
	ab:      uint, // alpha bits
	epb:     uint, // endpoint p-bits
	spb:     uint, // shared p-bits
	ib:      uint, // primary index bits
	ib2:     uint, // secondary index bits
}

@(private="file", rodata)
BC7_MODES := [8]BC7_Mode_Desc{
	{ns=3, pb=4, rb=0, isb=0, cb=4, ab=0, epb=1, spb=0, ib=3, ib2=0}, // mode 0
	{ns=2, pb=6, rb=0, isb=0, cb=6, ab=0, epb=0, spb=1, ib=3, ib2=0}, // mode 1
	{ns=3, pb=6, rb=0, isb=0, cb=5, ab=0, epb=0, spb=0, ib=2, ib2=0}, // mode 2
	{ns=2, pb=6, rb=0, isb=0, cb=7, ab=0, epb=1, spb=0, ib=2, ib2=0}, // mode 3
	{ns=1, pb=0, rb=2, isb=1, cb=5, ab=6, epb=0, spb=0, ib=2, ib2=3}, // mode 4
	{ns=1, pb=0, rb=2, isb=0, cb=7, ab=8, epb=0, spb=0, ib=2, ib2=2}, // mode 5
	{ns=1, pb=0, rb=0, isb=0, cb=7, ab=7, epb=1, spb=0, ib=4, ib2=0}, // mode 6
	{ns=2, pb=6, rb=0, isb=0, cb=5, ab=5, epb=1, spb=0, ib=2, ib2=0}, // mode 7
}

@(private="file")
bc7_expand :: #force_inline proc(v: u32, bits: uint) -> u32 {
	return (v << (8 - bits)) | (v >> (2 * bits - 8))
}

@(private="file")
bc7_interp :: #force_inline proc(a, b, idx: u32, bits: uint) -> u8 {
	w: u32
	switch bits {
	case 2: w = BC7_WEIGHT2[idx & 3]
	case 3: w = BC7_WEIGHT3[idx & 7]
	case 4: w = BC7_WEIGHT4[idx & 15]
	}
	return u8(((64 - w) * a + w * b + 32) >> 6)
}

@(private="file")
decode_bc7_block :: proc(b: []u8, out: ^[16][4]u8) {
	lo, _ := endian.get_u64(b[0:8], .Little)
	hi, _ := endian.get_u64(b[8:16], .Little)
	if lo == 0 && (hi & 1) == 0 {
		for i in 0 ..< 16 {out[i] = {0, 0, 0, 255}}
		return
	}
	mode := 0
	for mode < 8 && ((lo >> uint(mode)) & 1) == 0 {
		mode += 1
	}
	if mode >= 8 {
		for i in 0 ..< 16 {out[i] = {0, 0, 0, 255}}
		return
	}

	r := BC7_BitReader{lo = lo, hi = hi, pos = uint(mode + 1)}
	d := BC7_MODES[mode]

	part := int(bc7_read(&r, d.pb))
	rot := bc7_read(&r, d.rb)
	isel := bc7_read(&r, d.isb)

	ep: [6][4]u32 // up to 3 subsets * 2 endpoints
	num_ep := d.ns * 2

	for ch in 0 ..< 3 {
		for i in 0 ..< num_ep {ep[i][ch] = bc7_read(&r, d.cb)}
	}
	if d.ab > 0 {
		for i in 0 ..< num_ep {ep[i][3] = bc7_read(&r, d.ab)}
	} else {
		for i in 0 ..< num_ep {ep[i][3] = 255}
	}

	cb_eff := d.cb
	ab_eff := d.ab
	if d.epb > 0 {
		for i in 0 ..< num_ep {
			p := bc7_read(&r, 1)
			ep[i][0] = (ep[i][0] << 1) | p
			ep[i][1] = (ep[i][1] << 1) | p
			ep[i][2] = (ep[i][2] << 1) | p
			if d.ab > 0 {ep[i][3] = (ep[i][3] << 1) | p}
		}
		cb_eff += 1
		if d.ab > 0 {ab_eff += 1}
	} else if d.spb > 0 {
		for s in 0 ..< d.ns {
			p := bc7_read(&r, 1)
			for k in 0 ..< 2 {
				idx := s * 2 + k
				ep[idx][0] = (ep[idx][0] << 1) | p
				ep[idx][1] = (ep[idx][1] << 1) | p
				ep[idx][2] = (ep[idx][2] << 1) | p
			}
		}
		cb_eff += 1
	}

	for i in 0 ..< num_ep {
		ep[i][0] = bc7_expand(ep[i][0], cb_eff)
		ep[i][1] = bc7_expand(ep[i][1], cb_eff)
		ep[i][2] = bc7_expand(ep[i][2], cb_eff)
		if d.ab > 0 {ep[i][3] = bc7_expand(ep[i][3], ab_eff)}
	}

	subsets: [16]int
	a1, a2 := -1, -1
	if d.ns == 2 {
		mask := BC7_PART2[part & 63]
		for i in 0 ..< 16 {subsets[i] = int((mask >> uint(i)) & 1)}
		a1 = int(BC7_ANCHOR2[part & 63])
	} else if d.ns == 3 {
		mask := BC7_PART3[part & 63]
		for i in 0 ..< 16 {subsets[i] = int((mask >> uint(i * 2)) & 3)}
		a1 = int(BC7_ANCHOR3_1[part & 63])
		a2 = int(BC7_ANCHOR3_2[part & 63])
	}

	idx1: [16]u32
	idx2: [16]u32
	for i in 0 ..< 16 {
		bits := d.ib
		if i == 0 || i == a1 || i == a2 {bits -= 1}
		idx1[i] = bc7_read(&r, bits)
	}
	if d.ib2 > 0 {
		for i in 0 ..< 16 {
			bits := d.ib2
			if i == 0 {bits -= 1}
			idx2[i] = bc7_read(&r, bits)
		}
	}

	for i in 0 ..< 16 {
		s := subsets[i]
		e0 := ep[s * 2]
		e1 := ep[s * 2 + 1]
		ci, ai := idx1[i], idx1[i]
		cbits, abits := d.ib, d.ib
		if d.ib2 > 0 {
			if isel == 0 {
				ci, cbits = idx1[i], d.ib
				ai, abits = idx2[i], d.ib2
			} else {
				ci, cbits = idx2[i], d.ib2
				ai, abits = idx1[i], d.ib
			}
		}
		px := [4]u8{
			bc7_interp(e0[0], e1[0], ci, cbits),
			bc7_interp(e0[1], e1[1], ci, cbits),
			bc7_interp(e0[2], e1[2], ci, cbits),
			d.ab > 0 ? bc7_interp(e0[3], e1[3], ai, abits) : 255,
		}
		switch rot {
		case 1: px[0], px[3] = px[3], px[0]
		case 2: px[1], px[3] = px[3], px[1]
		case 3: px[2], px[3] = px[3], px[2]
		}
		out[i] = px
	}
}
