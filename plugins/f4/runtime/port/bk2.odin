package f4_port

import "core:encoding/endian"
import "core:os"
import "core:strings"
import "core:sys/posix"

BK2_Audio_Track :: struct {
	max_in_mem:  u32,
	sample_rate: u16,
	flags:       u16,
	track_id:    u32,
	channels:    int,
	is_dct:      bool,
}

BK2_Frame :: struct {
	offset:      u32,
	size:        u32,
	is_keyframe: bool,
}

BK2_Audio_Packet :: struct {
	track_index:        int,
	offset:             int,
	size:               int,
	uncompressed_bytes: u32,
}

BK2_Frame_Layout :: struct {
	audio_packets: []BK2_Audio_Packet,
	video_offset:  int,
	video_size:    int,
}

BK2_File :: struct {
	magic:            [4]u8,
	is_bink2:         bool,
	file_size:        u32,
	total_bytes:      int,
	num_frames:       u32,
	max_frame_size:   u32,
	width:            u32,
	height:           u32,
	fps_num:          u32,
	fps_den:          u32,
	duration_s:       f32,
	video_flags:      u32,
	audio_tracks:     []BK2_Audio_Track,
	frames:           []BK2_Frame,
	keyframe_count:   int,
	bytes_parsed:     int,
}

bk2_destroy :: proc(bk: ^BK2_File, allocator := context.allocator) {
	delete(bk.audio_tracks, allocator)
	delete(bk.frames, allocator)
	bk^ = {}
}

bk2_frame_layout_destroy :: proc(fl: ^BK2_Frame_Layout, allocator := context.allocator) {
	delete(fl.audio_packets, allocator)
	fl^ = {}
}

// Parses a Bink 1 (BIK*) or Bink 2 (KB2*) container header, audio track table, and full frame index.
bk2_parse_header :: proc(
	raw: []u8,
	actual_file_size := 0,
	allocator := context.allocator,
) -> (bk: BK2_File, ok: bool) {
	if len(raw) < 44 {return {}, false}

	is_kb2 := raw[0] == 'K' && raw[1] == 'B' && raw[2] == '2'
	is_bik := raw[0] == 'B' && raw[1] == 'I' && raw[2] == 'K'
	if !is_kb2 && !is_bik {return {}, false}

	bk.magic = {raw[0], raw[1], raw[2], raw[3]}
	bk.is_bink2 = is_kb2
	bk.file_size, _ = endian.get_u32(raw[4:8], .Little)
	bk.num_frames, _ = endian.get_u32(raw[8:12], .Little)
	bk.max_frame_size, _ = endian.get_u32(raw[12:16], .Little)
	// raw[16:20] is num_frames2
	bk.width, _ = endian.get_u32(raw[20:24], .Little)
	bk.height, _ = endian.get_u32(raw[24:28], .Little)
	bk.fps_num, _ = endian.get_u32(raw[28:32], .Little)
	bk.fps_den, _ = endian.get_u32(raw[32:36], .Little)
	bk.video_flags, _ = endian.get_u32(raw[36:40], .Little)
	num_audio, _ := endian.get_u32(raw[40:44], .Little)

	if bk.width == 0 || bk.height == 0 || bk.num_frames == 0 || bk.num_frames > 1_000_000 {
		return {}, false
	}
	if num_audio > 64 {return {}, false}

	if bk.fps_num > 0 && bk.fps_den > 0 {
		bk.duration_s = f32(bk.num_frames) * f32(bk.fps_den) / f32(bk.fps_num)
	}

	// Bink 2 revision >= 'g' has an optional 4-byte extension only for certain revisions;
	// verify header layout dynamically against the audio track table and frame offset table.
	pos := 44
	// Check if an extra 4-byte field precedes audio tracks (some KB2 revisions like KB2i/j/k)
	// Standard KB2g (used by Fallout 4) starts audio tracks directly at offset 44.
	audio_table_bytes := int(num_audio) * 12
	frame_table_bytes := int(bk.num_frames + 1) * 4
	if pos + audio_table_bytes + frame_table_bytes > len(raw) {
		return {}, false
	}

	// Parse audio track metadata (3 parallel u32 arrays: max_in_mem, sample_rate|flags, track_id)
	if num_audio > 0 {
		tracks := make([]BK2_Audio_Track, int(num_audio), allocator)
		na := int(num_audio)
		for i in 0 ..< na {
			tracks[i].max_in_mem, _ = endian.get_u32(raw[pos + i*4 : pos + i*4 + 4], .Little)
		}
		pos += na * 4
		for i in 0 ..< na {
			sr, _ := endian.get_u16(raw[pos + i*4 : pos + i*4 + 2], .Little)
			fl, _ := endian.get_u16(raw[pos + i*4 + 2 : pos + i*4 + 4], .Little)
			tracks[i].sample_rate = sr
			tracks[i].flags = fl
			tracks[i].channels = (fl & 0x2000) != 0 ? 2 : 1
			tracks[i].is_dct = (fl & 0x1000) != 0
		}
		pos += na * 4
		for i in 0 ..< na {
			tracks[i].track_id, _ = endian.get_u32(raw[pos + i*4 : pos + i*4 + 4], .Little)
		}
		pos += na * 4
		bk.audio_tracks = tracks
	}

	// Parse frame offset table: (num_frames + 1) u32 entries; bit 0 = keyframe flag.
	nf := int(bk.num_frames)
	frames := make([]BK2_Frame, nf, allocator)
	prev_raw, _ := endian.get_u32(raw[pos : pos + 4], .Little)
	prev_off := prev_raw & ~u32(1)
	prev_kf := (prev_raw & 1) != 0
	pos += 4

	kf_count := 0
	for i in 0 ..< nf {
		cur_raw, _ := endian.get_u32(raw[pos : pos + 4], .Little)
		pos += 4
		cur_off := cur_raw & ~u32(1)
		fsize := cur_off >= prev_off ? (cur_off - prev_off) : 0
		frames[i] = BK2_Frame{
			offset      = prev_off,
			size        = fsize,
			is_keyframe = prev_kf,
		}
		if prev_kf {kf_count += 1}
		prev_off = cur_off
		prev_kf = (cur_raw & 1) != 0
	}
	bk.frames = frames
	bk.keyframe_count = kf_count

	expected_end := int(bk.file_size) + 8
	bk.total_bytes = actual_file_size > 0 ? actual_file_size : max(len(raw), expected_end)
	bk.bytes_parsed = int(prev_off) > 0 ? min(int(prev_off), bk.total_bytes) : pos
	return bk, true
}

// Loads and indexes a .bk2 file from disk by reading only the header + audio/frame tables (streaming-friendly).
bk2_load_file :: proc(path: string, allocator := context.allocator) -> (bk: BK2_File, ok: bool) {
	f, err := os.open(path)
	if err != nil {return {}, false}
	defer os.close(f)

	fi, ferr := os.fstat(f, context.temp_allocator)
	if ferr != nil || fi.size < 44 {return {}, false}

	// Read 44-byte fixed header first to know exact table size
	hdr: [44]u8
	n, rerr := os.read(f, hdr[:])
	if rerr != nil || n < 44 {return {}, false}

	num_frames, _ := endian.get_u32(hdr[8:12], .Little)
	num_audio, _ := endian.get_u32(hdr[40:44], .Little)
	if num_frames == 0 || num_frames > 1_000_000 || num_audio > 64 {return {}, false}

	table_size := 44 + int(num_audio) * 12 + int(num_frames + 1) * 4
	if i64(table_size) > fi.size {return {}, false}

	buf := make([]u8, table_size, context.temp_allocator)
	copy(buf[0:44], hdr[:])
	rem := table_size - 44
	got := 0
	for got < rem {
		rn, e := os.read(f, buf[44 + got : table_size])
		if e != nil || rn <= 0 {break}
		got += rn
	}
	if got < rem {return {}, false}

	return bk2_parse_header(buf, int(fi.size), allocator)
}

// Splits a single BK2 frame payload into its per-track Bink Audio packets and Bink 2 video bitstream slice.
bk2_parse_frame_packets :: proc(
	frame_bytes: []u8,
	num_audio_tracks: int,
	allocator := context.allocator,
) -> (fl: BK2_Frame_Layout, ok: bool) {
	pos := 0
	pkts := make([dynamic]BK2_Audio_Packet, 0, num_audio_tracks, allocator)
	for t in 0 ..< num_audio_tracks {
		if pos + 4 > len(frame_bytes) {
			delete(pkts)
			return {}, false
		}
		alen, _ := endian.get_u32(frame_bytes[pos : pos + 4], .Little)
		pos += 4
		if pos + int(alen) > len(frame_bytes) {
			delete(pkts)
			return {}, false
		}
		uncomp: u32 = 0
		if alen >= 4 {
			uncomp, _ = endian.get_u32(frame_bytes[pos : pos + 4], .Little)
		}
		append(&pkts, BK2_Audio_Packet{
			track_index        = t,
			offset             = pos,
			size               = int(alen),
			uncompressed_bytes = uncomp,
		})
		pos += int(alen)
	}
	fl.audio_packets = pkts[:]
	fl.video_offset = pos
	fl.video_size = len(frame_bytes) - pos
	return fl, true
}

// Decodes a Bink Audio (DCT/RDFT) track from a .bk2 file into interleaved f32 PCM via FFmpeg pipes.
// Optionally caps decoded duration via max_seconds (> 0) for fast preview/streaming.
bk2_decode_audio_track_pcm :: proc(
	path: string,
	track_index := 0,
	max_seconds: f32 = 0,
	allocator := context.allocator,
) -> (samples: []f32, ok: bool) {
	when ODIN_OS == .Linux || ODIN_OS == .Darwin {
		out_pipe: [2]posix.FD
		if posix.pipe(&out_pipe) != .OK {return nil, false}

		c_path := strings.clone_to_cstring(path, context.temp_allocator)
		map_str := strings.clone_to_cstring(
			strings.concatenate({"0:a:", _bk2_itoa(track_index)}, context.temp_allocator),
			context.temp_allocator,
		)
		dur_str := max_seconds > 0 ? strings.clone_to_cstring(_bk2_ftoa(max_seconds), context.temp_allocator) : nil

		pid := posix.fork()
		if pid < 0 {
			posix.close(out_pipe[0])
			posix.close(out_pipe[1])
			return nil, false
		}
		if pid == 0 {
			posix.dup2(out_pipe[1], posix.STDOUT_FILENO)
			devnull := posix.open("/dev/null", {.WRONLY})
			if devnull >= 0 {
				posix.dup2(devnull, posix.STDERR_FILENO)
				posix.close(devnull)
			}
			posix.close(out_pipe[0])
			posix.close(out_pipe[1])

			if dur_str != nil {
				argv := [?]cstring{
					"ffmpeg", "-hide_banner", "-loglevel", "quiet",
					"-i", c_path,
					"-map", map_str,
					"-t", dur_str,
					"-f", "f32le", "pipe:1",
					nil,
				}
				posix.execvp("ffmpeg", raw_data(argv[:]))
			} else {
				argv := [?]cstring{
					"ffmpeg", "-hide_banner", "-loglevel", "quiet",
					"-i", c_path,
					"-map", map_str,
					"-f", "f32le", "pipe:1",
					nil,
				}
				posix.execvp("ffmpeg", raw_data(argv[:]))
			}
			posix._exit(127)
		}

		posix.close(out_pipe[1])
		raw_out := make([dynamic]u8, 0, 65536, context.temp_allocator)
		defer delete(raw_out)
		tmp: [16384]u8
		for {
			r := posix.read(out_pipe[0], raw_data(tmp[:]), len(tmp))
			if r > 0 {
				append(&raw_out, ..tmp[:int(r)])
			} else {
				break
			}
		}
		posix.close(out_pipe[0])

		status: i32
		posix.waitpid(pid, &status, {})
		if len(raw_out) < 4 {return nil, false}

		count := len(raw_out) / 4
		out := make([]f32, count, allocator)
		for i in 0 ..< count {
			v, _ := endian.get_f32(raw_out[i*4 : i*4+4], .Little)
			out[i] = clamp(v, -1.0, 1.0)
		}
		return out, true
	} else {
		return nil, false
	}
}

@(private="file")
_bk2_itoa :: proc(v: int) -> string {
	buf: [16]u8
	if v <= 0 {return "0"}
	n := v
	i := len(buf)
	for n > 0 && i > 0 {
		i -= 1
		buf[i] = u8('0' + (n % 10))
		n /= 10
	}
	return strings.clone(string(buf[i:]), context.temp_allocator)
}

@(private="file")
_bk2_ftoa :: proc(v: f32) -> string {
	whole := int(v)
	tenths := int((v - f32(whole)) * 10.0)
	if tenths < 0 {tenths = 0}
	return strings.concatenate({_bk2_itoa(whole), ".", _bk2_itoa(tenths)}, context.temp_allocator)
}
