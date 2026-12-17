import sys
import struct
import wave

SUBBLOCK_SIZE = 32

def clamp16(val):
    if val > 32767:
        return 32767
    if val < -32768:
        return -32768
    return val

def sign_extend_4bit(n):
    return n - 16 if (n & 0x08) else n

def decode_channel_1to1(buf, sample_count):
    """
    8086 / 286 / 386 Real Mode Assembly karsiligi:
    Sadece ADD, SUB, SHL, SAR komutlari ile ham 16-bit ornekleri uretir.
    """
    s0, s1, shift_bytes_len, _ = struct.unpack_from("<hhBB", buf, 0)
    offset = 6

    shifts = []
    for i in range(shift_bytes_len):
        b = buf[offset + i]
        shifts.append((b >> 4) & 0x0F)
        shifts.append(b & 0x0F)
    offset += shift_bytes_len

    out = [0] * sample_count
    out[0] = s0
    out[1] = s1

    prev2, prev1 = s0, s1
    idx = 2
    sb_idx = 0
    nib_idx = offset
    hi_nib = True

    while idx < sample_count:
        sh = shifts[sb_idx]
        sb_idx += 1
        end = min(idx + SUBBLOCK_SIZE, sample_count)

        while idx < end:
            # 2. Derece Egim Tahmini: pred = prev1 + ((prev1 - prev2) >> 1)
            pred = clamp16(prev1 + ((prev1 - prev2) >> 1))

            b = buf[nib_idx]
            if hi_nib:
                raw_n = (b >> 4) & 0x0F
                hi_nib = False
            else:
                raw_n = b & 0x0F
                hi_nib = True
                nib_idx += 1

            rec = clamp16(pred + (sign_extend_4bit(raw_n) << sh))
            out[idx] = rec
            prev2, prev1 = prev1, rec
            idx += 1

    return out

def main():
    if len(sys.argv) < 3:
        print("Kullanim: python rwc2wav.py giris.rwc cikis.wav")
        return

    in_rwc, out_wav = sys.argv[1], sys.argv[2]

    with open(in_rwc, "rb") as in_f:
        file_hdr = in_f.read(32)
        magic, channels, bits, sample_rate, chunk_pcm_bytes, total_chunks, orig_data_bytes, _ = struct.unpack(
            "<4sBBHIII12s", file_hdr
        )
        if magic != b"RWC\x01":
            print("Gecersiz RWC dosyasi!")
            return

        samples_per_ch = chunk_pcm_bytes >> 2  # Stereo 16-bit (4 bayt/ornek)
        written_bytes = 0

        with wave.open(out_wav, "wb") as wf:
            wf.setnchannels(channels)
            wf.setsampwidth(bits >> 3)
            wf.setframerate(sample_rate)

            for _ in range(total_chunks):
                chunk_hdr = in_f.read(8)
                payload_len, profile, enc_m_len, _, _ = struct.unpack("<HBHHB", chunk_hdr)
                payload = in_f.read(payload_len)

                mid_ch = decode_channel_1to1(payload[:enc_m_len], samples_per_ch)
                side_ch = decode_channel_1to1(payload[enc_m_len:], samples_per_ch)

                # Mid/Side -> Sol/Sag Stereo Geri Donusumu (ADD, SUB, SAR)
                pcm_out = bytearray(chunk_pcm_bytes)
                for i in range(samples_per_ch):
                    M = mid_ch[i]
                    S = side_ch[i]
                    hs = S >> 1
                    L = clamp16(M + hs)
                    R = clamp16(M - hs)
                    struct.pack_into("<hh", pcm_out, i << 2, L, R)

                # Orijinal dosya uzunlugunu tam koru (son bloktaki padding'i kes)
                remaining = orig_data_bytes - written_bytes
                if remaining < chunk_pcm_bytes:
                    wf.writeframes(pcm_out[:remaining])
                    written_bytes += remaining
                else:
                    wf.writeframes(pcm_out)
                    written_bytes += chunk_pcm_bytes

    print(f"Decode tamamlandi ({sample_rate} Hz 1/1) -> {out_wav}")

if __name__ == "__main__":
    main()
