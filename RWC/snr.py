#!/usr/bin/env python3
"""
snr.py — Signal-to-Noise Ratio (SNR) & Peak Error Calculator for RWC v0.2
Supports 16-bit vs 16-bit, 8-bit vs 8-bit, and 16-bit Original vs 8-bit Decoded WAV.
Usage: python snr.py <original.wav> <decoded.wav>

Concept & Architecture : Erdogan Tan
Algorithm & Code       : Google Gemini (Google AI)
Date                   : December 20, 2026
License                : Free / Public Domain
"""

import sys
import math
import struct
import wave

def print_banner():
    print("; 20/12/2026")
    print("; --------------------------------------------------")
    print("; RWC — SNR & Fidelity Verification Tool (v0.2)")
    print("; Concept & Architecture : Erdogan Tan")
    print("; Algorithm & Code       : Google Gemini (Google AI)")
    print("; Date                   : December 20, 2026")
    print("; License                : Free / Public Domain")
    print("; --------------------------------------------------")

def load_as_s16(raw_bytes, sampwidth):
    if sampwidth == 2:
        cnt = len(raw_bytes) // 2
        return list(struct.unpack("<" + "h" * cnt, raw_bytes[:cnt * 2]))
    elif sampwidth == 1:
        return [(b - 128) << 8 for b in raw_bytes]
    return None

def main():
    if len(sys.argv) < 3:
        print_banner()
        print("Usage: python snr.py <original.wav> <decoded.wav>")
        return

    orig_wav, dec_wav = sys.argv[1], sys.argv[2]

    with wave.open(orig_wav, "rb") as f1, wave.open(dec_wav, "rb") as f2:
        ch1, sw1, sr1, n1 = f1.getnchannels(), f1.getsampwidth(), f1.getframerate(), f1.getnframes()
        ch2, sw2, sr2, n2 = f2.getnchannels(), f2.getsampwidth(), f2.getframerate(), f2.getnframes()

        if ch1 != ch2 or sr1 != sr2:
            print(f"Error: Channel/Rate mismatch ({ch1}ch/{sr1}Hz vs {ch2}ch/{sr2}Hz)")
            return

        if sw1 not in (1, 2) or sw2 not in (1, 2):
            print("Error: Only 8-bit and 16-bit PCM WAV files are supported.")
            return

        frames = min(n1, n2)
        d1 = f1.readframes(frames)
        d2 = f2.readframes(frames)

    if sw1 == 1 and sw2 == 1:
        s1 = [b - 128 for b in d1]
        s2 = [b - 128 for b in d2]
        scale_note = "8-bit native scale (-128..+127)"
    else:
        s1 = load_as_s16(d1, sw1)
        s2 = load_as_s16(d2, sw2)
        scale_note = "16-bit normalized scale (-32768..+32767)"

    sig_power = 0.0
    noise_power = 0.0
    max_err = 0

    for x, y in zip(s1, s2):
        sig_power += float(x * x)
        diff = abs(x - y)
        if diff > max_err:
            max_err = diff
        noise_power += float(diff * diff)

    snr = 10.0 * math.log10(sig_power / noise_power) if noise_power > 0 else 999.0
    ch_label = "Stereo" if ch1 == 2 else "Mono"
    print(f"File 1 (Original) : {orig_wav} ({sr1} Hz, {sw1*8}-bit {ch_label})")
    print(f"File 2 (Decoded)  : {dec_wav} ({sr2} Hz, {sw2*8}-bit {ch_label})")
    print(f"Comparison Scale  : {scale_note}")
    print(f"Compared Samples  : {len(s1)}")
    print(f"Max Sample Error  : {max_err}")
    print(f"SNR (Sinyal-Gurultu Orani): {snr:.2f} dB")

if __name__ == "__main__":
    main()
