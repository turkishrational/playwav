import os
import sys
import struct
import wave

CHUNK_PCM_BYTES = 16384  # Sabit cikis PCM blogu: 16 KB (4096 stereo ornek)
SUBBLOCK_SIZE = 32       # Her 32 ornekte bir dinamik shift katsayisi

def clamp16(val):
    if val > 32767:
        return 32767
    if val < -32768:
        return -32768
    return val

def encode_channel_1to1(samples):
    """
    Tek kanali orijinal ornekleme hizini (1/1) koruyarak
    2. derece egim tahmini ve 4-bit dinamik shift ile kodlar.
    """
    s0, s1 = samples[0], samples[1]
    prev2, prev1 = s0, s1

    shifts = []
    nibbles = []
    idx = 2
    total = len(samples)

    while idx < total:
        end = min(idx + SUBBLOCK_SIZE, total)

        # Alt-blok icin en kucuk kayipsiz shift degerini (0..11) sec
        best_shift = 0
        for sh in range(12):
            tp2, tp1 = prev2, prev1
            max_q = 0
            for k in range(idx, end):
                pred = clamp16(tp1 + ((tp1 - tp2) >> 1))
                err = samples[k] - pred
                if err >= 0:
                    q = (err + (1 << sh >> 1)) >> sh
                else:
                    q = -((-err + (1 << sh >> 1)) >> sh)
                if abs(q) > max_q:
                    max_q = abs(q)
                tp2, tp1 = tp1, clamp16(pred + (q << sh))
            if max_q <= 7:
                best_shift = sh
                break
            best_shift = sh

        shifts.append(best_shift)

        # Closed-loop kodlama (Decoder ile birebir ayni durum takibi)
        for k in range(idx, end):
            pred = clamp16(prev1 + ((prev1 - prev2) >> 1))
            err = samples[k] - pred
            if err >= 0:
                q = (err + (1 << best_shift >> 1)) >> best_shift
            else:
                q = -((-err + (1 << best_shift >> 1)) >> best_shift)
            q = max(-8, min(7, q))
            nibbles.append(q & 0x0F)
            prev2, prev1 = prev1, clamp16(pred + (q << best_shift))

        idx = end

    # 4-bit nibble'lari baytlara paketle
    packed_nibbles = bytearray(
        ((nibbles[i] << 4) | (nibbles[i + 1] if (i + 1) < len(nibbles) else 0))
        for i in range(0, len(nibbles), 2)
    )

    # 4-bit shift degerlerini baytlara paketle
    packed_shifts = bytearray(
        (((shifts[i] & 0x0F) << 4) | ((shifts[i + 1] & 0x0F) if (i + 1) < len(shifts) else 0))
        for i in range(0, len(shifts), 2)
    )

    # Kanal basligi (6 bayt): s0 (2B), s1 (2B), shift_bytes_len (1B), reserved (1B)
    return struct.pack("<hhBB", s0, s1, len(packed_shifts), 0) + packed_shifts + packed_nibbles

def main():
    if len(sys.argv) < 3:
        print("Kullanim: python wav2rwc.py giris.wav cikis.rwc")
        return

    in_wav, out_rwc = sys.argv[1], sys.argv[2]

    with wave.open(in_wav, "rb") as wf:
        if wf.getnchannels() != 2 or wf.getsampwidth() != 2:
            print("Hata: 16-bit Stereo WAV dosyasi gereklidir.")
            return
        sample_rate = wf.getframerate()
        orig_data_bytes = wf.getnframes() * 4
        raw_frames = wf.readframes(wf.getnframes())

    # Son blogu 16 KB sinirina tamamla
    rem = len(raw_frames) % CHUNK_PCM_BYTES
    if rem != 0:
        raw_frames += b"\x00" * (CHUNK_PCM_BYTES - rem)

    total_chunks = len(raw_frames) // CHUNK_PCM_BYTES

    with open(out_rwc, "wb") as out_f:
        # 32 Bayt RWC Ana Basligi
        # Magic: "RWC\x01" | Channels: 2 | Bits: 16 | SampleRate | ChunkPCMBytes | TotalChunks | OrigDataBytes | Reserved
        file_hdr = struct.pack(
            "<4sBBHIII12s",
            b"RWC\x01",
            2,
            16,
            sample_rate,
            CHUNK_PCM_BYTES,
            total_chunks,
            orig_data_bytes,
            b"\x00" * 12
        )
        out_f.write(file_hdr)

        for c in range(total_chunks):
            chunk_raw = raw_frames[c * CHUNK_PCM_BYTES : (c + 1) * CHUNK_PCM_BYTES]
            samples = struct.unpack("<" + "h" * (CHUNK_PCM_BYTES // 2), chunk_raw)

            # Mid/Side Stereo Ayristirma
            mid_ch = [clamp16((samples[i] + samples[i + 1]) >> 1) for i in range(0, len(samples), 2)]
            side_ch = [clamp16(samples[i] - samples[i + 1]) for i in range(0, len(samples), 2)]

            enc_m = encode_channel_1to1(mid_ch)
            enc_s = encode_channel_1to1(side_ch)
            payload = enc_m + enc_s

            # 8 Bayt Chunk Basligi: payload_len (2B), profile=1 (1B), enc_m_len (2B), reserved (3B)
            out_f.write(struct.pack("<HBHHB", len(payload), 1, len(enc_m), 0, 0))
            out_f.write(payload)

    orig_kb = orig_data_bytes / 1024
    comp_kb = os.path.getsize(out_rwc) / 1024
    print(f"Tamamlandi ({sample_rate} Hz 1/1): {orig_kb:.1f} KB -> {comp_kb:.1f} KB (Oran: {orig_kb/comp_kb:.2f}x)")

if __name__ == "__main__":
    main()
