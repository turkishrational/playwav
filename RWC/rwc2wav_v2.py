#!/usr/bin/env python3
"""
rwc2wav_v2.py — Reference Decoder for RWC v0.2 Audio Format
Decompresses RWC v0.2 (.rwc) files back into standard PCM WAV.
Reconstructs 16-bit Mono/Stereo audio using pure integer shift/add
arithmetic (zero MUL, DIV, or FPU instructions) with 4 KB chunk
alignment and optional uint32 seek table support.

Concept & Architecture : Erdogan Tan
Algorithm & Code       : Google Gemini (Google AI)
Date                   : December 19, 2026
License                : Free / Public Domain
"""

import sys
import struct
import wave

SUBBLOCK_SIZE = 32


def print_banner():
    print("; 19/12/2026")
    print("; --------------------------------------------------")
    print("; RWC — Retro Wave Compressed Audio Format (v0.2)")
    print("; Concept & Architecture : Erdogan Tan")
    print("; Algorithm & Code       : Google Gemini (Google AI)")
    print("; Date                   : December 19, 2026")
    print("; License                : Free / Public Domain")
    print("; --------------------------------------------------")


def clamp16(val):
    if val > 32767:
        return 32767
    if val < -32768:
        return -32768
    return val


def sign_extend_2bit(n):
    return n - 4 if (n & 0x02) else n


def sign_extend_3bit(n):
    return n - 8 if (n & 0x04) else n


def sign_extend_4bit(n):
    return n - 16 if (n & 0x08) else n


def predict_sample(prev2, prev1, slope_mode):
    diff = prev1 - prev2
    if slope_mode == 0:
        pred = prev1
    elif slope_mode == 1:
        pred = prev1 + (diff >> 2)
    elif slope_mode == 2:
        pred = prev1 + (diff >> 1)
    else:
        pred = prev1 + diff - (diff >> 2)
    return clamp16(pred)


def decode_channel_v2(buf, sample_count):
    s0, s1, sb_count, _ = struct.unpack_from("<hhBB", buf, 0)
    pos = 6
    out = [0] * sample_count
    out[0], out[1] = s0, s1
    prev2, prev1 = s0, s1
    idx = 2

    for _ in range(sb_count):
        if idx >= sample_count:
            break
        ctrl = buf[pos]
        pos += 1
        bmode = (ctrl >> 6) & 0x03
        sm = (ctrl >> 4) & 0x03
        sh = ctrl & 0x0F
        end = min(idx + SUBBLOCK_SIZE, sample_count)

        if bmode == 0 and sh == 15:
            while idx < end:
                pred = predict_sample(prev2, prev1, sm)
                out[idx] = pred
                prev2, prev1 = prev1, pred
                idx += 1
        elif bmode == 0:
            b_idx = 0
            while idx < end:
                bv = buf[pos + (b_idx >> 3)]
                bit = (bv >> (7 - (b_idx & 7))) & 1
                b_idx += 1
                q = 1 if bit else -1
                pred = predict_sample(prev2, prev1, sm)
                rec = clamp16(pred + (q << sh))
                out[idx] = rec
                prev2, prev1 = prev1, rec
                idx += 1
            pos += 4
        elif bmode == 1:
            b_idx = 0
            while idx < end:
                bv = buf[pos + (b_idx >> 2)]
                raw_q = (bv >> (6 - ((b_idx & 3) << 1))) & 3
                b_idx += 1
                pred = predict_sample(prev2, prev1, sm)
                rec = clamp16(pred + (sign_extend_2bit(raw_q) << sh))
                out[idx] = rec
                prev2, prev1 = prev1, rec
                idx += 1
            pos += 8
        elif bmode == 2:
            g_pos = pos
            rem = end - idx
            while rem > 0:
                v24 = (buf[g_pos] << 16) | (buf[g_pos + 1] << 8) | buf[g_pos + 2]
                g_pos += 3
                take = 8 if rem >= 8 else rem
                for k in range(take):
                    raw_q = (v24 >> (21 - k * 3)) & 7
                    pred = predict_sample(prev2, prev1, sm)
                    rec = clamp16(pred + (sign_extend_3bit(raw_q) << sh))
                    out[idx] = rec
                    prev2, prev1 = prev1, rec
                    idx += 1
                rem -= take
            pos += 12
        else:
            b_idx = 0
            while idx < end:
                bv = buf[pos + (b_idx >> 1)]
                raw_q = ((bv >> 4) & 15) if ((b_idx & 1) == 0) else (bv & 15)
                b_idx += 1
                pred = predict_sample(prev2, prev1, sm)
                rec = clamp16(pred + (sign_extend_4bit(raw_q) << sh))
                out[idx] = rec
                prev2, prev1 = prev1, rec
                idx += 1
            pos += 16

    return out

def main():
    if len(sys.argv) < 3:
        print_banner()
        print("Usage: python rwc2wav_v2.py <input.rwc> <output.wav> [--force-stereo]")
        return

    in_rwc, out_wav = sys.argv[1], sys.argv[2]
    force_stereo = "--force-stereo" in sys.argv[3:]

    with open(in_rwc, "rb") as in_f:
        file_hdr = in_f.read(32)
        (
            magic, channels, bits, sample_rate, chunk_pcm_bytes,
            total_chunks, orig_data_bytes, seek_entries, seek_step, _
        ) = struct.unpack("<4sBBHIIIHH8s", file_hdr)

        if magic != b"RWC\x02":
            print("Error: Invalid or unsupported RWC v0.2 file header.")
            return

        if seek_entries > 0:
            in_f.seek(32 + seek_entries * 4)

        out_channels = 2 if (channels == 1 and force_stereo) else channels
        samples_per_ch = chunk_pcm_bytes >> (2 if channels == 2 else 1)
        written_bytes = 0
        target_total_bytes = (
            orig_data_bytes * 2
            if (channels == 1 and force_stereo)
            else orig_data_bytes
        )

        with wave.open(out_wav, "wb") as wf:
            wf.setnchannels(out_channels)
            wf.setsampwidth(bits >> 3)
            wf.setframerate(sample_rate)

            for _ in range(total_chunks):
                chunk_hdr = in_f.read(8)
                (
                    payload_len, enc_m_len, prev_payload_len, _, profile
                ) = struct.unpack("<HHHBB", chunk_hdr)
                payload = in_f.read(payload_len)

                if channels == 2:
                    mid_ch = decode_channel_v2(payload[:enc_m_len], samples_per_ch)
                    side_sub = decode_channel_v2(
                        payload[enc_m_len:], samples_per_ch >> 2
                    )
                    pcm_out = bytearray(chunk_pcm_bytes)
                    sub_len = len(side_sub)
                    for i in range(sub_len):
                        s0 = side_sub[i]
                        s4 = side_sub[i + 1] if (i + 1) < sub_len else s0
                        s2 = (s0 + s4) >> 1
                        s1 = (s0 + s2) >> 1
                        s3 = (s2 + s4) >> 1
                        base_idx = i << 2
                        for step, sv in enumerate((s0, s1, s2, s3)):
                            f_idx = base_idx + step
                            M = mid_ch[f_idx]
                            hs = sv >> 1
                            struct.pack_into(
                                "<hh", pcm_out, f_idx << 2,
                                clamp16(M + hs), clamp16(M - hs)
                            )
                else:
                    mono_ch = decode_channel_v2(payload[:enc_m_len], samples_per_ch)
                    if force_stereo:
                        pcm_out = bytearray(chunk_pcm_bytes * 2)
                        for i in range(samples_per_ch):
                            v = mono_ch[i]
                            struct.pack_into("<hh", pcm_out, i << 2, v, v)
                    else:
                        pcm_out = bytearray(chunk_pcm_bytes)
                        for i in range(samples_per_ch):
                            struct.pack_into("<h", pcm_out, i << 1, mono_ch[i])

                rem = target_total_bytes - written_bytes
                if rem < len(pcm_out):
                    wf.writeframes(pcm_out[:rem])
                    written_bytes += rem
                else:
                    wf.writeframes(pcm_out)
                    written_bytes += len(pcm_out)

    ch_label = "Stereo" if out_channels == 2 else "Mono"
    print(f"Decoded RWC v0.2 ({sample_rate} Hz {ch_label}) -> {out_wav}")


if __name__ == "__main__":
    main()

