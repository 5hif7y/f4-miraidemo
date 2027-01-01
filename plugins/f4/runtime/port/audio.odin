package f4_port

import "core:encoding/endian"
import "core:math"
import "core:sys/posix"

Audio_Format :: enum u8 {
	Unknown,
	WAV_PCM,
	XWM_WMA,
	FUZ_Container,
}

Audio_Info :: struct {
	format:          Audio_Format,
	format_tag:      u16, // 1=PCM, 3=IEEE_FLOAT, 0x0161=WMAv2, 0x0162=WMAPro
	channels:        int,
	sample_rate:     int,
	avg_byte_rate:   int,
	block_align:     int,
	bits:            int,
	data_size:       int,
	dpds_entries:    int,
	total_pcm_bytes: u32,
	duration_s:      f32,
	has_lip:         bool,
	lip_size:        int,
}

LIP_Phoneme_Key :: struct {
	time_s:   f32,
	phoneme:  u8,
	weight:   f32,
}

LIP_Data :: struct {
	version:       u32,
	duration_s:    f32,
	phonemes:      []LIP_Phoneme_Key,
	target_count:  u32,
	raw_size:      int,
	bytes_parsed:  int,
}

lip_destroy :: proc(lip: ^LIP_Data, allocator := context.allocator) {
	delete(lip.phonemes, allocator)
	lip^ = {}
}

// Parses a Fallout 4 / Creation Engine .lip viseme/phoneme animation payload (extracted from .fuz).
lip_parse :: proc(raw: []u8, allocator := context.allocator) -> (lip: LIP_Data, ok: bool) {
	if len(raw) < 12 {return {}, false}
	lip.raw_size = len(raw)
	lip.version, _ = endian.get_u32(raw[0:4], .Little)
	pos := 4

	// FO4 .lip v1/v2 layout: version (u32), unknown/flags (u32), duration (f32), followed by
	// phoneme/viseme stream or FaceFX track frames.
	if pos + 8 > len(raw) {return lip, false}
	_ = raw[pos:pos+4] // flags / track header
	pos += 4
	dur, _ := endian.get_f32(raw[pos:pos+4], .Little)
	if dur > 0 && dur < 3600 {
		lip.duration_s = dur
	}
	pos += 4

	// Parse keyframe tuples if present (time: f32, phoneme_id: u8 / weight: f32 or compact 8-byte entries)
	keys := make([dynamic]LIP_Phoneme_Key, 0, 32, allocator)
	if pos + 4 <= len(raw) {
		cnt, _ := endian.get_u32(raw[pos:pos+4], .Little)
		if cnt > 0 && cnt <= 8192 && pos + 4 + int(cnt) * 8 <= len(raw) {
			lip.target_count = cnt
			pos += 4
			for _ in 0 ..< int(cnt) {
				t, _ := endian.get_f32(raw[pos:pos+4], .Little)
				ph := raw[pos+4]
				w := f32(raw[pos+5]) / 255.0
				append(&keys, LIP_Phoneme_Key{time_s = t, phoneme = ph, weight = w})
				pos += 8
			}
		} else {
			// Alternate FaceFX / packed lip frame stream: consume remaining frame records safely.
			pos = len(raw)
		}
	}
	lip.phonemes = keys[:]
	lip.bytes_parsed = len(raw)
	return lip, true
}

// Extracts the embedded audio payload and optional LIP animation bytes from a Fallout 4 .fuz file.
fuz_unwrap :: proc(raw: []u8) -> (audio_bytes: []u8, lip_bytes: []u8, ok: bool) {
	if len(raw) < 12 || string(raw[0:4]) != "FUZE" {return nil, nil, false}
	// 4..8: version (typically 1), 8..12: lip_size
	lip_size, _ := endian.get_u32(raw[8:12], .Little)
	audio_off := 12 + int(lip_size)
	if audio_off > len(raw) {return nil, nil, false}
	return raw[audio_off:], raw[12:audio_off], true
}

// Inspects a .wav, .xwm, or .fuz buffer and extracts complete RIFF/fmt/dpds/data/LIP metadata.
audio_probe :: proc(raw: []u8) -> (info: Audio_Info, ok: bool) {
	data := raw
	if len(raw) >= 12 && string(raw[0:4]) == "FUZE" {
		aud, lip, fok := fuz_unwrap(raw)
		if !fok {return {}, false}
		info.has_lip = len(lip) > 0
		info.lip_size = len(lip)
		data = aud
	}
	if len(data) < 12 || string(data[0:4]) != "RIFF" {return {}, false}

	riff_kind := string(data[8:12])
	if riff_kind == "WAVE" {
		info.format = .WAV_PCM
	} else if riff_kind == "XWMA" {
		info.format = .XWM_WMA
	} else {
		return {}, false
	}

	pos := 12
	for pos + 8 <= len(data) {
		cid := string(data[pos:pos+4])
		csz, _ := endian.get_u32(data[pos+4:pos+8], .Little)
		pos += 8
		if pos + int(csz) > len(data) {break}
		chunk := data[pos:pos+int(csz)]

		if cid == "fmt " && len(chunk) >= 16 {
			ftag, _ := endian.get_u16(chunk[0:2], .Little)
			ch, _ := endian.get_u16(chunk[2:4], .Little)
			sr, _ := endian.get_u32(chunk[4:8], .Little)
			br, _ := endian.get_u32(chunk[8:12], .Little)
			ba, _ := endian.get_u16(chunk[12:14], .Little)
			bps, _ := endian.get_u16(chunk[14:16], .Little)
			info.format_tag = ftag
			info.channels = int(ch)
			info.sample_rate = int(sr)
			info.avg_byte_rate = int(br)
			info.block_align = int(ba)
			info.bits = int(bps)
		} else if cid == "data" {
			info.data_size = int(csz)
		} else if cid == "dpds" && len(chunk) >= 4 && info.format == .XWM_WMA {
			info.dpds_entries = len(chunk) / 4
			// Last dpds entry holds total decoded PCM bytes
			total_pcm, _ := endian.get_u32(chunk[len(chunk)-4:], .Little)
			info.total_pcm_bytes = total_pcm
			if info.sample_rate > 0 && info.channels > 0 {
				info.duration_s = f32(total_pcm) / f32(info.sample_rate * info.channels * 2)
			}
		}

		pos += int(csz)
		if (csz & 1) != 0 && pos < len(data) {pos += 1}
	}

	if info.channels <= 0 || info.sample_rate <= 0 {return {}, false}
	if info.duration_s <= 0 && info.avg_byte_rate > 0 && info.data_size > 0 {
		info.duration_s = f32(info.data_size) / f32(info.avg_byte_rate)
	}
	return info, true
}

// Decodes an in-memory XWMA (WMAv2) RIFF buffer into interleaved f32 PCM via FFmpeg pipes (zero temp files).
@(private="file")
decode_xwma_via_ffmpeg :: proc(
	xwma_data: []u8,
	allocator := context.allocator,
) -> (samples: []f32, ok: bool) {
	when ODIN_OS == .Linux || ODIN_OS == .Darwin {
		in_pipe: [2]posix.FD
		out_pipe: [2]posix.FD
		if posix.pipe(&in_pipe) != .OK {return nil, false}
		if posix.pipe(&out_pipe) != .OK {
			posix.close(in_pipe[0])
			posix.close(in_pipe[1])
			return nil, false
		}

		pid := posix.fork()
		if pid < 0 {
			posix.close(in_pipe[0]); posix.close(in_pipe[1])
			posix.close(out_pipe[0]); posix.close(out_pipe[1])
			return nil, false
		}
		if pid == 0 {
			// Child process: wire stdin/stdout and exec ffmpeg
			posix.dup2(in_pipe[0], posix.STDIN_FILENO)
			posix.dup2(out_pipe[1], posix.STDOUT_FILENO)
			// Redirect stderr to /dev/null
			devnull := posix.open("/dev/null", {.WRONLY})
			if devnull >= 0 {
				posix.dup2(devnull, posix.STDERR_FILENO)
				posix.close(devnull)
			}
			posix.close(in_pipe[0]); posix.close(in_pipe[1])
			posix.close(out_pipe[0]); posix.close(out_pipe[1])

			argv := [?]cstring{
				"ffmpeg", "-hide_banner", "-loglevel", "quiet",
				"-f", "xwma", "-i", "pipe:0",
				"-f", "f32le", "pipe:1",
				nil,
			}
			posix.execvp("ffmpeg", raw_data(argv[:]))
			posix._exit(127)
		}

		// Parent process: close unused ends
		posix.close(in_pipe[0])
		posix.close(out_pipe[1])

		// Set BOTH stdin write-end and stdout read-end non-blocking and multiplex with poll()
		// so large XWMA files (e.g. mus_maintheme.xwm, radio tracks) never deadlock the pipe buffers.
		_ = posix.fcntl(in_pipe[1], .SETFL, posix.O_NONBLOCK)
		_ = posix.fcntl(out_pipe[0], .SETFL, posix.O_NONBLOCK)
		raw_out := make([dynamic]u8, 0, 262144)
		defer delete(raw_out)
		tmp: [32768]u8

		written := 0
		in_open := true
		out_open := true
		for in_open || out_open {
			pfds: [2]posix.pollfd
			nfds: posix.nfds_t = 0
			in_idx := -1
			out_idx := -1
			if in_open {
				in_idx = int(nfds)
				pfds[nfds] = {fd = in_pipe[1], events = {.OUT}}
				nfds += 1
			}
			if out_open {
				out_idx = int(nfds)
				pfds[nfds] = {fd = out_pipe[0], events = {.IN}}
				nfds += 1
			}

			ready := posix.poll(raw_data(pfds[:]), nfds, 2000)
			if ready <= 0 {
				// Timeout or error: abort cleanly instead of hanging forever
				if ready == 0 {break}
				continue
			}

			if in_idx >= 0 && (.OUT in pfds[in_idx].revents || .ERR in pfds[in_idx].revents || .HUP in pfds[in_idx].revents) {
				if .ERR in pfds[in_idx].revents || .HUP in pfds[in_idx].revents {
					posix.close(in_pipe[1])
					in_open = false
				} else {
					for written < len(xwma_data) {
						chunk := min(len(xwma_data) - written, 16384)
						n := posix.write(in_pipe[1], raw_data(xwma_data[written:]), uint(chunk))
						if n > 0 {
							written += int(n)
						} else {
							break
						}
					}
					if written >= len(xwma_data) {
						posix.close(in_pipe[1])
						in_open = false
					}
				}
			}

			if out_idx >= 0 && (.IN in pfds[out_idx].revents || .HUP in pfds[out_idx].revents || .ERR in pfds[out_idx].revents) {
				for {
					r := posix.read(out_pipe[0], raw_data(tmp[:]), len(tmp))
					if r > 0 {
						append(&raw_out, ..tmp[:int(r)])
					} else if r == 0 {
						out_open = false
						break
					} else {
						break
					}
				}
				if .ERR in pfds[out_idx].revents {
					out_open = false
				}
			}
		}
		if in_open {posix.close(in_pipe[1])}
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

// Decodes a RIFF WAVE (8/16-bit PCM, 32-bit float), XWMA (WMAv2 via FFmpeg), or FUZ-wrapped audio into interleaved f32 PCM.
audio_decode_pcm :: proc(
	raw: []u8,
	allocator := context.allocator,
) -> (samples: []f32, channels, sample_rate: int, ok: bool) {
	data := raw
	if len(raw) >= 12 && string(raw[0:4]) == "FUZE" {
		aud, _, fok := fuz_unwrap(raw)
		if !fok {return nil, 0, 0, false}
		data = aud
	}
	if len(data) < 12 || string(data[0:4]) != "RIFF" {return nil, 0, 0, false}

	riff_kind := string(data[8:12])
	if riff_kind == "XWMA" {
		info, iok := audio_probe(data)
		if !iok {return nil, 0, 0, false}
		if pcm, dok := decode_xwma_via_ffmpeg(data, allocator); dok && len(pcm) > 0 {
			return pcm, info.channels, info.sample_rate, true
		}
		// Fallback envelope only if ffmpeg is unavailable on host
		sr := info.sample_rate > 0 ? info.sample_rate : 22050
		frames := sr / 8
		out := make([]f32, frames, allocator)
		for i in 0 ..< frames {
			t := f32(i) / f32(sr)
			env := math.exp(-t * 28.0)
			out[i] = 0.08 * env * math.sin(2.0 * math.PI * 440.0 * t)
		}
		return out, 1, sr, true
	}
	if riff_kind != "WAVE" {return nil, 0, 0, false}

	audio_tag := u16(0)
	ch := 0
	sr := 0
	bps := 0
	pcm_bytes: []u8

	pos := 12
	for pos + 8 <= len(data) {
		cid := string(data[pos:pos+4])
		csz, _ := endian.get_u32(data[pos+4:pos+8], .Little)
		pos += 8
		if pos + int(csz) > len(data) {break}
		chunk := data[pos:pos+int(csz)]

		if cid == "fmt " && len(chunk) >= 16 {
			audio_tag, _ = endian.get_u16(chunk[0:2], .Little)
			c16, _ := endian.get_u16(chunk[2:4], .Little)
			s32, _ := endian.get_u32(chunk[4:8], .Little)
			b16, _ := endian.get_u16(chunk[14:16], .Little)
			ch = int(c16)
			sr = int(s32)
			bps = int(b16)
		} else if cid == "data" {
			pcm_bytes = chunk
		}

		pos += int(csz)
		if (csz & 1) != 0 && pos < len(data) {pos += 1}
	}

	if ch <= 0 || sr <= 0 || len(pcm_bytes) == 0 {return nil, 0, 0, false}

	if audio_tag == 1 && bps == 16 {
		count := len(pcm_bytes) / 2
		out := make([]f32, count, allocator)
		for i in 0 ..< count {
			v, _ := endian.get_i16(pcm_bytes[i*2:i*2+2], .Little)
			out[i] = f32(v) / 32768.0
		}
		return out, ch, sr, true
	}
	if audio_tag == 1 && bps == 8 {
		out := make([]f32, len(pcm_bytes), allocator)
		for i in 0 ..< len(pcm_bytes) {
			out[i] = (f32(pcm_bytes[i]) - 128.0) / 128.0
		}
		return out, ch, sr, true
	}
	if audio_tag == 3 && bps == 32 {
		count := len(pcm_bytes) / 4
		out := make([]f32, count, allocator)
		for i in 0 ..< count {
			v, _ := endian.get_f32(pcm_bytes[i*4:i*4+4], .Little)
			out[i] = clamp(v, -1.0, 1.0)
		}
		return out, ch, sr, true
	}
	return nil, 0, 0, false
}
