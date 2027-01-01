package f4_port

import "core:encoding/endian"
import "core:math/bits"
import "core:mem"
import "core:os"

// ============================================================================
// Bink Video 2 (KB2g / KB2j) Software Video Decoder + Streaming Player
// Decodes Y/Cr/Cb macroblock planes and converts to RGBA (BT.601 full-range).
// ============================================================================

@(private="file")
BK2_VLC_BITS :: 9
@(private="file")
BK2_VLC_SIZE :: 1 << BK2_VLC_BITS

@(private="file")
BK2_Vlc_Entry :: struct {
	len:   u8,
	value: i32,
}

@(private="file")
BK2_Vlc :: [BK2_VLC_SIZE]BK2_Vlc_Entry

@(private="file")
BK2_Code :: struct {
	bits_str: string,
	value:    i32,
}

@(private="file")
g_bk2_vlc_ready: bool
@(private="file")
g_bk2_ac_vlc: [2]BK2_Vlc
@(private="file")
g_bk2_mv_vlc: BK2_Vlc

@(private="file")
BK2_MV_ESC :: min(i32)

@(private="file")
bk2_build_vlc :: proc(cb: []BK2_Code) -> (t: BK2_Vlc) {
	for length := u8(BK2_VLC_BITS); length >= 1; length -= 1 {
		for c in cb {
			clen := u8(len(c.bits_str))
			if clen != length {continue}
			// Bits in reading order (first char -> LSB of stream lookup)
			p: uint = 0
			for k in 0 ..< int(clen) {
				if c.bits_str[k] == '1' {
					p |= (uint(1) << uint(k))
				}
			}
			hi_count := uint(1) << uint(BK2_VLC_BITS - int(clen))
			for hi in 0 ..< hi_count {
				t[p | (hi << uint(clen))] = BK2_Vlc_Entry{len = clen, value = c.value}
			}
		}
	}
	return t
}

@(private="file")
bk2_ensure_vlcs :: proc() {
	if g_bk2_vlc_ready {return}
	g_bk2_vlc_ready = true

	cb_vlc0 := [?]BK2_Code{
		{"1", 0}, {"000", 1}, {"0010", 2}, {"001101000", 3},
		{"001101100", 4}, {"0011000", 5}, {"0011001", 6}, {"001101010", 7},
		{"00110111", 8}, {"001101001", 9}, {"001101101", 10}, {"001101011", 11},
		{"01", 12}, {"00111", 13},
	}
	cb_vlc1 := [?]BK2_Code{
		{"1", 0}, {"001", 1}, {"0000", 2}, {"0001", 3},
		{"01000", 4}, {"0100110", 5}, {"01010", 6}, {"010010", 7},
		{"0101110", 8}, {"01011110", 9}, {"01011111", 10}, {"0100111", 11},
		{"011", 12}, {"010110", 13},
	}
	mv_codes := [?]BK2_Code{
		{"1", 0}, {"011", 1}, {"00110", 2}, {"00111", 3},
		{"0001100", 4}, {"0001110", 5}, {"0001101", 6}, {"0001111", 7},
		{"0001011", -7}, {"0001001", -6}, {"0001010", -5}, {"0001000", -4},
		{"00101", -3}, {"00100", -2}, {"010", -1}, {"0000", BK2_MV_ESC},
	}
	g_bk2_ac_vlc[0] = bk2_build_vlc(cb_vlc0[:])
	g_bk2_ac_vlc[1] = bk2_build_vlc(cb_vlc1[:])
	g_bk2_mv_vlc = bk2_build_vlc(mv_codes[:])
}

// ============================================================================
// Quantization & Scan Tables
// ============================================================================

@(private="file")
BK2_INTRA_QUANT := [4][64]i32{
	{
		0, 1313, 1076, 1350, 2458, 3375, 5486, 7279, 1432, 1669, 1755, 1868, 3103, 5704, 7521, 7649, 1506,
		1630, 1808, 2127, 4303, 5052, 7797, 7020, 1181, 1672, 1950, 2016, 4303, 6049, 7091, 6097, 1843, 2625,
		3980, 4725, 6963, 9198, 11079, 9189, 2025, 3442, 4875, 4450, 6835, 7232, 10016, 9047, 5271, 8023,
		8813, 7712, 11079, 10725, 13559, 12661, 8592, 12794, 11909, 9637, 13365, 9834, 12912, 13768,
	},
	{
		0, 1561, 1279, 1606, 2923, 4014, 6524, 8657, 1703, 1985, 2087, 2222, 3690, 6783, 8944, 9096, 1791,
		1938, 2150, 2530, 5117, 6008, 9272, 8348, 1405, 1988, 2319, 2398, 5118, 7194, 8433, 7250, 2192, 3122,
		4733, 5619, 8281, 10938, 13176, 10927, 2408, 4093, 5798, 5292, 8128, 8600, 11911, 10759, 6268, 9541,
		10481, 9171, 13176, 12755, 16125, 15056, 10218, 15215, 14162, 11460, 15894, 11694, 15354, 16373,
	},
	{
		0, 1856, 1521, 1909, 3476, 4773, 7758, 10294, 2025, 2360, 2482, 2642, 4388, 8066, 10637, 10817, 2130,
		2305, 2557, 3008, 6085, 7145, 11026, 9927, 1671, 2364, 2758, 2852, 6086, 8555, 10028, 8622, 2607,
		3713, 5628, 6683, 9847, 13007, 15668, 12995, 2864, 4867, 6894, 6293, 9666, 10227, 14165, 12794, 7454,
		11346, 12464, 10906, 15668, 15168, 19175, 17905, 12151, 18094, 16841, 13629, 18901, 13907, 18259,
		19470,
	},
	{
		0, 2208, 1809, 2271, 4133, 5677, 9226, 12242, 2408, 2807, 2951, 3142, 5218, 9592, 12649, 12864, 2533,
		2741, 3041, 3578, 7236, 8497, 13112, 11806, 1987, 2811, 3280, 3391, 7238, 10174, 11926, 10254, 3100,
		4415, 6693, 7947, 11711, 15469, 18633, 15454, 3406, 5788, 8199, 7484, 11495, 12162, 16845, 15215,
		8864, 13493, 14822, 12969, 18633, 18038, 22804, 21293, 14450, 21517, 20028, 16207, 22478, 16538,
		21715, 23155,
	},
}

@(private="file")
BK2_CHROMA_QUANT := [4][64]i32{
	{
		0, 1193, 1434, 2203, 5632, 4641, 5916, 6563, 1193, 1622, 1811, 3606, 6563, 5408, 6894, 7649, 1434,
		1811, 3515, 4875, 5916, 4875, 6215, 6894, 2203, 3606, 4875, 3824, 4641, 3824, 4875, 5408, 5632, 6563,
		5916, 4641, 5632, 4641, 5916, 6563, 4641, 5408, 4875, 3824, 4641, 3824, 4875, 5408, 5916, 6894, 6215,
		4875, 5916, 4875, 6215, 6894, 6563, 7649, 6894, 5408, 6563, 5408, 6894, 7649,
	},
	{
		0, 1419, 1706, 2620, 6698, 5519, 7035, 7805, 1419, 1929, 2153, 4288, 7805, 6432, 8199, 9096, 1706,
		2153, 4180, 5798, 7035, 5798, 7390, 8199, 2620, 4288, 5798, 4548, 5519, 4548, 5798, 6432, 6698, 7805,
		7035, 5519, 6698, 5519, 7035, 7805, 5519, 6432, 5798, 4548, 5519, 4548, 5798, 6432, 7035, 8199, 7390,
		5798, 7035, 5798, 7390, 8199, 7805, 9096, 8199, 6432, 7805, 6432, 8199, 9096,
	},
	{
		0, 1688, 2028, 3116, 7965, 6563, 8367, 9282, 1688, 2294, 2561, 5099, 9282, 7649, 9750, 10817, 2028,
		2561, 4971, 6894, 8367, 6894, 8789, 9750, 3116, 5099, 6894, 5408, 6563, 5408, 6894, 7649, 7965, 9282,
		8367, 6563, 7965, 6563, 8367, 9282, 6563, 7649, 6894, 5408, 6563, 5408, 6894, 7649, 8367, 9750, 8789,
		6894, 8367, 6894, 8789, 9750, 9282, 10817, 9750, 7649, 9282, 7649, 9750, 10817,
	},
	{
		0, 2007, 2412, 3706, 9472, 7805, 9950, 11038, 2007, 2729, 3045, 6064, 11038, 9096, 11595, 12864,
		2412, 3045, 5912, 8199, 9950, 8199, 10452, 11595, 3706, 6064, 8199, 6432, 7805, 6432, 8199, 9096,
		9472, 11038, 9950, 7805, 9472, 7805, 9950, 11038, 7805, 9096, 8199, 6432, 7805, 6432, 8199, 9096,
		9950, 11595, 10452, 8199, 9950, 8199, 10452, 11595, 11038, 12864, 11595, 9096, 11038, 9096, 11595,
		12864,
	},
}

@(private="file")
BK2_INTER_QUANT := [4][64]i32{
	{
		0, 1193, 1076, 844, 1052, 914, 1225, 1492, 1193, 1391, 1254, 983, 1227, 1065, 1463, 1816, 1076, 1254,
		1161, 936, 1195, 1034, 1444, 1741, 844, 983, 936, 811, 1055, 927, 1305, 1584, 1052, 1227, 1195, 1055,
		1451, 1336, 1912, 2354, 914, 1065, 1034, 927, 1336, 1313, 1945, 2486, 1225, 1463, 1444, 1305, 1912,
		1945, 3044, 4039, 1492, 1816, 1741, 1584, 2354, 2486, 4039, 5679,
	},
	{
		0, 1419, 1279, 1003, 1252, 1087, 1457, 1774, 1419, 1654, 1491, 1169, 1459, 1267, 1739, 2159, 1279,
		1491, 1381, 1113, 1421, 1230, 1717, 2070, 1003, 1169, 1113, 965, 1254, 1103, 1552, 1884, 1252, 1459,
		1421, 1254, 1725, 1589, 2274, 2799, 1087, 1267, 1230, 1103, 1589, 1562, 2313, 2956, 1457, 1739, 1717,
		1552, 2274, 2313, 3620, 4803, 1774, 2159, 2070, 1884, 2799, 2956, 4803, 6753,
	},
	{
		0, 1688, 1521, 1193, 1488, 1293, 1732, 2110, 1688, 1967, 1773, 1391, 1735, 1507, 2068, 2568, 1521,
		1773, 1642, 1323, 1690, 1462, 2042, 2462, 1193, 1391, 1323, 1147, 1492, 1311, 1845, 2241, 1488, 1735,
		1690, 1492, 2052, 1889, 2704, 3328, 1293, 1507, 1462, 1311, 1889, 1857, 2751, 3515, 1732, 2068, 2042,
		1845, 2704, 2751, 4306, 5712, 2110, 2568, 2462, 2241, 3328, 3515, 5712, 8031,
	},
	{
		0, 2007, 1809, 1419, 1770, 1537, 2060, 2509, 2007, 2339, 2108, 1654, 2063, 1792, 2460, 3054, 1809,
		2108, 1953, 1574, 2010, 1739, 2428, 2928, 1419, 1654, 1574, 1364, 1774, 1559, 2195, 2664, 1770, 2063,
		2010, 1774, 2440, 2247, 3216, 3958, 1537, 1792, 1739, 1559, 2247, 2209, 3271, 4181, 2060, 2460, 2428,
		2195, 3216, 3271, 5120, 6793, 2509, 3054, 2928, 2664, 3958, 4181, 6793, 9550,
	},
}

@(private="file")
BK2_ZIGZAG := [64]u8{
	0, 1, 8, 16, 9, 2, 3, 10, 17, 24, 32, 25, 18, 11, 4, 5, 12, 19, 26, 33, 40, 48, 41, 34, 27, 20, 13, 6, 7,
	14, 21, 28, 35, 42, 49, 56, 57, 50, 43, 36, 29, 22, 15, 23, 30, 37, 44, 51, 58, 59, 52, 45, 38, 31, 39,
	46, 53, 60, 61, 54, 47, 55, 62, 63,
}

@(private="file")
BK2_ZORD := [16][2]int{
	{0, 0}, {0, 1}, {1, 0}, {1, 1},
	{0, 2}, {0, 3}, {1, 2}, {1, 3},
	{2, 0}, {2, 1}, {3, 0}, {3, 1},
	{2, 2}, {2, 3}, {3, 2}, {3, 3},
}

@(private="file")
BK2_ORDER4 := [4][2]int{{0, 0}, {0, 1}, {1, 0}, {1, 1}}

@(private="file")
BK2_CHROMA_PATTERN := [16]u32{0, 0, 0, 0xF, 0, 0xF, 0xF, 0xF, 0, 0xF, 0xF, 0xF, 0xF, 0xF, 0xF, 0xF}

@(private="file")
BK2_DC_ROOT := [4]i64{524288, 623487, 741455, 881744}

@(private="file")
BK2_W_B := [8]i32{52, 36, 24, 14, 8, 4, 1, 0}

@(private="file")
BK2_NO_VAL :: min(i32)
@(private="file")
BK2_NARROW :: u64(1 << 24)
@(private="file")
BK2_LIMIT_BITS :: u32(40)

// ============================================================================
// LSB-first Bit Reader
// ============================================================================

@(private="file")
BK2_Bits :: struct {
	data: []u8,
	pos:  int,
	rev:  u8,
}

@(private="file")
bk2_bits_peek :: #force_inline proc(r: ^BK2_Bits) -> u64 {
	i := r.pos >> 3
	w: u64 = 0
	if i + 8 <= len(r.data) {
		w, _ = endian.get_u64(r.data[i : i + 8], .Little)
	} else if i < len(r.data) {
		b: [8]u8
		copy(b[:], r.data[i:])
		w, _ = endian.get_u64(b[:], .Little)
	}
	return w >> uint(r.pos & 7)
}

@(private="file")
bk2_bits_bit :: #force_inline proc(r: ^BK2_Bits) -> u32 {
	i := r.pos >> 3
	b: u32 = 0
	if i < len(r.data) {
		b = (u32(r.data[i]) >> uint(r.pos & 7)) & 1
	}
	r.pos += 1
	return b
}

@(private="file")
bk2_bits_read :: #force_inline proc(r: ^BK2_Bits, n: u32) -> u32 {
	v := u32(bk2_bits_peek(r) & ((u64(1) << n) - 1))
	r.pos += int(n)
	return v
}

@(private="file")
bk2_bits_zeros :: #force_inline proc(r: ^BK2_Bits, max_n: u32) -> u32 {
	n := min(u32(bits.trailing_zeros(bk2_bits_peek(r))), max_n)
	r.pos += int(n) + (1 if n < max_n else 0)
	return n
}

@(private="file")
bk2_bits_skip :: #force_inline proc(r: ^BK2_Bits, n: u32) {
	r.pos += int(n)
}

@(private="file")
bk2_bits_align32 :: #force_inline proc(r: ^BK2_Bits) {
	r.pos = (r.pos + 31) & ~int(31)
}

@(private="file")
bk2_bits_code :: #force_inline proc(r: ^BK2_Bits, t: ^BK2_Vlc) -> (val: i32, ok: bool) {
	e := t[bk2_bits_peek(r) & ((1 << BK2_VLC_BITS) - 1)]
	if e.len == 0 {
		r.pos += 13
		return 0, false
	}
	r.pos += int(e.len)
	return e.value, true
}

// ============================================================================
// Frame, Plane, Block, Context & Scratch Data Structures
// ============================================================================

BK2_Plane :: struct {
	width:  int,
	height: int,
	px:     []u8,
}

@(private="file")
BK2_Blocks :: struct {
	bw:    int,
	dc:    []i32,
	ncoef: []u8,
	intra: []bool,
}

@(private="file")
BK2_Edge_Dirs :: struct {
	vertical:   bool,
	horizontal: bool,
}

@(private="file")
BK2_Edge_Lines :: struct {
	v: [dynamic]bool,
	h: [dynamic]bool,
}

@(private="file")
BK2_Mb_Type :: enum u8 {
	None,
	Key,
	Motion,
	Inter,
	Skip,
	Intra,
}

BK2_Video_Frame :: struct {
	width:    int,
	height:   int,
	mbw:      int,
	mbh:      int,
	planes:   [3]BK2_Plane,
	blocks:   [3]BK2_Blocks,
	qmv:      [][2]i32,
	lines:    BK2_Edge_Lines,
	mb_types: []BK2_Mb_Type,
	mb_bits:  []int,
}

@(private="file")
BK2_Ac_Pair :: struct {
	idx: u8,
	val: i32,
}

@(private="file")
BK2_Deq_Pair :: struct {
	z:   u8,
	val: i64,
}

@(private="file")
BK2_Ac_List :: struct {
	list: [dynamic]BK2_Ac_Pair,
	deq:  [dynamic]BK2_Deq_Pair,
	span: [16][2]int,
}

@(private="file")
BK2_Scratch :: struct {
	ac:        [3]BK2_Ac_List,
	grid:      [3][]i32,
	grid_wide: [3][]i64,
}

@(private="file")
BK2_Slice_Ctx :: struct {
	mbw:      int,
	y0:       int,
	q:        [dynamic]i32,
	cbp:      [dynamic]u32,
	ccbp:     [dynamic][2]u32,
	rq:       [dynamic]i32,
	icbp:     [dynamic]u32,
	iccbp:    [dynamic][2]u32,
	mv:       [dynamic][2]i32,
	qw:       int,
	bound_w:  i32,
	bound_h:  i32,
	filter_a: BK2_Edge_Dirs,
	mv_clamp: bool,
}

BK2_Video_Decoder :: struct {
	allocator: mem_Allocator,
	width:     int,
	height:    int,
	slices:    int,
	rev:       u8,
	filters:   bool,
	has_prev:  bool,
	prev:      BK2_Video_Frame,
	spare:     BK2_Video_Frame,
	scratch:   BK2_Scratch,
	ctx:       BK2_Slice_Ctx,
}

@(private="file")
mem_Allocator :: mem.Allocator

@(private="file")
bk2_frame_init :: proc(width, height: int, allocator := context.allocator) -> (f: BK2_Video_Frame) {
	pw := ((width + 31) / 32) * 32
	ph := ((height + 31) / 32) * 32
	mbw := pw / 32
	mbh := ph / 32
	f.width = width
	f.height = height
	f.mbw = mbw
	f.mbh = mbh

	f.planes[0] = {pw, ph, make([]u8, pw * ph, allocator)}
	f.planes[1] = {pw / 2, ph / 2, make([]u8, (pw / 2) * (ph / 2), allocator)}
	f.planes[2] = {pw / 2, ph / 2, make([]u8, (pw / 2) * (ph / 2), allocator)}

	bws := [3]int{pw / 8, pw / 16, pw / 16}
	bhs := [3]int{ph / 8, ph / 16, ph / 16}
	for p in 0 ..< 3 {
		n := bws[p] * bhs[p]
		f.blocks[p] = BK2_Blocks{
			bw    = bws[p],
			dc    = make([]i32, n, allocator),
			ncoef = make([]u8, n, allocator),
			intra = make([]bool, n, allocator),
		}
	}
	f.qmv = make([][2]i32, mbw * 2 * mbh * 2, allocator)
	f.lines.v = make([dynamic]bool, 0, 0, allocator)
	f.lines.h = make([dynamic]bool, 0, 0, allocator)
	f.mb_types = make([]BK2_Mb_Type, mbw * mbh, allocator)
	f.mb_bits = make([]int, mbw * mbh, allocator)
	bk2_frame_reset(&f)
	return f
}

@(private="file")
bk2_frame_reset :: proc(f: ^BK2_Video_Frame) {
	for p in 0 ..< 3 {
		for &d in f.blocks[p].dc {d = BK2_NO_VAL}
		for &c in f.blocks[p].ncoef {c = 0}
		for &in_b in f.blocks[p].intra {in_b = true}
	}
	for &m in f.qmv {m = {0, 0}}
	clear(&f.lines.v)
	clear(&f.lines.h)
	for &t in f.mb_types {t = .None}
	for &b in f.mb_bits {b = 0}
}

@(private="file")
bk2_frame_destroy :: proc(f: ^BK2_Video_Frame, allocator := context.allocator) {
	for p in 0 ..< 3 {
		delete(f.planes[p].px, allocator)
		delete(f.blocks[p].dc, allocator)
		delete(f.blocks[p].ncoef, allocator)
		delete(f.blocks[p].intra, allocator)
	}
	delete(f.qmv, allocator)
	delete(f.lines.v)
	delete(f.lines.h)
	delete(f.mb_types, allocator)
	delete(f.mb_bits, allocator)
	f^ = {}
}

@(private="file")
bk2_scratch_init :: proc(allocator := context.allocator) -> (s: BK2_Scratch) {
	sizes := [3]int{32 * 32, 16 * 16, 16 * 16}
	for p in 0 ..< 3 {
		s.ac[p].list = make([dynamic]BK2_Ac_Pair, 0, 128, allocator)
		s.ac[p].deq = make([dynamic]BK2_Deq_Pair, 0, 128, allocator)
		s.grid[p] = make([]i32, sizes[p], allocator)
		s.grid_wide[p] = make([]i64, sizes[p], allocator)
	}
	return s
}

@(private="file")
bk2_scratch_destroy :: proc(s: ^BK2_Scratch, allocator := context.allocator) {
	for p in 0 ..< 3 {
		delete(s.ac[p].list)
		delete(s.ac[p].deq)
		delete(s.grid[p], allocator)
		delete(s.grid_wide[p], allocator)
	}
	s^ = {}
}

@(private="file")
bk2_ctx_prepare :: proc(ctx: ^BK2_Slice_Ctx, mbw, y0, y1: int) {
	n := mbw * (y1 - y0)
	ctx.mbw = mbw
	ctx.y0 = y0
	ctx.qw = mbw * 2
	resize(&ctx.q, n)
	resize(&ctx.cbp, n)
	resize(&ctx.ccbp, n)
	resize(&ctx.rq, n)
	resize(&ctx.icbp, n)
	resize(&ctx.iccbp, n)
	resize(&ctx.mv, n * 4)
	for &v in ctx.q {v = BK2_NO_VAL}
	for &v in ctx.cbp {v = 0}
	for &v in ctx.ccbp {v = {0, 0}}
	for &v in ctx.rq {v = BK2_NO_VAL}
	for &v in ctx.icbp {v = 0}
	for &v in ctx.iccbp {v = {0, 0}}
	for &v in ctx.mv {v = {0, 0}}
}

@(private="file")
bk2_ctx_destroy :: proc(ctx: ^BK2_Slice_Ctx) {
	delete(ctx.q)
	delete(ctx.cbp)
	delete(ctx.ccbp)
	delete(ctx.rq)
	delete(ctx.icbp)
	delete(ctx.iccbp)
	delete(ctx.mv)
	ctx^ = {}
}

@(private="file")
bk2_median_i32 :: #force_inline proc(a, b, c: i32) -> i32 {
	return max(min(a, b), min(max(a, b), c))
}

@(private="file")
bk2_median3_i64 :: #force_inline proc(a, b, c: i64) -> i64 {
	return min(max(a + b - c, min(min(a, b), c)), max(max(a, b), c))
}

@(private="file")
bk2_ctx_mi :: #force_inline proc(ctx: ^BK2_Slice_Ctx, mbx, mby: int) -> int {
	return (mby - ctx.y0) * ctx.mbw + mbx
}

@(private="file")
bk2_ctx_qi :: #force_inline proc(ctx: ^BK2_Slice_Ctx, qx, qy: int) -> int {
	return (qy - 2 * ctx.y0) * ctx.qw + qx
}

@(private="file")
bk2_ctx_median_pred :: proc(ctx: ^BK2_Slice_Ctx, m: []i32, mbx, mby: int) -> i32 {
	i := bk2_ctx_mi(ctx, mbx, mby)
	l := mbx > 0 ? m[i - 1] : BK2_NO_VAL
	t := mby > ctx.y0 ? m[i - ctx.mbw] : BK2_NO_VAL
	if l == BK2_NO_VAL && t == BK2_NO_VAL {return 16}
	if t == BK2_NO_VAL {return l}
	if l == BK2_NO_VAL {return t}
	return bk2_median_i32(l, t, m[i - ctx.mbw - 1])
}

@(private="file")
bk2_ctx_hold :: proc(ctx: ^BK2_Slice_Ctx, mbx, mby: int, typ: BK2_Mb_Type) {
	i := bk2_ctx_mi(ctx, mbx, mby)
	if typ != .Intra {
		ctx.q[i] = bk2_ctx_median_pred(ctx, ctx.q[:], mbx, mby)
		ctx.cbp[i] = mbx > 0 ? ctx.cbp[i - 1] : 0
		ctx.ccbp[i] = mbx > 0 ? ctx.ccbp[i - 1] : [2]u32{0, 0}
	}
	if typ != .Inter {
		ctx.rq[i] = bk2_ctx_median_pred(ctx, ctx.rq[:], mbx, mby)
		ctx.icbp[i] = mbx > 0 ? ctx.icbp[i - 1] : 0
		ctx.iccbp[i] = mbx > 0 ? ctx.iccbp[i - 1] : [2]u32{0, 0}
	}
}

// ============================================================================
// Fixed-Point 8x8 Inverse DCT & Dequantization
// ============================================================================

@(private="file")
bk2_shifted :: #force_inline proc(product: i64, shift: i32) -> (res: i64, ok: bool) {
	if product == 0 {return 0, true}
	if shift < 0 {return 0, false}
	mag := u64(product < 0 ? -product : product)
	nbits := u32(64 - bits.leading_zeros(mag))
	if nbits + u32(shift) > BK2_LIMIT_BITS {return 0, false}
	return product << uint(shift), true
}

@(private="file")
bk2_dequant_dc :: #force_inline proc(level: i32, q: i32) -> (res: i64, ok: bool) {
	s := q >> 2
	if s < 0 || s > 40 {return 0, false}
	d := ((BK2_DC_ROOT[q & 3] << uint(s)) + 256) >> 9
	mag := i64(level < 0 ? -i64(level) : i64(level))
	sh, sok := bk2_shifted(mag * d, 0)
	if !sok {return 0, false}
	v := (sh + 512) >> 10
	return level < 0 ? -v : v, true
}

@(private="file")
bk2_dequant_ac :: #force_inline proc(level: i32, mult: i32, q: i32) -> (res: i64, ok: bool) {
	sh, sok := bk2_shifted(i64(level) * i64(mult), q >> 2)
	if !sok {return 0, false}
	return (sh + 0x40) >> 7, true
}

@(private="file")
bk2_idct8_i32 :: #force_inline proc(s: [8]i32) -> [8]i32 {
	t00 := s[3] + s[5]
	t01 := s[3] - s[5]
	a2 := s[2] + (s[2] >> 2)
	a6 := s[6] + (s[6] >> 2)
	t02 := a2 + (s[6] >> 1)
	t03 := (s[2] >> 1) - a6
	t0 := s[0] + s[4] + t02
	t1 := s[0] + s[4] - t02
	t2 := s[0] - s[4]
	t3 := s[1] + t00
	t4 := s[1] - t00
	t5 := t01 + s[7]
	t6 := t01 - s[7]
	t7 := t4 + (t6 - (t6 >> 2) - (t6 >> 4))
	t8 := (t4 - (t4 >> 2) - (t4 >> 4)) - t6
	t9 := (t3 + (t3 >> 2) - (t3 >> 4)) + (t5 >> 2)
	t10 := (t3 >> 2) - (t5 + (t5 >> 2) - (t5 >> 4))
	t11 := t2 + t03
	t12 := t2 - t03
	return {t0 + t9, t11 + t7, t12 + t8, t1 + t10, t1 - t10, t12 - t8, t11 - t7, t0 - t9}
}

@(private="file")
bk2_idct8_i64 :: #force_inline proc(s: [8]i64) -> [8]i64 {
	t00 := s[3] + s[5]
	t01 := s[3] - s[5]
	a2 := s[2] + (s[2] >> 2)
	a6 := s[6] + (s[6] >> 2)
	t02 := a2 + (s[6] >> 1)
	t03 := (s[2] >> 1) - a6
	t0 := s[0] + s[4] + t02
	t1 := s[0] + s[4] - t02
	t2 := s[0] - s[4]
	t3 := s[1] + t00
	t4 := s[1] - t00
	t5 := t01 + s[7]
	t6 := t01 - s[7]
	t7 := t4 + (t6 - (t6 >> 2) - (t6 >> 4))
	t8 := (t4 - (t4 >> 2) - (t4 >> 4)) - t6
	t9 := (t3 + (t3 >> 2) - (t3 >> 4)) + (t5 >> 2)
	t10 := (t3 >> 2) - (t5 + (t5 >> 2) - (t5 >> 4))
	t11 := t2 + t03
	t12 := t2 - t03
	return {t0 + t9, t11 + t7, t12 + t8, t1 + t10, t1 - t10, t12 - t8, t11 - t7, t0 - t9}
}

@(private="file")
bk2_block_pixels_i32 :: proc(dc_term: i64, ac: []BK2_Deq_Pair, out: ^[64]i32) {
	if len(ac) == 0 {
		v := i32(dc_term >> 6)
		for &x in out {x = v}
		return
	}
	out^ = {}
	out[0] = i32(dc_term)
	for p in ac {
		out[p.z] = i32(p.val)
	}
	for r in 0 ..< 8 {
		o := r * 8
		row := bk2_idct8_i32({out[o], out[o+1], out[o+2], out[o+3], out[o+4], out[o+5], out[o+6], out[o+7]})
		for c in 0 ..< 8 {out[o + c] = row[c]}
	}
	for c in 0 ..< 8 {
		col := bk2_idct8_i32({out[c], out[8+c], out[16+c], out[24+c], out[32+c], out[40+c], out[48+c], out[56+c]})
		for r in 0 ..< 8 {out[r * 8 + c] = col[r] >> 6}
	}
}

@(private="file")
bk2_block_pixels_i64 :: proc(dc_term: i64, ac: []BK2_Deq_Pair, out: ^[64]i64) {
	if len(ac) == 0 {
		v := dc_term >> 6
		for &x in out {x = v}
		return
	}
	out^ = {}
	out[0] = dc_term
	for p in ac {
		out[p.z] = p.val
	}
	for r in 0 ..< 8 {
		o := r * 8
		row := bk2_idct8_i64({out[o], out[o+1], out[o+2], out[o+3], out[o+4], out[o+5], out[o+6], out[o+7]})
		for c in 0 ..< 8 {out[o + c] = row[c]}
	}
	for c in 0 ..< 8 {
		col := bk2_idct8_i64({out[c], out[8+c], out[16+c], out[24+c], out[32+c], out[40+c], out[48+c], out[56+c]})
		for r in 0 ..< 8 {out[r * 8 + c] = col[r] >> 6}
	}
}

// ============================================================================
// Shared Bitstream Syntax & Intra Macroblocks
// ============================================================================

@(private="file")
bk2_read_dq :: proc(r: ^BK2_Bits) -> i32 {
	dq := i32(bk2_bits_zeros(r, 4))
	if dq == 3 {
		dq += i32(bk2_bits_bit(r))
	} else if dq == 4 {
		dq += i32(bk2_bits_read(r, 5)) + 1
	}
	if dq != 0 && bk2_bits_bit(r) == 1 {
		dq = -dq
	}
	return dq
}

@(private="file")
bk2_read_dc :: proc(r: ^BK2_Bits) -> i32 {
	x := bk2_bits_peek(r)
	n := min(u32(bits.trailing_zeros(~x)), 11)
	used := n + 1
	v := i32(n)
	if n >= 4 {
		m := n - 3
		v = (i32(1) << m) + i32((x >> used) & ((u64(1) << m) - 1)) + 2
		used += m
	}
	if v != 0 {
		if ((x >> used) & 1) == 1 {
			v = -v
		}
		used += 1
	}
	bk2_bits_skip(r, used)
	return v
}

@(private="file")
bk2_read_luma_cbp :: proc(r: ^BK2_Bits, prev: u32) -> u32 {
	ones := bits.count_ones(prev & 0xFFFF)
	mask: u32 = 0
	if ones >= 8 {
		ones = 16 - ones
		mask = 0xFFFF
	}
	cbp: u32 = 0
	if bk2_bits_bit(r) == 0 {
		if ones > 3 {
			cbp = bk2_bits_read(r, 16)
		} else {
			for i := u32(0); i < 16; i += 4 {
				if bk2_bits_bit(r) == 0 {
					cbp |= bk2_bits_read(r, 4) << i
				}
			}
		}
	}
	cbp ~= mask
	if !(r.rev >= 'j' && cbp == 0) && bk2_bits_bit(r) == 1 {
		cbp |= cbp << 16
	}
	return cbp
}

@(private="file")
bk2_read_chroma_cbp :: proc(r: ^BK2_Bits, prev: u32) -> u32 {
	if bk2_bits_bit(r) == 1 {
		return (prev & 0xF0000) | BK2_CHROMA_PATTERN[prev & 0xF]
	}
	cbp := bk2_bits_read(r, 4)
	if bk2_bits_bit(r) == 1 {
		cbp |= cbp << 16
	}
	return cbp
}

@(private="file")
bk2_read_ac_block :: proc(r: ^BK2_Bits, alt: bool, out: ^[dynamic]BK2_Ac_Pair) -> bool {
	cb := &g_bk2_ac_vlc[1 if alt else 0]
	idx := 1
	esc := 0
	for idx < 64 {
		skip: int
		if esc > 0 {
			esc -= 1
			skip = 0
		} else {
			code_val, ok := bk2_bits_code(r, cb)
			if !ok {return false}
			switch code_val {
			case 12:
				return true
			case 11:
				skip = int(bk2_bits_read(r, 6))
			case 13:
				esc = 6
				skip = 0
			case:
				skip = int(code_val)
			}
		}
		idx += skip
		if idx >= 64 {break}

		x := bk2_bits_peek(r)
		p := min(u32(bits.trailing_zeros(~x)), 12)
		used := p + (1 if p < 12 else 0)
		v := i32(p) + 1
		if v >= 4 {
			m := u32(v - 3)
			v = (i32(1) << m) + i32((x >> used) & ((u64(1) << m) - 1)) + 2
			used += m
		}
		if ((x >> used) & 1) == 1 {
			v = -v
		}
		bk2_bits_skip(r, used + 1)
		append(out, BK2_Ac_Pair{idx = u8(idx), val = v})
		idx += 1
	}
	return true
}

@(private="file")
bk2_ac_read :: proc(ac: ^BK2_Ac_List, r: ^BK2_Bits, cbp: u32, nblocks: int) -> bool {
	clear(&ac.list)
	for i in 0 ..< nblocks {
		start := len(ac.list)
		if (cbp & (u32(1) << uint(i))) != 0 {
			alt := ((cbp >> uint(16 + i)) & 1) != 0
			if !bk2_read_ac_block(r, alt, &ac.list) {return false}
		}
		ac.span[i] = {start, len(ac.list)}
	}
	return true
}

@(private="file")
bk2_ac_dequant :: proc(ac: ^BK2_Ac_List, mult: ^[64]i32, q: i32) -> (big: u64, ok: bool) {
	clear(&ac.deq)
	for pair in ac.list {
		z := BK2_ZIGZAG[pair.idx]
		v, dok := bk2_dequant_ac(pair.val, mult[z], q)
		if !dok {return 0, false}
		mag := u64(v < 0 ? -v : v)
		if mag > big {big = mag}
		append(&ac.deq, BK2_Deq_Pair{z = z, val = v})
	}
	return big, true
}

@(private="file")
bk2_predict_dc :: proc(b: ^BK2_Blocks, bx, by, top_by: int) -> i64 {
	has_a := bx > 0 && b.dc[by * b.bw + (bx - 1)] != BK2_NO_VAL
	a := has_a ? i64(b.dc[by * b.bw + (bx - 1)]) : 0
	if by <= top_by {
		return has_a ? a : 1024
	}
	has_b := b.dc[(by - 1) * b.bw + bx] != BK2_NO_VAL
	bv := has_b ? i64(b.dc[(by - 1) * b.bw + bx]) : 0
	has_c := bx > 0 && b.dc[(by - 1) * b.bw + (bx - 1)] != BK2_NO_VAL
	c := has_c ? i64(b.dc[(by - 1) * b.bw + (bx - 1)]) : 0

	if !has_a && !has_b {return 1024}
	if has_a && !has_b {return a}
	if !has_a && has_b {return bv}
	if !has_c {
		return min(max(a, bv), max(min(a, bv), 2 * a - bv))
	}
	return bk2_median3_i64(a, bv, c)
}

@(private="file")
bk2_decode_intra_blocks :: proc(
	r: ^BK2_Bits,
	plane: ^BK2_Plane,
	b: ^BK2_Blocks,
	ac: ^BK2_Ac_List,
	cbp: u32,
	dc_flag: bool,
	luma: bool,
	bx0, by0: int,
	q: i32,
	top_by: int,
) -> bool {
	order := luma ? BK2_ZORD[:] : BK2_ORDER4[:]
	table := luma ? &BK2_INTRA_QUANT : &BK2_CHROMA_QUANT

	deltas: [16]i32
	if dc_flag {
		for i in 0 ..< len(order) {
			deltas[i] = bk2_read_dc(r)
		}
	}
	qd := max(q, 8)
	for o, i in order {
		bx := bx0 + o[1]
		by := by0 + o[0]
		dd, dok := bk2_dequant_dc(deltas[i], qd)
		if !dok {return false}
		v := bk2_predict_dc(b, bx, by, top_by) + dd
		b.dc[by * b.bw + bx] = i32(clamp(v, 0, 2047))
	}
	if !bk2_ac_read(ac, r, cbp, len(order)) {return false}
	for o, i in order {
		k := (by0 + o[0]) * b.bw + (bx0 + o[1])
		b.ncoef[k] = u8(ac.span[i][1] - ac.span[i][0])
		b.intra[k] = true
	}

	big, qok := bk2_ac_dequant(ac, &table[q & 3], q)
	if !qok {return false}

	if big < BK2_NARROW {
		px: [64]i32
		for o, i in order {
			bx := bx0 + o[1]
			by := by0 + o[0]
			dc_term := i64(b.dc[by * b.bw + bx]) * 8 + 32
			coefs := ac.deq[ac.span[i][0] : ac.span[i][1]]
			if len(coefs) == 0 {
				v := u8(clamp(dc_term >> 6, 0, 255))
				for yy in 0 ..< 8 {
					off := (by * 8 + yy) * plane.width + bx * 8
					for xx in 0 ..< 8 {plane.px[off + xx] = v}
				}
				continue
			}
			bk2_block_pixels_i32(dc_term, coefs, &px)
			for yy in 0 ..< 8 {
				off := (by * 8 + yy) * plane.width + bx * 8
				for xx in 0 ..< 8 {
					plane.px[off + xx] = u8(clamp(px[yy * 8 + xx], 0, 255))
				}
			}
		}
	} else {
		px: [64]i64
		for o, i in order {
			bx := bx0 + o[1]
			by := by0 + o[0]
			dc_term := i64(b.dc[by * b.bw + bx]) * 8 + 32
			coefs := ac.deq[ac.span[i][0] : ac.span[i][1]]
			if len(coefs) == 0 {
				v := u8(clamp(dc_term >> 6, 0, 255))
				for yy in 0 ..< 8 {
					off := (by * 8 + yy) * plane.width + bx * 8
					for xx in 0 ..< 8 {plane.px[off + xx] = v}
				}
				continue
			}
			bk2_block_pixels_i64(dc_term, coefs, &px)
			for yy in 0 ..< 8 {
				off := (by * 8 + yy) * plane.width + bx * 8
				for xx in 0 ..< 8 {
					plane.px[off + xx] = u8(clamp(px[yy * 8 + xx], 0, 255))
				}
			}
		}
	}
	return true
}

@(private="file")
bk2_decode_intra_mb :: proc(
	r: ^BK2_Bits,
	ctx: ^BK2_Slice_Ctx,
	s: ^BK2_Scratch,
	f: ^BK2_Video_Frame,
	mbx, mby: int,
) -> bool {
	i := bk2_ctx_mi(ctx, mbx, mby)
	q := bk2_ctx_median_pred(ctx, ctx.q[:], mbx, mby) + bk2_read_dq(r)
	ctx.q[i] = q
	prev_cbp := mbx > 0 ? ctx.cbp[i - 1] : 0
	cbp := bk2_read_luma_cbp(r, prev_cbp)
	ctx.cbp[i] = cbp
	dc_flag := bk2_bits_bit(r) == 1
	top := ctx.y0

	if !bk2_decode_intra_blocks(r, &f.planes[0], &f.blocks[0], &s.ac[0], cbp, dc_flag, true, mbx * 4, mby * 4, q, top * 4) {
		return false
	}

	prev_cc := mbx > 0 ? ctx.ccbp[i - 1] : [2]u32{0, 0}
	cc: [2]u32
	for k in 0 ..< 2 {
		cc[k] = bk2_read_chroma_cbp(r, prev_cc[k])
		cdc := bk2_bits_bit(r) == 1
		if !bk2_decode_intra_blocks(r, &f.planes[k + 1], &f.blocks[k + 1], &s.ac[k + 1], cc[k], cdc, false, mbx * 2, mby * 2, q, top * 2) {
			return false
		}
	}
	ctx.ccbp[i] = cc
	return true
}

// ============================================================================
// Inter Macroblocks, Motion Compensation & Residual Filtering
// ============================================================================

@(private="file")
bk2_read_block_type :: #force_inline proc(r: ^BK2_Bits) -> int {
	if bk2_bits_bit(r) == 1 {return 0}
	if bk2_bits_bit(r) == 1 {return 1}
	if bk2_bits_bit(r) == 1 {return 3}
	return 2
}

@(private="file")
bk2_read_mv_component :: proc(r: ^BK2_Bits) -> (v: i32, ok: bool) {
	v, ok = bk2_bits_code(r, &g_bk2_mv_vlc)
	if !ok {return 0, false}
	if v != BK2_MV_ESC {return v, true}
	u := bk2_bits_zeros(r, 12)
	val := i32(bk2_bits_read(r, u + 4))
	mag := (i32(8) << u) + (val >> 1)
	return (val & 1) == 1 ? mag : -mag, true
}

@(private="file")
bk2_f6r :: #force_inline proc(p0, p1, p2, p3, p4, p5: i32) -> i32 {
	return (19 * (p2 + p3) - 4 * (p1 + p4) + (p0 + p5) + 16 - ((p2 + p3) & 1)) >> 5
}

@(private="file")
bk2_f6 :: #force_inline proc(p0, p1, p2, p3, p4, p5: i32) -> i32 {
	return clamp(bk2_f6r(p0, p1, p2, p3, p4, p5), 0, 255)
}

@(private="file")
bk2_mc_luma :: proc(dst: ^BK2_Plane, src: ^BK2_Plane, x0, y0: int, mv: [2]i32) {
	ix := int(mv[0] >> 1)
	fx := mv[0] & 1
	iy := int(mv[1] >> 1)
	fy := mv[1] & 1

	sx := x0 + ix - 2
	sy := y0 + iy - 2

	buf: [21 * 32]u8
	spx: []u8
	sstride: int
	if sx >= 0 && sy >= 0 && sx + 21 <= src.width && sy + 21 <= src.height {
		spx = src.px[sy * src.width + sx:]
		sstride = src.width
	} else {
		cols: [21]int
		for c in 0 ..< 21 {cols[c] = clamp(sx + c, 0, src.width - 1)}
		for r in 0 ..< 21 {
			ry := clamp(sy + r, 0, src.height - 1) * src.width
			ro := r * 32
			for c in 0 ..< 21 {
				buf[ro + c] = src.px[ry + cols[c]]
			}
		}
		spx = buf[:]
		sstride = 32
	}

	dstride := dst.width
	doff := y0 * dstride + x0

	if fx == 0 && fy == 0 {
		for y in 0 ..< 16 {
			so := (y + 2) * sstride + 2
			dd := doff + y * dstride
			copy(dst.px[dd : dd + 16], spx[so : so + 16])
		}
	} else if fy == 0 {
		for y in 0 ..< 16 {
			so := (y + 2) * sstride
			dd := doff + y * dstride
			for x in 0 ..< 16 {
				dst.px[dd + x] = u8(bk2_f6(
					i32(spx[so + x]), i32(spx[so + x + 1]), i32(spx[so + x + 2]),
					i32(spx[so + x + 3]), i32(spx[so + x + 4]), i32(spx[so + x + 5]),
				))
			}
		}
	} else if fx == 0 {
		for y in 0 ..< 16 {
			dd := doff + y * dstride
			for x in 0 ..< 16 {
				o := y * sstride + x + 2
				dst.px[dd + x] = u8(bk2_f6(
					i32(spx[o]), i32(spx[o + sstride]), i32(spx[o + 2 * sstride]),
					i32(spx[o + 3 * sstride]), i32(spx[o + 4 * sstride]), i32(spx[o + 5 * sstride]),
				))
			}
		}
	} else {
		hp: [16][21]i32
		for y in 0 ..< 21 {
			so := y * sstride
			for x in 0 ..< 16 {
				hp[x][y] = bk2_f6r(
					i32(spx[so + x]), i32(spx[so + x + 1]), i32(spx[so + x + 2]),
					i32(spx[so + x + 3]), i32(spx[so + x + 4]), i32(spx[so + x + 5]),
				)
			}
		}
		for x in 0 ..< 16 {
			for y in 0 ..< 16 {
				dst.px[doff + y * dstride + x] = u8(bk2_f6(
					hp[x][y], hp[x][y + 1], hp[x][y + 2], hp[x][y + 3], hp[x][y + 4], hp[x][y + 5],
				))
			}
		}
	}
}

@(private="file")
bk2_mc_chroma :: proc(dst: ^BK2_Plane, src: ^BK2_Plane, x0, y0: int, mv: [2]i32) {
	ix := int(mv[0] >> 2)
	fx := mv[0] & 3
	iy := int(mv[1] >> 2)
	fy := mv[1] & 3

	sx := x0 + ix
	sy := y0 + iy

	buf: [9 * 16]u8
	spx: []u8
	sstride: int
	if sx >= 0 && sy >= 0 && sx + 9 <= src.width && sy + 9 <= src.height {
		spx = src.px[sy * src.width + sx:]
		sstride = src.width
	} else {
		cols: [9]int
		for c in 0 ..< 9 {cols[c] = clamp(sx + c, 0, src.width - 1)}
		for r in 0 ..< 9 {
			ry := clamp(sy + r, 0, src.height - 1) * src.width
			ro := r * 16
			for c in 0 ..< 9 {
				buf[ro + c] = src.px[ry + cols[c]]
			}
		}
		spx = buf[:]
		sstride = 16
	}

	w00 := (4 - fx) * (4 - fy)
	w10 := fx * (4 - fy)
	w01 := (4 - fx) * fy
	w11 := fx * fy
	dstride := dst.width
	doff := y0 * dstride + x0
	for y in 0 ..< 8 {
		so0 := y * sstride
		so1 := (y + 1) * sstride
		dd := doff + y * dstride
		for x in 0 ..< 8 {
			v := w00 * i32(spx[so0 + x]) + w10 * i32(spx[so0 + x + 1]) + w01 * i32(spx[so1 + x]) + w11 * i32(spx[so1 + x + 1])
			dst.px[dd + x] = u8((v + 8) >> 4)
		}
	}
}

@(private="file")
bk2_predict_mv :: proc(ctx: ^BK2_Slice_Ctx, qx, qy: int) -> [2]i32 {
	top := ctx.y0 * 2
	if qy > top && qx > 0 {
		a := ctx.mv[bk2_ctx_qi(ctx, qx - 1, qy)]
		b := ctx.mv[bk2_ctx_qi(ctx, qx, qy - 1)]
		c := ctx.mv[bk2_ctx_qi(ctx, qx - 1, qy - 1)]
		return {bk2_median_i32(a[0], b[0], c[0]), bk2_median_i32(a[1], b[1], c[1])}
	} else if qy == top && qx > 0 {
		if qx == 1 {
			return ctx.mv[bk2_ctx_qi(ctx, 0, qy)]
		}
		a := ctx.mv[bk2_ctx_qi(ctx, qx - 1, qy)]
		b := ctx.mv[bk2_ctx_qi(ctx, qx - 2, qy)]
		c := ctx.mv[bk2_ctx_qi(ctx, qx - 1, qy + 1)]
		return {bk2_median_i32(a[0], b[0], c[0]), bk2_median_i32(a[1], b[1], c[1])}
	} else if qx == 0 && qy > top {
		if qy == top + 1 {
			return ctx.mv[bk2_ctx_qi(ctx, 0, qy - 1)]
		}
		a := ctx.mv[bk2_ctx_qi(ctx, 0, qy - 1)]
		b := ctx.mv[bk2_ctx_qi(ctx, 0, qy - 2)]
		c := ctx.mv[bk2_ctx_qi(ctx, 1, qy - 1)]
		return {bk2_median_i32(a[0], b[0], c[0]), bk2_median_i32(a[1], b[1], c[1])}
	}
	return {0, 0}
}

@(private="file")
bk2_edge_mv :: proc(p0, mv, n: i32, do_clamp: bool) -> i32 {
	p0_64 := i64(p0)
	n_64 := i64(n)
	s := p0_64 + i64(mv >> 1)
	if do_clamp {
		lo: i64 = (mv & 1) == 0 ? 0 : 2
		hi: i64 = (mv & 1) == 0 ? (n_64 - 16) : (n_64 - 19)
		frac: i64 = (mv & 1) == 0 ? 0 : 1
		return i32(2 * (clamp(s, lo, max(hi, lo)) - p0_64) + frac)
	}
	if (mv & 1) == 0 {
		if s >= 0 && s <= n_64 - 16 {return mv}
		return i32(2 * (n_64 - 16 - p0_64))
	}
	if s >= 2 && s <= n_64 - 20 {return mv}
	target: i64 = (s >= 0 && s < 2) ? 2 : (n_64 - 21)
	return i32(2 * (target - p0_64))
}

@(private="file")
BK2_Residual_DC :: struct {
	dc:   [16]i64,
	wide: bool,
}

@(private="file")
bk2_residual_plane :: proc(
	r: ^BK2_Bits,
	s: ^BK2_Scratch,
	p: int,
	cbp: u32,
	dc_flag: bool,
	q: i32,
) -> (res: BK2_Residual_DC, ok: bool) {
	n := p == 0 ? 4 : 2
	order := p == 0 ? BK2_ZORD[:] : BK2_ORDER4[:]

	levels: [16]i32
	if dc_flag {
		for i in 0 ..< len(order) {
			levels[i] = bk2_read_dc(r)
		}
	}
	qd := max(q, 8)
	has_g: [4][4]bool
	g: [4][4]i64
	lim: i64 = r.rev >= 'j' ? max(i64) : 1023
	dc_big: u64 = 0

	for o, i in order {
		dy := o[0]
		dx := o[1]
		has_a := dx > 0 && has_g[dy][dx - 1]
		has_b := dy > 0 && has_g[dy - 1][dx]
		pred_v: i64 = 0
		if has_a && has_b {
			pred_v = bk2_median3_i64(g[dy][dx - 1], g[dy - 1][dx], g[dy - 1][dx - 1])
		} else if has_a {
			pred_v = g[dy][dx - 1]
		} else if has_b {
			pred_v = g[dy - 1][dx]
		}
		d, dok := bk2_dequant_dc(levels[i], qd)
		if !dok {return {}, false}
		v := clamp(pred_v + d, -lim, lim)
		has_g[dy][dx] = true
		g[dy][dx] = v
		res.dc[i] = v
		term := v * 8 + 32
		mag := u64(term < 0 ? -term : term)
		if mag > dc_big {dc_big = mag}
	}

	ac := &s.ac[p]
	if !bk2_ac_read(ac, r, cbp, len(order)) {return {}, false}
	big, qok := bk2_ac_dequant(ac, &BK2_INTER_QUANT[q & 3], q)
	if !qok {return {}, false}

	res.wide = max(big, dc_big) >= BK2_NARROW
	w := 8 * n
	if res.wide {
		grid := s.grid_wide[p]
		px: [64]i64
		for o, i in order {
			dy, dx := o[0], o[1]
			coefs := ac.deq[ac.span[i][0] : ac.span[i][1]]
			if len(coefs) == 0 {
				v := (res.dc[i] * 8 + 32) >> 6
				for yy in 0 ..< 8 {
					off := (dy * 8 + yy) * w + dx * 8
					for xx in 0 ..< 8 {grid[off + xx] = v}
				}
				continue
			}
			bk2_block_pixels_i64(res.dc[i] * 8 + 32, coefs, &px)
			for yy in 0 ..< 8 {
				off := (dy * 8 + yy) * w + dx * 8
				copy(grid[off : off + 8], px[yy * 8 : yy * 8 + 8])
			}
		}
	} else {
		grid := s.grid[p]
		px: [64]i32
		for o, i in order {
			dy, dx := o[0], o[1]
			coefs := ac.deq[ac.span[i][0] : ac.span[i][1]]
			if len(coefs) == 0 {
				v := i32((res.dc[i] * 8 + 32) >> 6)
				for yy in 0 ..< 8 {
					off := (dy * 8 + yy) * w + dx * 8
					for xx in 0 ..< 8 {grid[off + xx] = v}
				}
				continue
			}
			bk2_block_pixels_i32(res.dc[i] * 8 + 32, coefs, &px)
			for yy in 0 ..< 8 {
				off := (dy * 8 + yy) * w + dx * 8
				copy(grid[off : off + 8], px[yy * 8 : yy * 8 + 8])
			}
		}
	}
	return res, true
}

@(private="file")
bk2_filter_a_residual_i32 :: proc(g: []i32, n: int, dirs: BK2_Edge_Dirs, nc: ^[16]u32, dc: ^[16]i64) {
	w := 8 * n
	if dirs.vertical {
		for by in 0 ..< n {
			for bx in 1 ..< n {
				na := nc[by * n + (bx - 1)]
				nb := nc[by * n + bx]
				if na == 0 && nb == 0 && abs(dc[by * n + bx] - dc[by * n + (bx - 1)]) <= 32 {continue}
				o := by * 8 * w + bx * 8
				for k in 0 ..< 8 {
					q0 := o + k * w
					step := g[q0] - g[q0 - 1]
					d0 := (step + 2) >> 2
					d1 := (step + 4) >> 3
					if na < 8 {g[q0 - 1] += d0}
					if na <= 3 {g[q0 - 2] += d1}
					if nb < 8 {g[q0] -= d0}
					if nb <= 3 {g[q0 + 1] -= d1}
				}
			}
		}
	}
	if dirs.horizontal {
		for by in 1 ..< n {
			for bx in 0 ..< n {
				na := nc[(by - 1) * n + bx]
				nb := nc[by * n + bx]
				if na == 0 && nb == 0 && abs(dc[by * n + bx] - dc[(by - 1) * n + bx]) <= 32 {continue}
				o := by * 8 * w + bx * 8
				for k in 0 ..< 8 {
					q0 := o + k
					step := g[q0] - g[q0 - w]
					d0 := (step + 2) >> 2
					d1 := (step + 4) >> 3
					if na < 8 {g[q0 - w] += d0}
					if na <= 3 {g[q0 - 2 * w] += d1}
					if nb < 8 {g[q0] -= d0}
					if nb <= 3 {g[q0 + w] -= d1}
				}
			}
		}
	}
}

@(private="file")
bk2_filter_a_residual_i64 :: proc(g: []i64, n: int, dirs: BK2_Edge_Dirs, nc: ^[16]u32, dc: ^[16]i64) {
	w := 8 * n
	if dirs.vertical {
		for by in 0 ..< n {
			for bx in 1 ..< n {
				na := nc[by * n + (bx - 1)]
				nb := nc[by * n + bx]
				if na == 0 && nb == 0 && abs(dc[by * n + bx] - dc[by * n + (bx - 1)]) <= 32 {continue}
				o := by * 8 * w + bx * 8
				for k in 0 ..< 8 {
					q0 := o + k * w
					step := g[q0] - g[q0 - 1]
					d0 := (step + 2) >> 2
					d1 := (step + 4) >> 3
					if na < 8 {g[q0 - 1] += d0}
					if na <= 3 {g[q0 - 2] += d1}
					if nb < 8 {g[q0] -= d0}
					if nb <= 3 {g[q0 + 1] -= d1}
				}
			}
		}
	}
	if dirs.horizontal {
		for by in 1 ..< n {
			for bx in 0 ..< n {
				na := nc[(by - 1) * n + bx]
				nb := nc[by * n + bx]
				if na == 0 && nb == 0 && abs(dc[by * n + bx] - dc[(by - 1) * n + bx]) <= 32 {continue}
				o := by * 8 * w + bx * 8
				for k in 0 ..< 8 {
					q0 := o + k
					step := g[q0] - g[q0 - w]
					d0 := (step + 2) >> 2
					d1 := (step + 4) >> 3
					if na < 8 {g[q0 - w] += d0}
					if na <= 3 {g[q0 - 2 * w] += d1}
					if nb < 8 {g[q0] -= d0}
					if nb <= 3 {g[q0 + w] -= d1}
				}
			}
		}
	}
}

@(private="file")
bk2_add_residual :: proc(
	f: ^BK2_Video_Frame,
	p: int,
	mbx, mby: int,
	res: ^BK2_Residual_DC,
	s: ^BK2_Scratch,
	filter_a: BK2_Edge_Dirs,
) {
	n := p == 0 ? 4 : 2
	order := p == 0 ? BK2_ZORD[:] : BK2_ORDER4[:]
	bx0, by0 := mbx * n, mby * n
	b := &f.blocks[p]
	nc: [16]u32
	dc: [16]i64
	for o, i in order {
		dy, dx := o[0], o[1]
		k := s.ac[p].span[i][1] - s.ac[p].span[i][0]
		b.ncoef[(by0 + dy) * b.bw + (bx0 + dx)] = u8(k)
		nc[dy * n + dx] = u32(k)
		dc[dy * n + dx] = res.dc[i]
	}
	plane := &f.planes[p]
	x0, y0 := bx0 * 8, by0 * 8
	w := 8 * n
	if res.wide {
		grid := s.grid_wide[p]
		if filter_a.vertical || filter_a.horizontal {
			bk2_filter_a_residual_i64(grid, n, filter_a, &nc, &dc)
		}
		for yy in 0 ..< w {
			po := (y0 + yy) * plane.width + x0
			go := yy * w
			for xx in 0 ..< w {
				plane.px[po + xx] = u8(clamp(i64(plane.px[po + xx]) + grid[go + xx], 0, 255))
			}
		}
	} else {
		grid := s.grid[p]
		if filter_a.vertical || filter_a.horizontal {
			bk2_filter_a_residual_i32(grid, n, filter_a, &nc, &dc)
		}
		for yy in 0 ..< w {
			po := (y0 + yy) * plane.width + x0
			go := yy * w
			for xx in 0 ..< w {
				plane.px[po + xx] = u8(clamp(i32(plane.px[po + xx]) + grid[go + xx], 0, 255))
			}
		}
	}
}

@(private="file")
bk2_avg_dc_row :: proc(plane: ^BK2_Plane, x0, y0, n: int, out: []i32) {
	w := plane.width
	for bi in 0 ..< n {
		sum: i32 = 0
		bx := x0 + bi * 8
		for xx in 0 ..< 8 {
			c0 := (i32(plane.px[(y0 + 0) * w + bx + xx]) + i32(plane.px[(y0 + 1) * w + bx + xx]) + 1) >> 1
			c1 := (i32(plane.px[(y0 + 2) * w + bx + xx]) + i32(plane.px[(y0 + 3) * w + bx + xx]) + 1) >> 1
			c2 := (i32(plane.px[(y0 + 4) * w + bx + xx]) + i32(plane.px[(y0 + 5) * w + bx + xx]) + 1) >> 1
			c3 := (i32(plane.px[(y0 + 6) * w + bx + xx]) + i32(plane.px[(y0 + 7) * w + bx + xx]) + 1) >> 1
			d0 := (c0 + c1 + 1) >> 1
			d1 := (c2 + c3 + 1) >> 1
			sum += (d0 + d1 + 1) >> 1
		}
		out[bi] = sum
	}
}

@(private="file")
bk2_decode_inter_mb :: proc(
	r: ^BK2_Bits,
	ctx: ^BK2_Slice_Ctx,
	s: ^BK2_Scratch,
	f: ^BK2_Video_Frame,
	refs: ^[3]BK2_Plane,
	mbx, mby: int,
	list: ^[4]BK2_Mb_Type,
) -> (typ: BK2_Mb_Type, ok: bool) {
	idx := bk2_read_block_type(r)
	typ = list[idx]
	if idx > 0 {
		list[idx - 1], list[idx] = list[idx], list[idx - 1]
	}
	qx0, qy0, top := mbx * 2, mby * 2, ctx.y0 * 2
	quads := [4]int{
		bk2_ctx_qi(ctx, qx0 + 0, qy0 + 0),
		bk2_ctx_qi(ctx, qx0 + 1, qy0 + 0),
		bk2_ctx_qi(ctx, qx0 + 0, qy0 + 1),
		bk2_ctx_qi(ctx, qx0 + 1, qy0 + 1),
	}
	ord := qy0 == top ? [4]int{0, 2, 1, 3} : [4]int{0, 1, 2, 3}

	if typ == .Intra {
		for k in ord {
			ctx.mv[quads[k]] = bk2_predict_mv(ctx, qx0 + (k & 1), qy0 + (k >> 1))
		}
		if !bk2_decode_intra_mb(r, ctx, s, f, mbx, mby) {return .None, false}
		return typ, true
	}

	mvs: [4][2]i32
	if typ == .Skip {
		mvs = {}
	} else if bk2_bits_bit(r) == 1 {
		dx, xok := bk2_read_mv_component(r)
		if !xok {return .None, false}
		dy, yok := bk2_read_mv_component(r)
		if !yok {return .None, false}
		p := bk2_predict_mv(ctx, qx0, qy0)
		mv := [2]i32{p[0] + dx, p[1] + dy}
		mvs = {mv, mv, mv, mv}
	} else {
		xs, ys: [4]i32
		for k in 0 ..< 4 {
			v, vok := bk2_read_mv_component(r)
			if !vok {return .None, false}
			xs[k] = v
		}
		for k in 0 ..< 4 {
			v, vok := bk2_read_mv_component(r)
			if !vok {return .None, false}
			ys[k] = v
		}
		for k in ord {
			p := bk2_predict_mv(ctx, qx0 + (k & 1), qy0 + (k >> 1))
			ctx.mv[quads[k]] = {p[0] + xs[k], p[1] + ys[k]}
		}
		for k in 0 ..< 4 {mvs[k] = ctx.mv[quads[k]]}
	}
	for k in 0 ..< 4 {ctx.mv[quads[k]] = mvs[k]}

	for k in 0 ..< 4 {
		qx := k & 1
		qy := k >> 1
		x0 := mbx * 32 + qx * 16
		y0 := mby * 32 + qy * 16
		m := [2]i32{
			bk2_edge_mv(i32(x0), mvs[k][0], ctx.bound_w, ctx.mv_clamp),
			bk2_edge_mv(i32(y0), mvs[k][1], ctx.bound_h, ctx.mv_clamp),
		}
		bk2_mc_luma(&f.planes[0], &refs[0], x0, y0, m)
		bk2_mc_chroma(&f.planes[1], &refs[1], mbx * 16 + qx * 8, mby * 16 + qy * 8, m)
		bk2_mc_chroma(&f.planes[2], &refs[2], mbx * 16 + qx * 8, mby * 16 + qy * 8, m)
	}

	ns := [3]int{4, 2, 2}
	for p in 0 ..< 3 {
		n := ns[p]
		b := &f.blocks[p]
		for by in mby * n ..< (mby + 1) * n {
			for bx in mbx * n ..< (mbx + 1) * n {
				bi := by * b.bw + bx
				b.ncoef[bi] = 0
				b.intra[bi] = false
			}
		}
	}

	if typ == .Inter {
		mi := bk2_ctx_mi(ctx, mbx, mby)
		q := bk2_ctx_median_pred(ctx, ctx.rq[:], mbx, mby) + bk2_read_dq(r)
		ctx.rq[mi] = q
		prev_icbp := mbx > 0 ? ctx.icbp[mi - 1] : 0
		cbp := bk2_read_luma_cbp(r, prev_icbp)
		ctx.icbp[mi] = cbp
		dc_flag := bk2_bits_bit(r) == 1
		luma_res, lok := bk2_residual_plane(r, s, 0, cbp, dc_flag, q)
		if !lok {return .None, false}

		has_chroma := bk2_bits_bit(r) == 1
		chroma_res: [2]BK2_Residual_DC
		if has_chroma {
			prev_icc := mbx > 0 ? ctx.iccbp[mi - 1] : [2]u32{0, 0}
			cc: [2]u32
			for k in 0 ..< 2 {
				cc[k] = bk2_read_chroma_cbp(r, prev_icc[k])
				cdc := bk2_bits_bit(r) == 1
				cr, cok := bk2_residual_plane(r, s, k + 1, cc[k], cdc, q)
				if !cok {return .None, false}
				chroma_res[k] = cr
			}
			ctx.iccbp[mi] = cc
		}
		bk2_add_residual(f, 0, mbx, mby, &luma_res, s, ctx.filter_a)
		if has_chroma {
			bk2_add_residual(f, 1, mbx, mby, &chroma_res[0], s, ctx.filter_a)
			bk2_add_residual(f, 2, mbx, mby, &chroma_res[1], s, ctx.filter_a)
		}
	}

	for p in 0 ..< 3 {
		n := ns[p]
		b := &f.blocks[p]
		for by in mby * n ..< (mby + 1) * n {
			bi := by * b.bw + mbx * n
			bk2_avg_dc_row(&f.planes[p], mbx * n * 8, by * 8, n, b.dc[bi : bi + n])
		}
	}
	return typ, true
}

// ============================================================================
// Frame Post-Filters (Filter B & Filter A)
// ============================================================================

@(private="file")
bk2_blend_b :: #force_inline proc(c, lo, hi: i32, k: int) -> i32 {
	return c + ((BK2_W_B[k] * (lo - c)) >> 7) + ((BK2_W_B[7 - k] * (hi - c)) >> 7)
}

@(private="file")
bk2_filter_b_plane :: proc(plane: ^BK2_Plane, b: ^BK2_Blocks, thr: i32) {
	bw := b.bw
	bh := plane.height / 8
	w := plane.width
	for by in 0 ..< bh {
		for bx in 0 ..< bw {
			bi := by * bw + bx
			if !b.intra[bi] || b.ncoef[bi] != 0 {continue}
			c := b.dc[bi]
			mid := [3]i32{c, c, c}
			for dx in ([2]int{-1, 1}) {
				nx := bx + dx
				if nx >= 0 && nx < bw {
					ni := by * bw + nx
					if b.intra[ni] && b.ncoef[ni] == 0 {
						v := b.dc[ni]
						if abs(v - c) < thr {mid[dx + 1] = v}
					}
				}
			}
			g := [3][3]i32{mid, mid, mid}
			for dy in ([2]int{-1, 1}) {
				ny := by + dy
				if ny < 0 || ny >= bh {continue}
				for dx in ([3]int{-1, 0, 1}) {
					nx := bx + dx
					if nx < 0 || nx >= bw {continue}
					ni := ny * bw + nx
					if b.intra[ni] && b.ncoef[ni] == 0 {
						v := b.dc[ni]
						if abs(v - c) < thr {g[dy + 1][dx + 1] = v}
					}
				}
			}
			rows: [3][8]i32
			for j in 0 ..< 3 {
				for x in 0 ..< 8 {
					rows[j][x] = bk2_blend_b(g[j][1], g[j][0], g[j][2], x)
				}
			}
			for y in 0 ..< 8 {
				off := (by * 8 + y) * w + bx * 8
				for x in 0 ..< 8 {
					plane.px[off + x] = u8(clamp((bk2_blend_b(rows[1][x], rows[0][x], rows[2][x], y) + 4) >> 3, 0, 255))
				}
			}
		}
	}
}

@(private="file")
bk2_filter_a_rule :: #force_inline proc(
	b: ^BK2_Blocks,
	qmv: [][2]i32,
	qw: int,
	luma: bool,
	ax, ay, bx, by: int,
) -> (na, nb: u32, ok: bool) {
	ai := ay * b.bw + ax
	bi := by * b.bw + bx
	ia := b.intra[ai]
	ib := b.intra[bi]
	if ia && ib {
		na = u32(b.ncoef[ai])
		nb = u32(b.ncoef[bi])
		if na == 0 && nb == 0 {return 0, 0, false}
		return na, nb, true
	}
	if ia || ib {
		return ia ? u32(b.ncoef[ai]) : 64, ib ? u32(b.ncoef[bi]) : 64, true
	}
	ma := luma ? qmv[(ay / 2) * qw + (ax / 2)] : qmv[ay * qw + ax]
	mb := luma ? qmv[(by / 2) * qw + (bx / 2)] : qmv[by * qw + bx]
	if abs(i64(ma[0]) - i64(mb[0])) >= 2 || abs(i64(ma[1]) - i64(mb[1])) >= 2 {
		return 0, 0, true
	}
	return 0, 0, false
}

@(private="file")
bk2_line_on :: #force_inline proc(lines: ^BK2_Edge_Lines, vertical: bool, i, scale: int) -> bool {
	m := vertical ? lines.v[:] : lines.h[:]
	if len(m) == 0 {return true}
	idx := i * scale
	return idx < len(m) && m[idx]
}

@(private="file")
bk2_edge_u8 :: #force_inline proc(px: []u8, o, along, across: int, na, nb: u32) {
	for k in 0 ..< 8 {
		q0 := o + k * along
		p1 := q0 - 2 * across
		p0 := q0 - across
		q1 := q0 + across
		step := i32(px[q0]) - i32(px[p0])
		d0 := (step + 2) >> 2
		d1 := (step + 4) >> 3
		if na < 8 {px[p0] = u8(clamp(i32(px[p0]) + d0, 0, 255))}
		if na <= 3 {px[p1] = u8(clamp(i32(px[p1]) + d1, 0, 255))}
		if nb < 8 {px[q0] = u8(clamp(i32(px[q0]) - d0, 0, 255))}
		if nb <= 3 {px[q1] = u8(clamp(i32(px[q1]) - d1, 0, 255))}
	}
}

@(private="file")
bk2_apply_filters :: proc(f: ^BK2_Video_Frame, flags: u32) {
	thr := i32(8 * (flags & 0xFF))
	dirs := BK2_Edge_Dirs{vertical = (flags & 0x4000) == 0, horizontal = (flags & 0x8000) == 0}
	if thr == 0 && !dirs.vertical && !dirs.horizontal {return}

	qw := f.mbw * 2
	for p in 0 ..< 3 {
		plane := &f.planes[p]
		b := &f.blocks[p]
		luma := p == 0
		scale := luma ? 1 : 2
		w := plane.width
		bw := b.bw
		bh := plane.height / 8

		if thr != 0 {
			bk2_filter_b_plane(plane, b, thr)
		}
		if dirs.vertical {
			for by in 0 ..< bh {
				for bx in 1 ..< bw {
					if !bk2_line_on(&f.lines, true, bx, scale) {continue}
					if na, nb, ok := bk2_filter_a_rule(b, f.qmv, qw, luma, bx - 1, by, bx, by); ok {
						bk2_edge_u8(plane.px, by * 8 * w + bx * 8, w, 1, na, nb)
					}
				}
			}
		}
		if dirs.horizontal {
			for by in 1 ..< bh {
				if !bk2_line_on(&f.lines, false, by, scale) {continue}
				for bx in 0 ..< bw {
					if na, nb, ok := bk2_filter_a_rule(b, f.qmv, qw, luma, bx, by - 1, bx, by); ok {
						bk2_edge_u8(plane.px, by * 8 * w + bx * 8, 1, w, na, nb)
					}
				}
			}
		}
	}
}

// ============================================================================
// KB2j Filter Line Map & Frame Decode Entry Points
// ============================================================================

@(private="file")
bk2_read_line_map :: proc(r: ^BK2_Bits, n: int, out: ^[dynamic]bool) -> bool {
	m := n - 1
	resize(out, n)
	for &x in out {x = true}
	if bk2_bits_bit(r) == 0 {
		for i in 1 ..< n {
			out[i] = bk2_bits_bit(r) == 0
		}
		return true
	}
	pos := 1
	has_implied := false
	implied_val := false
	for pos <= m {
		rem := m - pos + 1
		w := clamp(u32(64 - bits.leading_zeros(u64(rem))), 4, 5)
		base_len := int(w) + 2
		if bk2_bits_bit(r) == 0 {
			end := min(pos + 5, m + 1)
			for line in pos ..< end {
				skip_v := (has_implied && line == pos) ? implied_val : (bk2_bits_bit(r) == 1)
				out[line] = !skip_v
			}
			pos = end
			has_implied = false
			continue
		}
		v: bool
		b: int
		if has_implied {
			v = implied_val
			b = base_len - 1
		} else {
			v = bk2_bits_bit(r) == 1
			b = base_len
		}
		run_len: int
		longest := false
		if rem <= b {
			run_len = rem
		} else {
			c := bk2_bits_read(r, w)
			run_len = b + int(c)
			longest = c == ((u32(1) << w) - 1)
		}
		if run_len > rem {return false}
		for i in pos ..< pos + run_len {out[i] = !v}
		pos += run_len
		has_implied = pos <= m && !longest
		implied_val = !v
	}
	return true
}

bk2_video_decoder_init :: proc(
	width, height: int,
	rev: u8 = 'g',
	slices := 2,
	allocator := context.allocator,
) -> (dec: BK2_Video_Decoder) {
	bk2_ensure_vlcs()
	dec.allocator = allocator
	dec.width = width
	dec.height = height
	dec.rev = rev
	dec.slices = slices > 0 ? slices : 2
	dec.filters = true
	dec.prev = bk2_frame_init(width, height, allocator)
	dec.spare = bk2_frame_init(width, height, allocator)
	dec.scratch = bk2_scratch_init(allocator)
	dec.ctx.q = make([dynamic]i32, 0, 0, allocator)
	dec.ctx.cbp = make([dynamic]u32, 0, 0, allocator)
	dec.ctx.ccbp = make([dynamic][2]u32, 0, 0, allocator)
	dec.ctx.rq = make([dynamic]i32, 0, 0, allocator)
	dec.ctx.icbp = make([dynamic]u32, 0, 0, allocator)
	dec.ctx.iccbp = make([dynamic][2]u32, 0, 0, allocator)
	dec.ctx.mv = make([dynamic][2]i32, 0, 0, allocator)
	return dec
}

bk2_video_decoder_destroy :: proc(dec: ^BK2_Video_Decoder) {
	bk2_frame_destroy(&dec.prev, dec.allocator)
	bk2_frame_destroy(&dec.spare, dec.allocator)
	bk2_scratch_destroy(&dec.scratch, dec.allocator)
	bk2_ctx_destroy(&dec.ctx)
	dec^ = {}
}

bk2_video_decode_frame :: proc(
	dec: ^BK2_Video_Decoder,
	packet: []u8,
	keyframe: bool,
) -> (frame: ^BK2_Video_Frame, ok: bool) {
	if !keyframe && !dec.has_prev {return nil, false}
	if len(packet) < 4 {return nil, false}

	f := &dec.spare
	bk2_frame_reset(f)

	flags, _ := endian.get_u32(packet[0:4], .Little)
	data_off := 4 * dec.slices
	data := data_off <= len(packet) ? packet[data_off:] : packet[len(packet):]
	r := BK2_Bits{data = data, pos = 0, rev = dec.rev}

	if dec.rev >= 'j' && (flags & 0x10000) != 0 {
		dirs := BK2_Edge_Dirs{vertical = (flags & 0x4000) == 0, horizontal = (flags & 0x8000) == 0}
		nh := ((f.height + 15) & ~int(15)) / 8
		nv := ((f.width + 31) & ~int(31)) / 8
		if dirs.horizontal {
			if !bk2_read_line_map(&r, nh, &f.lines.h) {return nil, false}
		}
		if dirs.vertical {
			if !bk2_read_line_map(&r, nv, &f.lines.v) {return nil, false}
		}
	}

	// Slice row partitioning
	slice_bounds: [4][2]int
	n_slices := 2
	if dec.slices == 4 {
		n_slices = 4
		y := 0
		for k in 0 ..< 4 {
			y0 := y
			y += (f.mbh + 3 - k) / 4
			slice_bounds[k] = {y0, y}
		}
	} else {
		mid := f.mbh >= 4 ? (f.mbh / 2) : f.mbh
		slice_bounds[0] = {0, mid}
		slice_bounds[1] = {mid, f.mbh}
	}

	refs := keyframe ? nil : &dec.prev.planes
	clamp_mv := dec.rev >= 'j' && (flags & 0x20000) != 0
	no_resid := dec.rev >= 'j' && (flags & 0x40000) != 0
	filter_a := (dec.filters && !no_resid) ? BK2_Edge_Dirs{vertical = (flags & 0x4000) == 0, horizontal = (flags & 0x8000) == 0} : BK2_Edge_Dirs{}
	bound_w := i32(f.planes[0].width)
	bound_h := i32((f.height + 15) & ~int(15))

	for si in 0 ..< n_slices {
		y0 := slice_bounds[si][0]
		y1 := slice_bounds[si][1]
		if y0 >= y1 {continue}
		if si > 0 {bk2_bits_align32(&r)}

		bk2_ctx_prepare(&dec.ctx, f.mbw, y0, y1)
		dec.ctx.bound_w = bound_w
		dec.ctx.bound_h = bound_h
		dec.ctx.filter_a = filter_a
		dec.ctx.mv_clamp = clamp_mv

		for mby in y0 ..< y1 {
			list := [4]BK2_Mb_Type{.Motion, .Inter, .Skip, .Intra}
			for mbx in 0 ..< f.mbw {
				typ: BK2_Mb_Type
				if refs == nil {
					if !bk2_decode_intra_mb(&r, &dec.ctx, &dec.scratch, f, mbx, mby) {return nil, false}
					typ = .Key
				} else {
					t, tok := bk2_decode_inter_mb(&r, &dec.ctx, &dec.scratch, f, refs, mbx, mby, &list)
					if !tok {return nil, false}
					bk2_ctx_hold(&dec.ctx, mbx, mby, t)
					for k in 0 ..< 4 {
						qx := 2 * mbx + (k & 1)
						qy := 2 * mby + (k >> 1)
						f.qmv[qy * 2 * f.mbw + qx] = dec.ctx.mv[bk2_ctx_qi(&dec.ctx, qx, qy)]
					}
					typ = t
				}
				mi := mby * f.mbw + mbx
				f.mb_types[mi] = typ
				f.mb_bits[mi] = r.pos
			}
		}
	}

	max_end := 0
	for bpos in f.mb_bits {
		if bpos > max_end {max_end = bpos}
	}
	if max_end > 8 * len(data) {return nil, false}

	if dec.filters {
		bk2_apply_filters(f, flags)
	}

	dec.prev, dec.spare = dec.spare, dec.prev
	dec.has_prev = true
	return &dec.prev, true
}

// ============================================================================
// Y/Cr/Cb -> RGBA Conversion (Full-Range BT.601, Bilinear Centred Chroma)
// ============================================================================

@(private="file")
BK2_K_R  :: i32(5743)
@(private="file")
BK2_K_GR :: i32(2925)
@(private="file")
BK2_K_GB :: i32(1410)
@(private="file")
BK2_K_B  :: i32(7258)

// Converts full-resolution frame (width x height) to RGBA8.
bk2_frame_to_rgba :: proc(f: ^BK2_Video_Frame, out_rgba: []u8) {
	w, h := f.width, f.height
	if len(out_rgba) < w * h * 4 {return}
	luma := &f.planes[0]
	cr_p := &f.planes[1]
	cb_p := &f.planes[2]
	cw := cr_p.width
	ch := cr_p.height

	for row in 0 ..< h {
		j := row >> 1
		k := (row & 1) == 0 ? max(j - 1, 0) : min(j + 1, ch - 1)
		y_row := luma.px[row * luma.width:]
		cr0 := cr_p.px[j * cw:]
		cr1 := cr_p.px[k * cw:]
		cb0 := cb_p.px[j * cw:]
		cb1 := cb_p.px[k * cw:]
		dst := out_rgba[row * w * 4:]

		for x in 0 ..< w {
			i := x >> 1
			n := (x & 1) == 0 ? max(i - 1, 0) : min(i + 1, cw - 1)
			cr := 3 * (3 * i32(cr0[i]) + i32(cr1[i])) + (3 * i32(cr0[n]) + i32(cr1[n])) - 16 * 128
			cb := 3 * (3 * i32(cb0[i]) + i32(cb1[i])) + (3 * i32(cb0[n]) + i32(cb1[n])) - 16 * 128
			yv := (i32(y_row[x]) << 16) + (1 << 15)
			o := x * 4
			dst[o + 0] = u8(clamp((yv + BK2_K_R * cr) >> 16, 0, 255))
			dst[o + 1] = u8(clamp((yv - BK2_K_GB * cb - BK2_K_GR * cr) >> 16, 0, 255))
			dst[o + 2] = u8(clamp((yv + BK2_K_B * cb) >> 16, 0, 255))
			dst[o + 3] = 255
		}
	}
}

// Fast half-resolution (width/2 x height/2) RGBA8 conversion directly from Y/Cr/Cb
// (4x fewer pixels to convert & upload to GPU — ideal for real-time 30fps background playback).
bk2_frame_to_rgba_half :: proc(f: ^BK2_Video_Frame, out_rgba: []u8) {
	hw := f.width / 2
	hh := f.height / 2
	if hw <= 0 || hh <= 0 || len(out_rgba) < hw * hh * 4 {return}
	luma := &f.planes[0]
	cr_p := &f.planes[1]
	cb_p := &f.planes[2]
	lw := luma.width
	cw := cr_p.width

	for ry in 0 ..< hh {
		y0 := luma.px[(ry * 2) * lw:]
		y1 := luma.px[(ry * 2 + 1) * lw:]
		cr_row := cr_p.px[ry * cw:]
		cb_row := cb_p.px[ry * cw:]
		dst := out_rgba[ry * hw * 4:]
		for rx in 0 ..< hw {
			lx := rx * 2
			y_avg := (i32(y0[lx]) + i32(y0[lx + 1]) + i32(y1[lx]) + i32(y1[lx + 1]) + 2) >> 2
			cr := (i32(cr_row[rx]) - 128) * 16
			cb := (i32(cb_row[rx]) - 128) * 16
			yv := (y_avg << 16) + (1 << 15)
			o := rx * 4
			dst[o + 0] = u8(clamp((yv + BK2_K_R * cr) >> 16, 0, 255))
			dst[o + 1] = u8(clamp((yv - BK2_K_GB * cb - BK2_K_GR * cr) >> 16, 0, 255))
			dst[o + 2] = u8(clamp((yv + BK2_K_B * cb) >> 16, 0, 255))
			dst[o + 3] = 255
		}
	}
}

// ============================================================================
// Streaming BK2 Video Player (reads one compressed frame at a time from disk)
// ============================================================================

BK2_Video_Player :: struct {
	open:          bool,
	loop:          bool,
	half_res:      bool,
	file:          ^os.File,
	bk:            BK2_File,
	dec:           BK2_Video_Decoder,
	frame_buf:     [dynamic]u8,
	rgba_buf:      []u8,
	out_w:         int,
	out_h:         int,
	cur_frame:     int,
	fps:           f32,
	accum_s:       f32,
	finished:      bool,
	allocator:     mem_Allocator,
}

bk2_player_open :: proc(
	path: string,
	loop := false,
	half_res := true,
	allocator := context.allocator,
) -> (p: BK2_Video_Player, ok: bool) {
	bk, bok := bk2_load_file(path, allocator)
	if !bok || !bk.is_bink2 || len(bk.frames) == 0 {
		bk2_destroy(&bk, allocator)
		return {}, false
	}
	f, err := os.open(path)
	if err != nil {
		bk2_destroy(&bk, allocator)
		return {}, false
	}
	p.open = true
	p.loop = loop
	p.half_res = half_res
	p.file = f
	p.bk = bk
	p.allocator = allocator
	slices := (bk.magic[3] >= 'j' && (bk.video_flags & 2) != 0) ? 4 : 2
	p.dec = bk2_video_decoder_init(int(bk.width), int(bk.height), bk.magic[3], slices, allocator)
	p.frame_buf = make([dynamic]u8, 0, int(bk.max_frame_size) + 64, allocator)
	p.out_w = half_res ? int(bk.width) / 2 : int(bk.width)
	p.out_h = half_res ? int(bk.height) / 2 : int(bk.height)
	p.rgba_buf = make([]u8, p.out_w * p.out_h * 4, allocator)
	p.fps = (bk.fps_num > 0 && bk.fps_den > 0) ? f32(bk.fps_num) / f32(bk.fps_den) : 30.0
	p.cur_frame = 0
	return p, true
}

bk2_player_close :: proc(p: ^BK2_Video_Player) {
	if !p.open {return}
	if p.file != nil {os.close(p.file)}
	bk2_video_decoder_destroy(&p.dec)
	bk2_destroy(&p.bk, p.allocator)
	delete(p.frame_buf)
	delete(p.rgba_buf, p.allocator)
	p^ = {}
}

// Decodes the next frame from disk into p.rgba_buf. Returns true if a new frame was produced.
bk2_player_step_frame :: proc(p: ^BK2_Video_Player) -> bool {
	if !p.open || p.finished {return false}
	if p.cur_frame >= len(p.bk.frames) {
		if p.loop {
			p.cur_frame = 0
			p.dec.has_prev = false
		} else {
			p.finished = true
			return false
		}
	}

	fr := p.bk.frames[p.cur_frame]
	p.cur_frame += 1
	if fr.size == 0 {return false}

	resize(&p.frame_buf, int(fr.size))
	_, serr := os.seek(p.file, i64(fr.offset), .Start)
	if serr != nil {return false}
	got := 0
	for got < int(fr.size) {
		n, rerr := os.read(p.file, p.frame_buf[got:int(fr.size)])
		if rerr != nil || n <= 0 {break}
		got += n
	}
	if got < int(fr.size) {return false}

	// Skip audio packet headers to reach the video bitstream
	pos := 0
	for _ in 0 ..< len(p.bk.audio_tracks) {
		if pos + 4 > got {return false}
		alen, _ := endian.get_u32(p.frame_buf[pos : pos + 4], .Little)
		pos += 4 + int(alen)
		if pos > got {return false}
	}
	if pos >= got {return false}

	vf, dok := bk2_video_decode_frame(&p.dec, p.frame_buf[pos:got], fr.is_keyframe || p.cur_frame == 1)
	if !dok || vf == nil {return false}

	if p.half_res {
		bk2_frame_to_rgba_half(vf, p.rgba_buf)
	} else {
		bk2_frame_to_rgba(vf, p.rgba_buf)
	}
	return true
}
