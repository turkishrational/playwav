import sys
import struct
import wave

CHUNK_PCM_BYTES = 16384  # Sabit cikis blogu: 16 KB (4096 stereo ornek)
SUBBLOCK_SIZE = 32       # Her 32 ornekte bir dinamik shift katsayisi

def clamp16(val):
    if val > 32767:
        return 32767
    if val < -32768:
        return -32768
    return val

def sar(val, shift):
    return val >> shift

def encode_channel_22k(samples_44k):
    """44.1 kHz tek kanali 22.05 kHz'e seyreltir ve 2. derece egim sapmasiyla 4-bit paketler."""
    # 1. Asama: 2x Seyreltme (4096 -> 2048 ornek)
    s22 = []
    for i in range(0, len(samples_44k), 2):
        avg = (samples_44k[i] + samples_44k[i + 1]) >> 1
        s22.append(clamp16(avg))

    # Baslangic durumu: Ilk 2 ornek ham 16-bit olarak saklanir
    s0, s1 = s22[0], s22[1]
    prev2, prev1 = s0, s1

    shifts = []
    nibbles = []

    # 2. Asama: 2. ornekten itibaren 32'ser orneklik alt-bloklar halinde kodlama
    # Ilk 2 ornegi hizalamak icin baslangic alt-blogunda 30 ornek, sonrakilerde 32 ornek islenir
    idx = 2
    total = len(s22)

    while idx < total:
        end = min(idx + SUBBLOCK_SIZE, total)
        block_len = end - idx

        # Bu alt-blok icin en uygun shift degerini (0..11) bul
        best_shift = 0
        for sh in range(12):
            test_p2, test_p1 = prev2, prev1
            max_q = 0
            for k in range(idx, end):
                pred = clamp16(test_p1 + sar(test_p1 - test_p2, 1))
                err = s22[k] - pred
                # Yuvarlamali quantize
                if err >= 0:
                    q = (err + (1 << sh >> 1)) >> sh
                else:
                    q = -((-err + (1 << sh >> 1)) >> sh)
                if abs(q) > max_q:
                    max_q = abs(q)
                rec = clamp16(pred + (q << sh))
                test_p2, test_p1 = test_p1, rec
            if max_q <= 7:
                best_shift = sh
                break
            best_shift = sh

        shifts.append(best_shift)

        # Secilen shift ile gercek kodlama (closed-loop: decoder ile birebir ayni durum)
        for k in range(idx, end):
            pred = clamp16(prev1 + sar(prev1 - prev2, 1))
            err = s22[k] - pred
            if err >= 0:
                q = (err + (1 << best_shift >> 1)) >> best_shift
            else:
                q = -((-err + (1 << best_shift >> 1)) >> best_shift)
            q = max(-8, min(7, q))
            nibbles.append(q & 0x0F)

            rec = clamp16(pred + (q << best_shift))
            prev2, prev1 = prev1, rec

        idx = end

    # Nibble'lari baytlara paketle (2 nibble = 1 bayt)
    packed_nibbles = bytearray()
    for i in range(0, len(nibbles), 2):
        hi = nibbles[i]
        lo = nibbles[i + 1] if (i + 1) < len(nibbles) else 0
        packed_nibbles.append((hi << 4) | lo)

    # Shift degerlerini de 4-bit olarak paketle (2 shift = 1 bayt)
    packed_shifts = bytearray()
    for i in range(0, len(shifts), 2):
        hi = shifts[i] & 0x0F
        lo = (shifts[i + 1] & 0x0F) if (i + 1) < len(shifts) else 0
        packed_shifts.append((hi << 4) | lo)

    header = struct.pack("<hhBB", s0, s1, len(packed_shifts), 0)
    return header + packed_shifts + packed_nibbles

def main():
    if len(sys.argv) < 3:
        print("Kullanim: python wav2rwc.py giris.wav cikis.rwc")
        return

    in_wav, out_rwc = sys.argv[1], sys.argv[2]

    with wave.open(in_wav, "rb") as wf:
        if wf.getnchannels() != 2 or wf.getsampwidth() != 2:
            print("Hata: Test betigi 16-bit Stereo WAV beklemektedir.")
            return
        sample_rate = wf.getframerate()
        raw_frames = wf.readframes(wf.getnframes())

    # Eksik son blogu sifirla tamamla (padding)
    rem = len(raw_frames) % CHUNK_PCM_BYTES
    if rem != 0:
        raw_frames += b"\x00" * (CHUNK_PCM_BYTES - rem)

    total_chunks = len(raw_frames) // CHUNK_PCM_BYTES

    with open(out_rwc, "wb") as out_f:
        # 32 Bayt Ana Dosya Basligi
        file_hdr = struct.pack(
            "<4sHHII16s",
            b"RWC1",           # Magic
            0x0201,            # Surum 1, 2 kanal
            sample_rate,       # Orjinal ornekleme hizi (orn. 44100)
            CHUNK_PCM_BYTES,   # Sabit cikis PCM boyutu (16384 bayt)
            total_chunks,      # Toplam chunk sayisi
            b"\x00" * 16       # Reserved
        )
        out_f.write(file_hdr)

        for c in range(total_chunks):
            chunk_raw = raw_frames[c * CHUNK_PCM_BYTES : (c + 1) * CHUNK_PCM_BYTES]
            samples = struct.unpack("<" + "h" * (CHUNK_PCM_BYTES // 2), chunk_raw)

            mid_ch = []
            side_ch = []
            for i in range(0, len(samples), 2):
                L, R = samples[i], samples[i + 1]
                M = clamp16((L + R) >> 1)
                S = clamp16(L - R)
                mid_ch.append(M)
                side_ch.append(S)

            enc_m = encode_channel_22k(mid_ch)
            enc_s = encode_channel_22k(side_ch)
            payload = enc_m + enc_s

            # 8 Bayt Chunk Basligi: Sikistirilmis boyut, Profil=2, Mid boyutu, Rezerve
            chunk_hdr = struct.pack("<HBHHB", len(payload), 2, len(enc_m), 0, 0)
            out_f.write(chunk_hdr)
            out_f.write(payload)

    orig_kb = len(raw_frames) / 1024
    comp_kb = (32 + total_chunks * 8 + sum(1 for _ in []))  # gercek dosya boyutu asagida
    import os
    comp_kb = os.path.getsize(out_rwc) / 1024
    print(f"Tamamlandi: {orig_kb:.1f} KB -> {comp_kb:.1f} KB (Oran: {orig_kb/comp_kb:.2f}x)")

if __name__ == "__main__":
    main()
