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

def decode_channel_22k_to_44k(buf, target_samples_44k):
    """
    MS-DOS 16-bit Real Mode birebir karsiligi:
    Sadece ADD, SUB, SHL, SAR islemleri kullanilir.
    """
    s0, s1, shift_bytes_len, _ = struct.unpack_from("<hhBB", buf, 0)
    offset = 6

    # Shift tablosunu ac (her baytta 2 adet 4-bit shift)
    shifts = []
    for i in range(shift_bytes_len):
        b = buf[offset + i]
        shifts.append((b >> 4) & 0x0F)
        shifts.append(b & 0x0F)
    offset += shift_bytes_len

    # 22.05 kHz ornek sayisi = target_samples_44k >> 1
    target_22k = target_samples_44k >> 1
    s22 = [0] * target_22k
    s22[0] = s0
    s22[1] = s1

    prev2, prev1 = s0, s1
    idx = 2
    sb_idx = 0
    nib_byte_idx = offset
    high_nibble = True

    while idx < target_22k:
        sh = shifts[sb_idx]
        sb_idx += 1
        end = idx + SUBBLOCK_SIZE
        if end > target_22k:
            end = target_22k

        while idx < end:
            # 2. Derece Egim Tahmini: pred = prev1 + ((prev1 - prev2) >> 1)
            pred = clamp16(prev1 + ((prev1 - prev2) >> 1))

            b = buf[nib_byte_idx]
            if high_nibble:
                raw_n = (b >> 4) & 0x0F
                high_nibble = False
            else:
                raw_n = b & 0x0F
                high_nibble = True
                nib_byte_idx += 1

            err_q = sign_extend_4bit(raw_n)
            rec = clamp16(pred + (err_q << sh))
            s22[idx] = rec

            prev2, prev1 = prev1, rec
            idx += 1

    # Non-VRA Merdiven Yumusatma Interpolasyonu (22.05 kHz -> 44.1 kHz)
    out_44k = [0] * target_samples_44k
    for i in range(target_22k - 1):
        curr_s = s22[i]
        next_s = s22[i + 1]
        out_44k[i << 1] = curr_s
        out_44k[(i << 1) + 1] = (curr_s + next_s) >> 1

    # Son ornek cifti
    last_s = s22[target_22k - 1]
    out_44k[(target_22k - 1) << 1] = last_s
    out_44k[((target_22k - 1) << 1) + 1] = last_s

    return out_44k

def main():
    if len(sys.argv) < 3:
        print("Kullanim: python rwc2wav.py giris.rwc test_cikis.wav")
        return

    in_rwc, out_wav = sys.argv[1], sys.argv[2]

    with open(in_rwc, "rb") as in_f:
        file_hdr = in_f.read(32)
        magic, ver_ch, sample_rate, chunk_pcm_bytes, total_chunks, _ = struct.unpack(
            "<4sHHII16s", file_hdr
        )
        if magic != b"RWC1":
            print("Gecersiz RWC dosyasi!")
            return

        samples_per_ch = chunk_pcm_bytes >> 2  # Stereo 16-bit (4 bayt/ornek)

        with wave.open(out_wav, "wb") as wf:
            wf.setnchannels(2)
            wf.setsampwidth(2)
            wf.setframerate(sample_rate)

            for _ in range(total_chunks):
                chunk_hdr = in_f.read(8)
                payload_len, profile, enc_m_len, _, _ = struct.unpack("<HBHHB", chunk_hdr)
                payload = in_f.read(payload_len)

                enc_m = payload[:enc_m_len]
                enc_s = payload[enc_m_len:]

                mid_44k = decode_channel_22k_to_44k(enc_m, samples_per_ch)
                side_44k = decode_channel_22k_to_44k(enc_s, samples_per_ch)

                # Mid/Side -> Sol/Sag Stereo Geri Donusumu (Sadece ADD, SUB, SAR)
                pcm_out = bytearray(chunk_pcm_bytes)
                for i in range(samples_per_ch):
                    M = mid_44k[i]
                    S = side_44k[i]
                    half_s = S >> 1
                    L = clamp16(M + half_s)
                    R = clamp16(M - half_s)
                    struct.pack_into("<hh", pcm_out, i << 2, L, R)

                wf.writeframes(pcm_out)

    print(f"Decode tamamlandi -> {out_wav}")

if __name__ == "__main__":
    main()
