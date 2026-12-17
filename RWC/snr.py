import wave, struct, math

with wave.open("test.wav", "rb") as f1, wave.open("test_decoded.wav", "rb") as f2:
    d1 = f1.readframes(f1.getnframes())
    d2 = f2.readframes(f1.getnframes())

s1 = struct.unpack("<" + "h" * (len(d1) // 2), d1)
s2 = struct.unpack("<" + "h" * (len(d2) // 2), d2)

sig_power = sum(x * x for x in s1)
noise_power = sum((x - y) ** 2 for x, y in zip(s1, s2))
snr = 10 * math.log10(sig_power / noise_power) if noise_power > 0 else 999.0
print(f"SNR (Sinyal-Gurultu Orani): {snr:.2f} dB")
