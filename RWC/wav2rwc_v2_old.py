#!/usr/bin/env python3
"""
wav2rwc_v2.py — Reference Encoder for RWC v0.2 Audio Format
Converts 16-bit Mono/Stereo PCM WAV into VBR compressed .rwc files.
Uses adaptive 4-mode slope-delta prediction (0/1/2/3/4-bit) with
4:1 Side subsampling and fixed 4 KB decoded PCM chunk alignment.
Zero MUL/DIV/FPU math required on decoder side (8086-486 ready).

Concept & Architecture : Erdogan Tan
Algorithm & Code       : Google Gemini (Google AI)
Date                   : December 19, 2026
License                : Free / Public Domain
"""

import os
import sys
import time
import struct
import wave

CHUNK_PCM_BYTES = 4096
SUBBLOCK_SIZE = 32
SEEK_THRESHOLD_BYTES = 65536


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

def evaluate_subblock_fast(samples, idx, end, prev2, prev1, is_side=False):
    gate = 40 if is_side else 4
    for sm in (0, 2, 1, 3):
        tp2, tp1 = prev2, prev1
        ok = True
        for k in range(idx, end):
            diff = tp1 - tp2
            if sm == 0:
                pred = tp1
            elif sm == 1:
                pred = tp1 + (diff >> 2)
            elif sm == 2:
                pred = tp1 + (diff >> 1)
            else:
                pred = tp1 + diff - (diff >> 2)
            if pred > 32767:
                pred = 32767
            elif pred < -32768:
                pred = -32768
            err = samples[k] - pred
            if err > gate or err < -gate:
                ok = False
                break
            tp2, tp1 = tp1, pred
        if ok:
            return 0, sm, 15

    best_score = 1 << 62
    best_cfg = (1, 2, 0)
    blk_energy = sum(abs(samples[k]) for k in range(idx, end)) >> 5
    rd_lambda = max(5500, blk_energy * (85 if is_side else 34))

    first_s = samples[idx]
    diff0 = prev1 - prev2
    p0 = (
        prev1,
        clamp16(prev1 + (diff0 >> 2)),
        clamp16(prev1 + (diff0 >> 1)),
        clamp16(prev1 + diff0 - (diff0 >> 2)),
    )
    abs_err0 = (
        abs(first_s - p0[0]),
        abs(first_s - p0[1]),
        abs(first_s - p0[2]),
        abs(first_s - p0[3]),
    )
    candidates = (
        (0, True, -1, 1, 4),
        (1, False, -2, 1, 8),
        (2, False, -4, 3, 12),
        (3, False, -8, 7, 16),
    )

    for bmode, is_1bit, min_q, max_q, byte_cost in candidates:
        base_cost = byte_cost * rd_lambda
        if base_cost >= best_score:
            continue
        max_pos = 2 if is_1bit else max_q

        for sm in range(4):
            e0 = abs_err0[sm]
            min_sh = 0
            while min_sh < 14 and e0 > ((max_pos + 1) << min_sh):
                min_sh += 1

            chosen_sh = 14
            for sh in range(min_sh, 15):
                tp2, tp1 = prev2, prev1
                overload = False
                half = (1 << (sh - 1)) if sh > 0 else 0
                lim1 = 2 << sh

                for k in range(idx, end):
                    diff = tp1 - tp2
                    if sm == 0:
                        pred = tp1
                    elif sm == 1:
                        pred = tp1 + (diff >> 2)
                    elif sm == 2:
                        pred = tp1 + (diff >> 1)
                    else:
                        pred = tp1 + diff - (diff >> 2)
                    pred = clamp16(pred)

                    err = samples[k] - pred
                    if is_1bit:
                        if err > lim1 or err < -lim1:
                            overload = True
                            break
                        qr = 1 if err >= 0 else -1
                    else:
                        if sh == 0:
                            qr = err
                        elif err >= 0:
                            qr = (err + half) >> sh
                        else:
                            qr = -((-err + half) >> sh)
                        if qr < min_q or qr > max_q:
                            overload = True
                            break
                    tp2, tp1 = tp1, clamp16(pred + (qr << sh))
                if not overload:
                    chosen_sh = sh
                    break

            tp2, tp1 = prev2, prev1
            sse = 0
            half = (1 << (chosen_sh - 1)) if chosen_sh > 0 else 0
            for k in range(idx, end):
                diff = tp1 - tp2
                if sm == 0:
                    pred = tp1
                elif sm == 1:
                    pred = tp1 + (diff >> 2)
                elif sm == 2:
                    pred = tp1 + (diff >> 1)
                else:
                    pred = tp1 + diff - (diff >> 2)
                pred = clamp16(pred)
                sk = samples[k]
                err = sk - pred
                if is_1bit:
                    q = 1 if err >= 0 else -1
                else:
                    if chosen_sh == 0:
                        q = err
                    elif err >= 0:
                        q = (err + half) >> chosen_sh
                    else:
                        q = -((-err + half) >> chosen_sh)
                    if q < min_q:
                        q = min_q
                    elif q > max_q:
                        q = max_q
                rec = clamp16(pred + (q << chosen_sh))
                d = sk - rec
                sse += d * d
                tp2, tp1 = tp1, rec

            score = sse + base_cost
            if score < best_score:
                best_score = score
                best_cfg = (bmode, sm, chosen_sh)

    return best_cfg

def encode_channel_v2(samples, is_side=False):
    s0, s1 = samples[0], samples[1]
    prev2, prev1 = s0, s1
    total = len(samples)
    sb_count = (total - 2 + SUBBLOCK_SIZE - 1) // SUBBLOCK_SIZE
    out_stream = bytearray(struct.pack("<hhBB", s0, s1, sb_count, 0))

    idx = 2
    while idx < total:
        end = idx + SUBBLOCK_SIZE if (idx + SUBBLOCK_SIZE) < total else total
        bmode, sm, sh = evaluate_subblock_fast(
            samples, idx, end, prev2, prev1, is_side=is_side
        )
        out_stream.append(((bmode & 3) << 6) | ((sm & 3) << 4) | (sh & 15))

        if bmode == 0 and sh == 15:
            for k in range(idx, end):
                diff = prev1 - prev2
                if sm == 0:
                    pred = prev1
                elif sm == 1:
                    pred = prev1 + (diff >> 2)
                elif sm == 2:
                    pred = prev1 + (diff >> 1)
                else:
                    pred = prev1 + diff - (diff >> 2)
                prev2, prev1 = prev1, clamp16(pred)

        elif bmode == 0:
            bits = [1] * SUBBLOCK_SIZE
            for bi, k in enumerate(range(idx, end)):
                diff = prev1 - prev2
                if sm == 0:
                    pred = prev1
                elif sm == 1:
                    pred = prev1 + (diff >> 2)
                elif sm == 2:
                    pred = prev1 + (diff >> 1)
                else:
                    pred = prev1 + diff - (diff >> 2)
                pred = clamp16(pred)
                if samples[k] - pred >= 0:
                    q, bits[bi] = 1, 1
                else:
                    q, bits[bi] = -1, 0
                prev2, prev1 = prev1, clamp16(pred + (q << sh))
            for i in range(0, SUBBLOCK_SIZE, 8):
                b = (
                    (bits[i] << 7) | (bits[i + 1] << 6)

                    | (bits[i + 2] << 5) | (bits[i + 3] << 4)
                    | (bits[i + 4] << 3) | (bits[i + 5] << 2)
                    | (bits[i + 6] << 1) | bits[i + 7]
                )
                out_stream.append(b)

        elif bmode == 1:
            qv = [0] * SUBBLOCK_SIZE
            half = (1 << (sh - 1)) if sh > 0 else 0
            for bi, k in enumerate(range(idx, end)):
                diff = prev1 - prev2
                if sm == 0:
                    pred = prev1
                elif sm == 1:
                    pred = prev1 + (diff >> 2)
                elif sm == 2:
                    pred = prev1 + (diff >> 1)
                else:
                    pred = prev1 + diff - (diff >> 2)
                pred = clamp16(pred)
                err = samples[k] - pred
                q = err if sh == 0 else (
                    (err + half) >> sh if err >= 0 else -((-err + half) >> sh)
                )
                q = -2 if q < -2 else (1 if q > 1 else q)
                qv[bi] = q & 3
                prev2, prev1 = prev1, clamp16(pred + (q << sh))
            for i in range(0, SUBBLOCK_SIZE, 4):
                out_stream.append(
                    (qv[i] << 6) | (qv[i + 1] << 4)

                    | (qv[i + 2] << 2) | qv[i + 3]
                )

        elif bmode == 2:
            qv = [0] * SUBBLOCK_SIZE
            half = (1 << (sh - 1)) if sh > 0 else 0
            for bi, k in enumerate(range(idx, end)):
                diff = prev1 - prev2
                if sm == 0:
                    pred = prev1
                elif sm == 1:
                    pred = prev1 + (diff >> 2)
                elif sm == 2:
                    pred = prev1 + (diff >> 1)
                else:
                    pred = prev1 + diff - (diff >> 2)
                pred = clamp16(pred)
                err = samples[k] - pred
                q = err if sh == 0 else (
                    (err + half) >> sh if err >= 0 else -((-err + half) >> sh)
                )
                q = -4 if q < -4 else (3 if q > 3 else q)
                qv[bi] = q & 7
                prev2, prev1 = prev1, clamp16(pred + (q << sh))
            for i in range(0, SUBBLOCK_SIZE, 8):
                v24 = (
                    (qv[i] << 21) | (qv[i + 1] << 18)

                    | (qv[i + 2] << 15) | (qv[i + 3] << 12)
                    | (qv[i + 4] << 9) | (qv[i + 5] << 6)
                    | (qv[i + 6] << 3) | qv[i + 7]
                )
                out_stream.extend(
                    ((v24 >> 16) & 255, (v24 >> 8) & 255, v24 & 255)
                )

        else:
            qv = [0] * SUBBLOCK_SIZE
            half = (1 << (sh - 1)) if sh > 0 else 0
            for bi, k in enumerate(range(idx, end)):
                diff = prev1 - prev2
                if sm == 0:
                    pred = prev1
                elif sm == 1:
                    pred = prev1 + (diff >> 2)
                elif sm == 2:
                    pred = prev1 + (diff >> 1)
                else:
                    pred = prev1 + diff - (diff >> 2)
                pred = clamp16(pred)
                err = samples[k] - pred
                q = err if sh == 0 else (
                    (err + half) >> sh if err >= 0 else -((-err + half) >> sh)
                )
                q = -8 if q < -8 else (7 if q > 7 else q)
                qv[bi] = q & 15
                prev2, prev1 = prev1, clamp16(pred + (q << sh))
            for i in range(0, SUBBLOCK_SIZE, 2):
                out_stream.append((qv[i] << 4) | qv[i + 1])

        idx = end
    return bytes(out_stream)


def main():
    if len(sys.argv) < 3:
        print_banner()
        print("Usage: python wav2rwc_v2.py <input.wav> <output.rwc> [--no-seek-table]")
        return

    t0 = time.time()
    in_wav, out_rwc = sys.argv[1], sys.argv[2]
    no_seek_table = "--no-seek-table" in sys.argv[3:]

    with wave.open(in_wav, "rb") as wf:
        channels = wf.getnchannels()
        sampwidth = wf.getsampwidth()
        sample_rate = wf.getframerate()

        if channels not in (1, 2) or sampwidth != 2:
            print("Error: Input must be 16-bit Mono or Stereo PCM WAV.")
            return

        orig_data_bytes = wf.getnframes() * channels * 2
        raw_frames = wf.readframes(wf.getnframes())

    rem = len(raw_frames) % CHUNK_PCM_BYTES
    if rem != 0:
        raw_frames += b"\x00" * (CHUNK_PCM_BYTES - rem)

    total_chunks = len(raw_frames) // CHUNK_PCM_BYTES
    bytes_per_sec = sample_rate * channels * 2
    chunks_per_sec = max(1, round(bytes_per_sec / CHUNK_PCM_BYTES))
    seek_step_chunks = chunks_per_sec * 5

    encoded_chunks = []
    total_payload_bytes = 0
    for c in range(total_chunks):
        chunk_raw = raw_frames[c * CHUNK_PCM_BYTES : (c + 1) * CHUNK_PCM_BYTES]
        samples = struct.unpack("<" + "h" * (CHUNK_PCM_BYTES // 2), chunk_raw)

        if channels == 2:
            mid_ch = [
                clamp16((samples[i] + samples[i + 1] + 1) >> 1)
                for i in range(0, len(samples), 2)
            ]
            side_full = [
                clamp16(samples[i] - samples[i + 1])
                for i in range(0, len(samples), 2)
            ]
            side_sub = [
                clamp16(
                    (side_full[i] + side_full[i + 1]
                     + side_full[i + 2] + side_full[i + 3] + 2) >> 2
                )
                for i in range(0, len(side_full), 4)
            ]
            enc_m = encode_channel_v2(mid_ch, is_side=False)
            enc_s = encode_channel_v2(side_sub, is_side=True)
            payload = enc_m + enc_s
            mid_len = len(enc_m)
        else:
            payload = encode_channel_v2(list(samples), is_side=False)
            mid_len = len(payload)

        encoded_chunks.append((mid_len, payload))
        total_payload_bytes += 8 + len(payload)

    est_total_size = 32 + total_payload_bytes
    if no_seek_table or est_total_size <= SEEK_THRESHOLD_BYTES:
        seek_entries = 0
        seek_step = 0
    else:
        seek_step = seek_step_chunks
        seek_entries = (total_chunks + seek_step - 1) // seek_step

    first_chunk_offset = 32 + (seek_entries * 4)
    seek_offsets = []
    cur_off = first_chunk_offset
    for idx_c, (_, payload) in enumerate(encoded_chunks):
        if seek_entries > 0 and (idx_c % seek_step) == 0:
            seek_offsets.append(cur_off)
        cur_off += 8 + len(payload)

    with open(out_rwc, "wb") as out_f:
        file_hdr = struct.pack(
            "<4sBBHIIIHH8s",
            b"RWC\x02",
            channels,
            16,
            sample_rate,
            CHUNK_PCM_BYTES,
            total_chunks,
            orig_data_bytes,
            seek_entries,
            seek_step,
            b"\x00" * 8,
        )
        out_f.write(file_hdr)

        if seek_entries > 0:
            out_f.write(struct.pack("<" + "I" * seek_entries, *seek_offsets))

        prev_payload_len = 0
        for mid_len, payload in encoded_chunks:
            plen = len(payload)
            out_f.write(
                struct.pack("<HHHBB", plen, mid_len, prev_payload_len, 0, 2)
            )
            out_f.write(payload)
            prev_payload_len = plen

    elapsed = time.time() - t0
    orig_kb = orig_data_bytes / 1024.0
    comp_kb = os.path.getsize(out_rwc) / 1024.0
    ch_label = "Stereo" if channels == 2 else "Mono"
    print(
        f"Encoded RWC v0.2 ({sample_rate} Hz {ch_label}): "
        f"{orig_kb:.1f} KB -> {comp_kb:.1f} KB "
        f"(Ratio: {orig_kb / comp_kb:.2f}x, Seek: {seek_entries}, "
        f"Time: {elapsed:.2f}s)"
    )


if __name__ == "__main__":
    main()


