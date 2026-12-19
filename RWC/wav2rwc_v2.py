#!/usr/bin/env python3
"""
wav2rwc_v2.py — Reference Encoder for RWC v0.2 (Target: 6.2x - 7.5x Compression)
Features:
  - Fixed 4096-byte (4 KB) decoded PCM chunk size
  - 4 bit-width modes per 32-sample sub-block:
      0: 1-bit (4 bytes  - 8 samples/byte, -1/+1, or exact silence when shift=0)
      1: 2-bit (8 bytes  - 4 samples/byte, -2..+1)
      2: 3-bit (12 bytes - 8 samples/3 bytes, -4..+3)
      3: 4-bit (16 bytes - 2 samples/byte, -8..+7)
  - 4:1 horizontal subsampling on Side (L-R) channel with integer linear interpolation
"""

import os
import sys
import struct
import wave

CHUNK_PCM_BYTES = 4096   # Fixed 4 KB output buffer size
SUBBLOCK_SIZE = 32       # 32 samples per sub-block

def clamp16(val):
    if val > 32767:
        return 32767
    if val < -32768:
        return -32768
    return val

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

def quantize_val(err, sh, min_q, max_q):
    if sh == 0:
        q = err
    elif err >= 0:
        q = (err + (1 << (sh - 1))) >> sh
    else:
        q = -((-err + (1 << (sh - 1))) >> sh)
    if q < min_q:
        return min_q
    if q > max_q:
        return max_q
    return q

def evaluate_subblock(samples, idx, end, prev2, prev1, is_side=False):
    # Check exact silence / zero-error first -> encoded as bmode=0, sh=15 (special 0-byte marker)
    gate = 40 if is_side else 4
    for sm in (0, 2, 1, 3):
        tp2, tp1 = prev2, prev1
        max_abs_err = 0
        for k in range(idx, end):
            pred = predict_sample(tp2, tp1, sm)
            err = abs(samples[k] - pred)
            if err > max_abs_err:
                max_abs_err = err
            tp2, tp1 = tp1, pred
        if max_abs_err <= gate:
            return 0, sm, 15  # sh=15 signals 0-byte silent/exact sub-block

    best_score = float("inf")
    best_cfg = (1, 2, 0)

    blk_energy = sum(abs(samples[k]) for k in range(idx, end)) >> 5
    rd_lambda = max(5500, blk_energy * (85 if is_side else 34))

    # Candidates: (bmode, is_1bit, min_q, max_q, byte_cost)
    candidates = [
        (0, True,  -1, 1, 4),    # 1-bit (+/- 1 step, 4 bytes)
        (1, False, -2, 1, 8),    # 2-bit (8 bytes)
        (2, False, -4, 3, 12),   # 3-bit (12 bytes)
        (3, False, -8, 7, 16),   # 4-bit (16 bytes)
    ]

    for bmode, is_1bit, min_q, max_q, byte_cost in candidates:
        for sm in range(4):
            chosen_sh = 14
            for sh in range(15):
                tp2, tp1 = prev2, prev1
                overload = False
                for k in range(idx, end):
                    pred = predict_sample(tp2, tp1, sm)
                    err = samples[k] - pred
                    if is_1bit:
                        q_raw = 1 if err >= 0 else -1
                        if abs(err) > (2 << sh):
                            overload = True
                            break
                    else:
                        if sh == 0:
                            q_raw = err
                        elif err >= 0:
                            q_raw = (err + (1 << (sh - 1))) >> sh
                        else:
                            q_raw = -((-err + (1 << (sh - 1))) >> sh)
                        if q_raw < min_q or q_raw > max_q:
                            overload = True
                            break
                    tp2, tp1 = tp1, clamp16(pred + (q_raw << sh))
                if not overload:
                    chosen_sh = sh
                    break

            tp2, tp1 = prev2, prev1
            sse = 0
            for k in range(idx, end):
                pred = predict_sample(tp2, tp1, sm)
                err = samples[k] - pred
                if is_1bit:
                    q = 1 if err >= 0 else -1
                else:
                    q = quantize_val(err, chosen_sh, min_q, max_q)
                rec = clamp16(pred + (q << chosen_sh))
                d = samples[k] - rec
                sse += d * d
                tp2, tp1 = tp1, rec

            score = sse + (byte_cost * rd_lambda)
            if score < best_score:
                best_score = score
                best_cfg = (bmode, sm, chosen_sh)

    return best_cfg

def encode_channel_v2(samples, is_side=False):
    s0, s1 = samples[0], samples[1]
    prev2, prev1 = s0, s1

    out_stream = bytearray()
    sb_count = (len(samples) - 2 + SUBBLOCK_SIZE - 1) // SUBBLOCK_SIZE
    out_stream += struct.pack("<hhBB", s0, s1, sb_count, 0)

    idx = 2
    total = len(samples)

    while idx < total:
        end = min(idx + SUBBLOCK_SIZE, total)
        bmode, sm, sh = evaluate_subblock(samples, idx, end, prev2, prev1, is_side=is_side)

        ctrl = ((bmode & 0x03) << 6) | ((sm & 0x03) << 4) | (sh & 0x0F)
        out_stream.append(ctrl)

        if bmode == 0 and sh == 15:
            # 0-byte exact/silent sub-block
            for k in range(idx, end):
                pred = predict_sample(prev2, prev1, sm)
                prev2, prev1 = prev1, pred

        elif bmode == 0:
            # 1-bit mode: 8 samples per byte (4 bytes total), bit 1 -> +1, bit 0 -> -1
            bits_list = []
            for k in range(idx, end):
                pred = predict_sample(prev2, prev1, sm)
                err = samples[k] - pred
                if err >= 0:
                    q = 1
                    bits_list.append(1)
                else:
                    q = -1
                    bits_list.append(0)
                prev2, prev1 = prev1, clamp16(pred + (q << sh))
            while len(bits_list) < SUBBLOCK_SIZE:
                bits_list.append(1)
            for i in range(0, SUBBLOCK_SIZE, 8):
                b = 0
                for bit_i in range(8):
                    b = (b << 1) | bits_list[i + bit_i]
                out_stream.append(b)

        elif bmode == 1:
            # 2-bit: 4 samples per byte (8 bytes total)
            q_vals = []
            for k in range(idx, end):
                pred = predict_sample(prev2, prev1, sm)
                q = quantize_val(samples[k] - pred, sh, -2, 1)
                q_vals.append(q & 0x03)
                prev2, prev1 = prev1, clamp16(pred + (q << sh))
            while len(q_vals) < SUBBLOCK_SIZE:
                q_vals.append(0)
            for i in range(0, SUBBLOCK_SIZE, 4):
                b = (q_vals[i] << 6) | (q_vals[i + 1] << 4) | (q_vals[i + 2] << 2) | q_vals[i + 3]
                out_stream.append(b)

        elif bmode == 2:
            # 3-bit: 8 samples packed into 3 bytes (12 bytes total)
            q_vals = []
            for k in range(idx, end):
                pred = predict_sample(prev2, prev1, sm)
                q = quantize_val(samples[k] - pred, sh, -4, 3)
                q_vals.append(q & 0x07)
                prev2, prev1 = prev1, clamp16(pred + (q << sh))
            while len(q_vals) < SUBBLOCK_SIZE:
                q_vals.append(0)
            for i in range(0, SUBBLOCK_SIZE, 8):
                v24 = (
                    (q_vals[i] << 21)
                    | (q_vals[i + 1] << 18)
                    | (q_vals[i + 2] << 15)
                    | (q_vals[i + 3] << 12)
                    | (q_vals[i + 4] << 9)
                    | (q_vals[i + 5] << 6)
                    | (q_vals[i + 6] << 3)
                    | q_vals[i + 7]
                )
                out_stream.append((v24 >> 16) & 0xFF)
                out_stream.append((v24 >> 8) & 0xFF)
                out_stream.append(v24 & 0xFF)

        else:
            # 4-bit: 2 samples per byte (16 bytes total)
            q_vals = []
            for k in range(idx, end):
                pred = predict_sample(prev2, prev1, sm)
                q = quantize_val(samples[k] - pred, sh, -8, 7)
                q_vals.append(q & 0x0F)
                prev2, prev1 = prev1, clamp16(pred + (q << sh))
            while len(q_vals) < SUBBLOCK_SIZE:
                q_vals.append(0)
            for i in range(0, SUBBLOCK_SIZE, 2):
                b = (q_vals[i] << 4) | q_vals[i + 1]
                out_stream.append(b)

        idx = end

    return bytes(out_stream)

def main():
    if len(sys.argv) < 3:
        print("Usage: python wav2rwc_v2.py <input.wav> <output.rwc>")
        return

    in_wav, out_rwc = sys.argv[1], sys.argv[2]

    with wave.open(in_wav, "rb") as wf:
        channels = wf.getnchannels()
        sampwidth = wf.getsampwidth()
        sample_rate = wf.getframerate()

        if channels not in (1, 2) or sampwidth != 2:
            print("Error: Input must be a 16-bit Mono or Stereo PCM WAV file.")
            return

        orig_data_bytes = wf.getnframes() * channels * 2
        raw_frames = wf.readframes(wf.getnframes())

    rem = len(raw_frames) % CHUNK_PCM_BYTES
    if rem != 0:
        raw_frames += b"\x00" * (CHUNK_PCM_BYTES - rem)

    total_chunks = len(raw_frames) // CHUNK_PCM_BYTES

    with open(out_rwc, "wb") as out_f:
        file_hdr = struct.pack(
            "<4sBBHIII12s",
            b"RWC\x02",
            channels,
            16,
            sample_rate,
            CHUNK_PCM_BYTES,
            total_chunks,
            orig_data_bytes,
            b"\x00" * 12,
        )
        out_f.write(file_hdr)

        for c in range(total_chunks):
            chunk_raw = raw_frames[c * CHUNK_PCM_BYTES : (c + 1) * CHUNK_PCM_BYTES]
            samples = struct.unpack("<" + "h" * (CHUNK_PCM_BYTES // 2), chunk_raw)

            if channels == 2:
                mid_ch = [clamp16((samples[i] + samples[i + 1] + 1) >> 1) for i in range(0, len(samples), 2)]
                side_full = [clamp16(samples[i] - samples[i + 1]) for i in range(0, len(samples), 2)]
                side_sub = [
                    clamp16((side_full[i] + side_full[i + 1] + side_full[i + 2] + side_full[i + 3] + 2) >> 2)
                    for i in range(0, len(side_full), 4)
                ]

                enc_m = encode_channel_v2(mid_ch, is_side=False)
                enc_s = encode_channel_v2(side_sub, is_side=True)
                payload = enc_m + enc_s
                out_f.write(struct.pack("<HBHHB", len(payload), 2, len(enc_m), 0, 0))
                out_f.write(payload)
            else:
                enc_m = encode_channel_v2(list(samples), is_side=False)
                out_f.write(struct.pack("<HBHHB", len(enc_m), 2, len(enc_m), 0, 0))
                out_f.write(enc_m)

    orig_kb = orig_data_bytes / 1024.0
    comp_kb = os.path.getsize(out_rwc) / 1024.0
    ch_label = "Stereo" if channels == 2 else "Mono"
    print(f"Encoded RWC v0.2 ({sample_rate} Hz {ch_label}): {orig_kb:.1f} KB -> {comp_kb:.1f} KB (Ratio: {orig_kb / comp_kb:.2f}x)")

if __name__ == "__main__":
    main()
