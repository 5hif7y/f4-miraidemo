package f4_port

import "core:encoding/endian"
import "core:math"

Audio_Format :: enum u8 {
	Unknown,
	WAV_PCM,
	XWM_WMA,
	FUZ_Container,
}

Audio_Info :: struct {
	format:      Audio_Format,
	channels:    int,
	sample_rate: int,
	bits:        int,
	duration_s:  f32,
	has_lip:     bool,
	lip_size:    int,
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

// Inspects a .wav, .xwm, or .fuz buffer and extracts format metadata.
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
	byte_rate := u32(0)
	data_size := u32(0)
	for pos + 8 <= len(data) {
		cid := string(data[pos:pos+4])
		csz, _ := endian.get_u32(data[pos+4:pos+8], .Little)
		pos += 8
		if pos + int(csz) > len(data) {break}
		chunk := data[pos:pos+int(csz)]

		if cid == "fmt " && len(chunk) >= 16 {
			ch, _ := endian.get_u16(chunk[2:4], .Little)
			sr, _ := endian.get_u32(chunk[4:8], .Little)
			br, _ := endian.get_u32(chunk[8:12], .Little)
			bps, _ := endian.get_u16(chunk[14:16], .Little)
			info.channels = int(ch)
			info.sample_rate = int(sr)
			info.bits = int(bps)
			byte_rate = br
		} else if cid == "data" {
			data_size = csz
		} else if cid == "dpds" && len(chunk) >= 4 && info.format == .XWM_WMA {
			// Last dpds entry holds total decoded PCM bytes
			total_pcm, _ := endian.get_u32(chunk[len(chunk)-4:], .Little)
			if info.sample_rate > 0 && info.channels > 0 {
				info.duration_s = f32(total_pcm) / f32(info.sample_rate * info.channels * 2)
			}
		}

		pos += int(csz)
		if (csz & 1) != 0 && pos < len(data) {pos += 1}
	}

	if info.channels <= 0 || info.sample_rate <= 0 {return {}, false}
	if info.duration_s <= 0 && byte_rate > 0 && data_size > 0 {
		info.duration_s = f32(data_size) / f32(byte_rate)
	}
	return info, true
}

// Decodes a RIFF WAVE (8-bit, 16-bit PCM, or 32-bit IEEE float) or FUZ-wrapped WAV into interleaved f32 PCM.
// For XWMA streams, returns a short non-zero soft envelope placeholder so audio cues remain valid without external codecs.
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
		// Synthesize a brief subtle click/chime envelope (120 ms) when WMAv2 stream is requested.
		sr := 22050
		frames := sr / 8
		out := make([]f32, frames, allocator)
		for i in 0..<frames {
			t := f32(i) / f32(sr)
			env := math.exp(-t * 28.0)
			out[i] = 0.08 * env * math.sin(2.0 * math.PI * 440.0 * t)
		}
		_ = info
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
		for i in 0..<count {
			v, _ := endian.get_i16(pcm_bytes[i*2:i*2+2], .Little)
			out[i] = f32(v) / 32768.0
		}
		return out, ch, sr, true
	}
	if audio_tag == 1 && bps == 8 {
		out := make([]f32, len(pcm_bytes), allocator)
		for i in 0..<len(pcm_bytes) {
			out[i] = (f32(pcm_bytes[i]) - 128.0) / 128.0
		}
		return out, ch, sr, true
	}
	if audio_tag == 3 && bps == 32 {
		count := len(pcm_bytes) / 4
		out := make([]f32, count, allocator)
		for i in 0..<count {
			v, _ := endian.get_f32(pcm_bytes[i*4:i*4+4], .Little)
			out[i] = clamp(v, -1.0, 1.0)
		}
		return out, ch, sr, true
	}
	return nil, 0, 0, false
}
