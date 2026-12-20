#!/usr/bin/env python3
"""
wav2rwc_v2.py - Reference Encoder for RWC v0.2 (Retro Wave Compressed Audio)
Concept & Architecture : Erdogan Tan
Algorithm & Code       : Google Gemini (Google AI)
Date                   : December 20, 2026
License                : Free / Public Domain
"""

import os
import struct
import sys
import wave

CHUNK_PCM_BYTES = 4096
SEEK_THRESHOLD_BYTES = 65536
SUBBLOCK_SIZE = 32


def clamp16(val: int) -> int:
    if val > 32767:
        return 32767
    if val < -32768:
        return -32768
    return val


def predict_next(prev1: int, prev2: int, sm: int) -> int:
    if sm == 0:
        return prev1
    diff = prev1 - prev2
    if sm == 1:
        slope = diff >> 2
    elif sm == 2:
        slope = diff >> 1
    else:
        slope = diff - (diff >> 2)
    return clamp16(prev1 + slope)


def encode_subblock(samples, prev1: int, prev2: int):
    n = len(samples)
    best_cost = 1 << 62
    best_ctrl = 0
    best_bytes = b""
    best_p1 = prev1
    best_p2 = prev2

    for sm in range(4):
        # 1. Check 0-bit mode (sh = 15, bmode = 0)
        p1, p2 = prev1, prev2
        err_sq = 0
        for s in samples:
            pred = predict_next(p1, p2, sm)
            d = s - pred
            err_sq += d * d
            p2, p1 = p1, pred
        # Small bias favoring 0-bit on near-silence (natural noise floor smoothing)
        cost0 = err_sq
        if cost0 < best_cost and err_sq <= n * 16:
            best_cost = cost0
            best_ctrl = (0 << 6) | (sm << 4) | 15
            best_bytes = b""
            best_p1, best_p2 = p1, p2

        # 2. Check bmode 0..3 (1-bit, 2-bit, 3-bit, 4-bit)
        for bmode in range(4):
            q_min = -(1 << bmode)
            q_max = (1 << bmode) - 1
            bit_width = bmode + 1
            byte_len = (n * bit_width + 7) // 8
            rate_penalty = byte_len * 24

            for sh in range(15):
                p1, p2 = prev1, prev2
                err_sq = 0
                qs = []
                half = (1 << (sh - 1)) if sh > 0 else 0
                for s in samples:
                    pred = predict_next(p1, p2, sm)
                    diff = s - pred
                    if diff >= 0:
                        q = (diff + half) >> sh
                    else:
                        q = -((-diff + half) >> sh)
                    if q < q_min:
                        q = q_min
                    elif q > q_max:
                        q = q_max
                    rec = clamp16(pred + (q << sh))
                    d = s - rec
                    err_sq += d * d
                    qs.append(q)
                    p2, p1 = p1, rec

                cost = err_sq + rate_penalty
                if cost < best_cost:
                    best_cost = cost
                    best_ctrl = (bmode << 6) | (sm << 4) | sh
                    best_p1, best_p2 = p1, p2

                    # Pack quantized values (MSB-first per subblock)
                    if bmode == 0:
                        # 1-bit: -1 -> 0, +1 -> 1 (32 bits = 4 bytes)
                        w = 0
                        for i in range(32):
                            bit = 1 if (i < n and qs[i] > 0) else 0
                            w = (w << 1) | bit
                        best_bytes = struct.pack(">I", w)
                    elif bmode == 1:
                        # 2-bit signed (-2..+1) -> two 32-bit words (8 bytes)
                        w0 = 0
                        for i in range(16):
                            v = (qs[i] & 0x03) if i < n else 0
                            w0 = (w0 << 2) | v
                        w1 = 0
                        for i in range(16, 32):
                            v = (qs[i] & 0x03) if i < n else 0
                            w1 = (w1 << 2) | v
                        best_bytes = struct.pack(">II", w0, w1)
                    elif bmode == 2:
                        # 3-bit signed (-4..+3) -> 4 groups of 24-bit (12 bytes)
                        out_b = bytearray()
                        for g in range(4):
                            v24 = 0
                            for k in range(8):
                                idx = g * 8 + k
                                v = (qs[idx] & 0x07) if idx < n else 0
                                v24 = (v24 << 3) | v
                            out_b.append((v24 >> 16) & 0xFF)
                            out_b.append((v24 >> 8) & 0xFF)
                            out_b.append(v24 & 0xFF)
                        best_bytes = bytes(out_b)
                    else:
                        # 4-bit signed (-8..+7) -> 16 bytes (hi nibble first)
                        out_b = bytearray()
                        for i in range(0, 32, 2):
                            hi = (qs[i] & 0x0F) if i < n else 0
                            lo = (qs[i + 1] & 0x0F) if (i + 1) < n else 0
                            out_b.append((hi << 4) | lo)
                        best_bytes = bytes(out_b)

    return bytes([best_ctrl]) + best_bytes, best_p1, best_p2


def encode_channel(samples) -> bytes:
    cnt = len(samples)
    if cnt == 0:
        return b""
    s0 = clamp16(samples[0])
    s1 = clamp16(samples[1]) if cnt > 1 else s0
    rem = samples[2:]
    sb_count = (len(rem) + SUBBLOCK_SIZE - 1) // SUBBLOCK_SIZE

    out = bytearray()
    out += struct.pack("<hhBB", s0, s1, sb_count, 0)

    p2, p1 = s0, s1
    for i in range(0, len(rem), SUBBLOCK_SIZE):
        blk = rem[i : i + SUBBLOCK_SIZE]
        enc_blk, p1, p2 = encode_subblock(blk, p1, p2)
        out += enc_blk

    return bytes(out)


def apply_stereo_wide(side_val: int, wide_mode: int) -> int:
    """Pure integer/shift stereo width enhancement on Side channel."""
    if wide_mode == 1:      # 1.25x (+25%)
        side_val = side_val + (side_val >> 2)
    elif wide_mode == 2:    # 1.50x (+50%)
        side_val = side_val + (side_val >> 1)
    elif wide_mode == 3:    # 2.00x (+100%)
        side_val = side_val << 1
    return clamp16(side_val)


def encode_wav_to_rwc(wav_path: str, rwc_path: str, wide_mode: int = 0, seek_sec: int = 5):
    with wave.open(wav_path, "rb") as wf:
        channels = wf.getnchannels()
        sampwidth = wf.getsampwidth()
        sample_rate = wf.getframerate()
        nframes = wf.getnframes()

        if channels not in (1, 2):
            raise ValueError("Only Mono (1) and Stereo (2) WAV files are supported.")
        if sampwidth not in (1, 2):
            raise ValueError("Only 8-bit and 16-bit PCM WAV files are supported.")

        raw = wf.readframes(nframes)

    # Convert input PCM to 16-bit signed list
    if sampwidth == 2:
        total_samples = len(raw) // 2
        pcm16 = list(struct.unpack(f"<{total_samples}h", raw))
    else:
        pcm16 = [(b - 128) << 8 for b in raw]

    orig_data_bytes = len(pcm16) * 2
    samples_per_chunk = CHUNK_PCM_BYTES // 2  # 2048 16-bit values (1024 stereo frames or 2048 mono)
    total_chunks = (len(pcm16) + samples_per_chunk - 1) // samples_per_chunk

    # Pad final chunk with zeros if needed
    padded_len = total_chunks * samples_per_chunk
    if len(pcm16) < padded_len:
        pcm16.extend([0] * (padded_len - len(pcm16)))

    # Seek table setup (for files > 64 KB)
    if orig_data_bytes > SEEK_THRESHOLD_BYTES and seek_sec > 0:
        frames_per_chunk = samples_per_chunk // channels
        seek_step = max(1, round((sample_rate * seek_sec) / frames_per_chunk))
        seek_entries = (total_chunks + seek_step - 1) // seek_step
    else:
        seek_step = 0
        seek_entries = 0

    first_chunk_offset = 32 + (seek_entries * 4)
    seek_offsets = []
    encoded_chunks = bytearray()
    prev_plen = 0

    for c_idx in range(total_chunks):
        if seek_entries > 0 and (c_idx % seek_step) == 0:
            seek_offsets.append(first_chunk_offset + len(encoded_chunks))

        base = c_idx * samples_per_chunk
        blk = pcm16[base : base + samples_per_chunk]

        if channels == 1:
            mid_bytes = encode_channel(blk)
            payload = mid_bytes
            mid_plen = len(mid_bytes)
        else:
            mid = []
            side_full = []
            for i in range(0, samples_per_chunk, 2):
                l_val = blk[i]
                r_val = blk[i + 1]
                m_val = (l_val + r_val) >> 1
                s_val = apply_stereo_wide(l_val - r_val, wide_mode)
                mid.append(m_val)
                side_full.append(s_val)

            # 4:1 subsampled Side channel (256 samples per 1024 stereo frames)
            side_sub = [side_full[i] for i in range(0, len(side_full), 4)]
            mid_bytes = encode_channel(mid)
            side_bytes = encode_channel(side_sub)
            payload = mid_bytes + side_bytes
            mid_plen = len(mid_bytes)

        plen = len(payload)
        chunk_hdr = struct.pack("<HHHBB", plen, mid_plen, prev_plen, 0, 2)
        encoded_chunks += chunk_hdr
        encoded_chunks += payload
        prev_plen = plen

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

    with open(rwc_path, "wb") as out_f:
        out_f.write(file_hdr)
        if seek_entries > 0:
            while len(seek_offsets) < seek_entries:
                seek_offsets.append(first_chunk_offset + len(encoded_chunks))
            out_f.write(struct.pack(f"<{seek_entries}I", *seek_offsets[:seek_entries]))
        out_f.write(encoded_chunks)

    out_size = os.path.getsize(rwc_path)
    ratio = orig_data_bytes / out_size if out_size > 0 else 0.0
    wide_labels = {0: "1.0x (Normal)", 1: "1.25x (+25%)", 2: "1.50x (+50%)", 3: "2.00x (+100%)"}
    print(f"Encoded : {wav_path} -> {rwc_path}")
    print(f"Format  : {sample_rate} Hz, {'Stereo' if channels == 2 else 'Mono'}, 16-bit")
    if channels == 2:
        print(f"Width   : {wide_labels.get(wide_mode, '1.0x')}")
    print(f"Size    : {orig_data_bytes:,} B -> {out_size:,} B (Ratio: {ratio:.2f}x, SeekEntries: {seek_entries})")


def main():
    if len(sys.argv) < 2:
        print("Usage: python wav2rwc_v2.py <input.wav> [output.rwc] [--wide 1.0|1.25|1.5|2.0] [--seek 5]")
        sys.exit(1)

    wav_path = sys.argv[1]
    rwc_path = None
    wide_mode = 0
    seek_sec = 5

    i = 2
    while i < len(sys.argv):
        arg = sys.argv[i]
        if arg == "--wide" and i + 1 < len(sys.argv):
            val = sys.argv[i + 1]
            if val in ("1.25", "1"):
                wide_mode = 1
            elif val in ("1.5", "1.50", "2"):
                wide_mode = 2
            elif val in ("2.0", "3"):
                wide_mode = 3
            else:
                wide_mode = 0
            i += 2
        elif arg == "--seek" and i + 1 < len(sys.argv):
            seek_sec = int(sys.argv[i + 1])
            i += 2
        elif not arg.startswith("--") and rwc_path is None:
            rwc_path = arg
            i += 1
        else:
            i += 1

    if rwc_path is None:
        base, _ = os.path.splitext(wav_path)
        rwc_path = base + ".rwc"

    encode_wav_to_rwc(wav_path, rwc_path, wide_mode=wide_mode, seek_sec=seek_sec)


if __name__ == "__main__":
    main()
