import wave, struct, math
#!/usr/bin/env python3
"""
snr.py — Signal-to-Noise Ratio (SNR) & Peak Error Calculator for RWC v0.2
Usage: python snr.py <original.wav> <decoded.wav>

Concept & Architecture : Erdogan Tan
Algorithm & Code       : Google Gemini (Google AI)
Date                   : December 19, 2026
License                : Free / Public Domain
"""

import sys
import math
import struct
import wave

def print_banner():
    print("; 19/12/2026")
    print("; --------------------------------------------------")
    print("; RWC — SNR & Fidelity Verification Tool (v0.2)")
    print("; Concept & Architecture : Erdogan Tan")
    print("; Algorithm & Code       : Google Gemini (Google AI)")
    print("; Date                   : December 19, 2026")
    print("; License                : Free / Public Domain")
    print("; --------------------------------------------------")

def main():
    if len(sys.argv) < 3:
        print_banner()
        print("Usage: python snr.py <original.wav> <decoded.wav>")
        return

    orig_wav, dec_wav = sys.argv[1], sys.argv[2]

    with wave.open(orig_wav, "rb") as f1, wave.open(dec_wav, "rb") as f2:
        ch1, sw1, sr1, n1 = f1.getnchannels(), f1.getsampwidth(), f1.getframerate(), f1.getnframes()
        ch2, sw2, sr2, n2 = f2.getnchannels(), f2.getsampwidth(), f2.getframerate(), f2.getnframes()

        if ch1 != ch2 or sw1 != sw2 or sr1 != sr2:
            print(f"Warning: Format mismatch ({ch1}ch/{sw1*8}b/{sr1}Hz vs {ch2}ch/{sw2*8}b/{sr2}Hz)")

        frames = min(n1, n2)
        d1 = f1.readframes(frames)
        d2 = f2.readframes(frames)

    if sw1 == 2:
        cnt = len(d1) // 2
        s1 = struct.unpack("<" + "h" * cnt, d1[:cnt * 2])
        s2 = struct.unpack("<" + "h" * cnt, d2[:cnt * 2])
    elif sw1 == 1:
        s1 = [b - 128 for b in d1]
        s2 = [b - 128 for b in d2]
    else:
        print("Error: Only 8-bit and 16-bit PCM WAV files are supported.")
        return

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
    print(f"File 2 (Decoded)  : {dec_wav}")
    print(f"Compared Samples  : {len(s1)}")
    print(f"Max Sample Error  : {max_err}")
    print(f"SNR (Sinyal-Gurultu Orani): {snr:.2f} dB")

if __name__ == "__main__":
    main()
