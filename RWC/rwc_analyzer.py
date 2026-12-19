#!/usr/bin/env python3
"""
rwc_analyzer.py — Spectral Band, Modulation Frequency, Volume Dynamics & RWC Parameter Analyzer
Measures:
  1. 5-Band EQ Energy Distribution (Sub/Bass, Low-Mid, Mid, High-Mid, Treble/Cymbals)
  2. Effective Modulation Frequency (Zero-Crossing & Slew-Rate Centroid in kHz)
  3. Volume Dynamics (RMS dBFS, Peak dBFS, Crest Factor, Silence Ratio)
  4. RWC v0.2 Parameter Matrix Benchmark (CHUNK_PCM_BYTES x SUBBLOCK_SIZE -> Compression & SNR)

Concept & Architecture : Erdogan Tan
Algorithm & Code       : Google Gemini (Google AI)
Date                   : December 18, 2026
"""

import sys
import math
import struct
import wave
import time

# Import core functions from wav2rwc_v2 / rwc2wav_v2 if in same folder, or self-contained below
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

def analyze_audio_characteristics(samples_mono, sample_rate):
    """
    Analyzes 5 EQ bands using cascaded 1st-order IIR crossover filters (fast, zero external libs),
    calculates effective modulation frequency (kHz), and measures volume dynamics.
    """
    n = len(samples_mono)
    if n == 0:
        return

    # Crossover frequencies (Hz): 200 Hz, 800 Hz, 3200 Hz, 10000 Hz
    cutoffs = [200.0, 800.0, 3200.0, 10000.0]
    alphas = [1.0 - math.exp(-2.0 * math.pi * fc / sample_rate) for fc in cutoffs]

    lp = [0.0, 0.0, 0.0, 0.0]
    band_energy = [0.0] * 5  # [Bass <200, Low-Mid 200-800, Mid 800-3.2k, High-Mid 3.2k-10k, Treble >10k]

    sum_sq = 0.0
    peak_abs = 0
    silent_samples = 0
    zero_crossings = 0
    slope_zero_crossings = 0
    prev_s = samples_mono[0]
    prev_diff = 0

    # Block-level volume variance (every 1024 samples)
    blk_rms_list = []
    blk_sq = 0.0
    blk_cnt = 0

    for x in samples_mono:
        ax = abs(x)
        if ax > peak_abs:
            peak_abs = ax
        if ax < 64:  # ~ -54 dBFS silence floor
            silent_samples += 1

        fx = float(x)
        sum_sq += fx * fx
        blk_sq += fx * fx
        blk_cnt += 1
        if blk_cnt == 1024:
            rms_b = math.sqrt(blk_sq / 1024.0)
            if rms_b > 1.0:
                blk_rms_list.append(20.0 * math.log10(rms_b / 32768.0))
            blk_sq = 0.0
            blk_cnt = 0

        if (x >= 0 and prev_s < 0) or (x < 0 and prev_s >= 0):
            zero_crossings += 1
        diff = x - prev_s
        if (diff >= 0 and prev_diff < 0) or (diff < 0 and prev_diff >= 0):
            slope_zero_crossings += 1
        prev_diff = diff
        prev_s = x

        # 4 cascaded low-pass filters to split into 5 EQ bands
        lp[0] += alphas[0] * (fx - lp[0])
        lp[1] += alphas[1] * (fx - lp[1])
        lp[2] += alphas[2] * (fx - lp[2])
        lp[3] += alphas[3] * (fx - lp[3])

        b0 = lp[0]
        b1 = lp[1] - lp[0]
        b2 = lp[2] - lp[1]
        b3 = lp[3] - lp[2]
        b4 = fx - lp[3]

        band_energy[0] += b0 * b0
        band_energy[1] += b1 * b1
        band_energy[2] += b2 * b2
        band_energy[3] += b3 * b3
        band_energy[4] += b4 * b4

    total_e = sum(band_energy) + 1e-12
    band_pct = [(e / total_e) * 100.0 for e in band_energy]

    rms_total = math.sqrt(sum_sq / n)
    rms_db = 20.0 * math.log10((rms_total + 1e-9) / 32768.0)
    peak_db = 20.0 * math.log10((peak_abs + 1e-9) / 32768.0)
    crest_db = peak_db - rms_db
    silence_pct = (silent_samples / n) * 100.0

    # Dynamic volume swing (max block RMS - min active block RMS)
    vol_swing_db = (max(blk_rms_list) - min(blk_rms_list)) if len(blk_rms_list) > 1 else 0.0

    # Effective modulation frequency estimates
    duration_sec = n / float(sample_rate)
    zcr_freq_khz = (zero_crossings / (2.0 * duration_sec)) / 1000.0
    # Slope reversal rate indicates high-frequency / cymbal / harmonic density
    harmonic_freq_khz = (slope_zero_crossings / (2.0 * duration_sec)) / 1000.0

    print("\n" + "=" * 68)
    print(f" AUDIO SPECTRAL & MODULATION REPORT ({sample_rate} Hz, {duration_sec:.1f} sec)")
    print("=" * 68)
    print(f" Carrier Sample Rate        : {sample_rate / 1000.0:.3f} kHz (Nyquist: {sample_rate / 2000.0:.2f} kHz)")
    print(f" Fundamental Zero-Cross Avg : {zcr_freq_khz:.2f} kHz (Dominant Pitch/Carrier Activity)")
    print(f" Harmonic/Slope Turn Avg    : {harmonic_freq_khz:.2f} kHz (Treble/Cymbal Modulation Density)")
    print("-" * 68)
    print(f" Peak Level                 : {peak_db:.2f} dBFS")
    print(f" Average RMS Volume         : {rms_db:.2f} dBFS")
    print(f" Crest Factor (Peak-to-RMS) : {crest_db:.2f} dB (Transient Punchiness)")
    print(f" Volume Dynamic Swing       : {vol_swing_db:.2f} dB (Loud vs Quiet Sections)")
    print(f" Near-Silence Ratio         : {silence_pct:.1f}%")
    print("-" * 68)
    print(" 5-BAND EQUALIZER ENERGY DISTRIBUTION:")
    band_names = [
        "1. Bass       (  20 -  200 Hz)",
        "2. Low-Mid    ( 200 -  800 Hz)",
        "3. Mid/Vocal  ( 800 - 3200 Hz)",
        "4. High-Mid   (3200 -10000 Hz)",
        "5. Treble/Zil (  10 - 22.0 kHz)",
    ]
    for name, pct in zip(band_names, band_pct):
        bar = "#" * int(pct / 2.5)
        print(f"   {name} : {pct:5.1f}%  {bar}")
    print("=" * 68)
    return band_pct, harmonic_freq_khz, crest_db, silence_pct

def simulate_rwc_config(samples_l, samples_r, chunk_bytes, subblock_size):
    """
    Fast simulation of RWC v0.2 compression ratio & SNR for given CHUNK_PCM_BYTES & SUBBLOCK_SIZE.
    """
    total_stereo_samples = len(samples_l)
    samples_per_chunk = chunk_bytes >> 2  # 4 bytes per stereo frame
    num_chunks = (total_stereo_samples + samples_per_chunk - 1) // samples_per_chunk

    total_compressed_bytes = 32  # 32-byte file header
    noise_sq_sum = 0.0
    sig_sq_sum = 0.0

    for c in range(num_chunks):
        st = c * samples_per_chunk
        en = min(st + samples_per_chunk, total_stereo_samples)
        cur_len = en - st
        if cur_len < 4:
            continue

        mid = [clamp16((samples_l[st + i] + samples_r[st + i] + 1) >> 1) for i in range(cur_len)]
        side_f = [clamp16(samples_l[st + i] - samples_r[st + i]) for i in range(cur_len)]
        side_s = [clamp16((side_f[i] + (side_f[i + 1] if i + 1 < cur_len else side_f[i])) >> 1) for i in range(0, cur_len, 2)]

        # Simulate channel encoding & reconstruction
        def run_ch(ch_data, is_side):
            b_used = 6
            p2, p1 = ch_data[0], ch_data[1]
            rec_out = [p2, p1]
            idx = 2
            n_ch = len(ch_data)
            gate = 36 if is_side else 6

            while idx < n_ch:
                end_sb = min(idx + subblock_size, n_ch)
                sb_len = end_sb - idx
                b_used += 1  # 1-byte ctrl

                # Check 0-bit
                zero_ok = False
                for sm in (0, 2, 1, 3):
                    tp2, tp1 = p2, p1
                    max_e = 0
                    for k in range(idx, end_sb):
                        pr = predict_sample(tp2, tp1, sm)
                        e = abs(ch_data[k] - pr)
                        if e > max_e:
                            max_e = e
                        tp2, tp1 = tp1, pr
                    if max_e <= gate:
                        for k in range(idx, end_sb):
                            pr = predict_sample(p2, p1, sm)
                            rec_out.append(pr)
                            p2, p1 = p1, pr
                        zero_ok = True
                        break
                if zero_ok:
                    idx = end_sb
                    continue

                blk_e = sum(abs(ch_data[k]) for k in range(idx, end_sb)) // max(1, sb_len)
                rd_l = max(4500, blk_e * (70 if is_side else 26))

                best_sc = float("inf")
                best_rec = None
                best_bytes = 0

                for min_q, max_q, bits in [(-2, 1, 2), (-4, 3, 3), (-8, 7, 4)]:
                    byte_cost = (subblock_size * bits) >> 3
                    for sm in range(4):
                        sh = 14
                        for s_try in range(15):
                            tp2, tp1 = p2, p1
                            ovf = False
                            for k in range(idx, end_sb):
                                pr = predict_sample(tp2, tp1, sm)
                                er = ch_data[k] - pr
                                qr = er if s_try == 0 else ((er + (1 << (s_try - 1))) >> s_try if er >= 0 else -((-er + (1 << (s_try - 1))) >> s_try))
                                if qr < min_q or qr > max_q:
                                    ovf = True
                                    break
                                tp2, tp1 = tp1, clamp16(pr + (qr << s_try))
                            if not ovf:
                                sh = s_try
                                break

                        tp2, tp1 = p2, p1
                        sse = 0
                        tmp_r = []
                        for k in range(idx, end_sb):
                            pr = predict_sample(tp2, tp1, sm)
                            q = quantize_val(ch_data[k] - pr, sh, min_q, max_q)
                            rc = clamp16(pr + (q << sh))
                            d = ch_data[k] - rc
                            sse += d * d
                            tmp_r.append(rc)
                            tp2, tp1 = tp1, rc

                        sc = sse + byte_cost * rd_l
                        if sc < best_sc:
                            best_sc = sc
                            best_rec = tmp_r
                            best_bytes = byte_cost

                rec_out.extend(best_rec)
                if len(best_rec) >= 2:
                    p2, p1 = best_rec[-2], best_rec[-1]
                elif len(best_rec) == 1:
                    p2, p1 = p1, best_rec[0]
                b_used += best_bytes
                idx = end_sb

            return b_used, rec_out

        bm, rec_m = run_ch(mid, False)
        bs, rec_s = run_ch(side_s, True)
        total_compressed_bytes += 8 + bm + bs

        # Reconstruct L/R and accumulate SNR
        sub_len = len(rec_s)
        for i in range(cur_len):
            si_idx = i >> 1
            s_c = rec_s[si_idx] if si_idx < sub_len else 0
            s_n = rec_s[si_idx + 1] if (si_idx + 1) < sub_len else s_c
            s_val = s_c if (i & 1) == 0 else ((s_c + s_n) >> 1)

            M = rec_m[i]
            hs = s_val >> 1
            L_rec = clamp16(M + hs)
            R_rec = clamp16(M - hs)

            L_orig = samples_l[st + i]
            R_orig = samples_r[st + i]

            sig_sq_sum += float(L_orig * L_orig + R_orig * R_orig)
            dl = L_orig - L_rec
            dr = R_orig - R_rec
            noise_sq_sum += float(dl * dl + dr * dr)

    orig_bytes = total_stereo_samples * 4
    ratio = orig_bytes / float(total_compressed_bytes)
    snr = 10.0 * math.log10((sig_sq_sum + 1e-9) / (noise_sq_sum + 1e-9))
    return ratio, snr, total_compressed_bytes / 1024.0

def main():
    if len(sys.argv) < 2:
        print("Usage: python rwc_analyzer.py <input.wav> [start_sec] [duration_sec]")
        return

    in_wav = sys.argv[1]
    start_sec = float(sys.argv[2]) if len(sys.argv) >= 3 else 0.0
    dur_sec = float(sys.argv[3]) if len(sys.argv) >= 4 else 15.0

    with wave.open(in_wav, "rb") as wf:
        ch = wf.getnchannels()
        sw = wf.getsampwidth()
        sr = wf.getframerate()
        if ch != 2 or sw != 2:
            print("Error: Please provide a 16-bit Stereo WAV file.")
            return

        total_frames = wf.getnframes()
        start_frame = min(total_frames, int(sr * start_sec))
        wf.setpos(start_frame)

        max_frames = min(total_frames - start_frame, int(sr * dur_sec))
        raw = wf.readframes(max_frames)

    vals = struct.unpack("<" + "h" * (max_frames * 2), raw)
    samples_l = vals[0::2]
    samples_r = vals[1::2]
    mono_mix = [(samples_l[i] + samples_r[i]) >> 1 for i in range(max_frames)]

    analyze_audio_characteristics(mono_mix, sr)

    print(f"\nRunning RWC v0.2 Matrix ({start_sec:.1f}s -> {start_sec + (max_frames / sr):.1f}s)...")
    print(f"{'CHUNK_BYTES':<14} | {'SUBBLOCK':<10} | {'RATIO':<9} | {'SNR (dB)':<10} | {'EST. SIZE':<10}")
    print("-" * 68)

    for cb in (4096, 8192, 16384):
        for sb in (16, 32, 64):
            ratio, snr, est_kb = simulate_rwc_config(samples_l, samples_r, cb, sb)
            print(f"{cb:<14} | {sb:<10} | {ratio:6.2f}x   | {snr:7.2f} dB | {est_kb:7.1f} KB")

if __name__ == "__main__":
    main()
