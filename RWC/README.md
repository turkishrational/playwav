# RWC — Retro Wave Compressed Audio Format (v0.2)

**RWC (`.rwc`)** is an ultra-fast, integer-only, variable-bitrate (VBR) compressed PCM audio format designed specifically for **MS-DOS / PC-DOS 16-bit Real Mode**, **TRDOS 386 (32-bit)**, pre-Pentium x86 CPUs (`8086` / `80286` / `80386` / `80486`), Windows 32/64-bit consoles, and low-cost 16/32-bit microcontrollers or custom ASIC/FPGA audio hardware.

Unlike MP3, OGG, FLAC, or WavPack—which require floating-point math, 32/64-bit integer multiplications, or large look-up tables—the **RWC decoder uses zero multiplications (`MUL`/`IMUL`), zero divisions (`DIV`), and zero FPU instructions**. Every sample is reconstructed exclusively using basic ALU operations: `ADD`, `SUB`, `SHL`, `SAR`, and `MOV`.

---

## Key Architectural Features (RWC v0.2)

* **Variable Compressed Input -> Fixed 4 KB Raw PCM Output:**
  Every compressed chunk decodes into a strictly fixed **`4,096`-byte (4 KB)** raw PCM buffer (`1,024` 16-bit stereo frames, `2,048` 16-bit mono or 8-bit stereo samples, or `4,096` 8-bit mono samples). This aligns cleanly with 4 KB hardware memory pages (`386+` / `x86-64` / `Intel HDA`), ISA DMA boundaries (`Sound Blaster 16`), and PCI Bus Master descriptors (`AC'97`), achieving **23.2 ms** latency at 44.1 kHz.
* **16-Bit and High-Fidelity 8-Bit Support (`BitsPerSample = 16` or `8`):**
  Supports native 16-bit and 8-bit Mono/Stereo WAV sources as well as direct 16-bit to 8-bit conversion (`--bits 8`) for memory-constrained retro games and sound effects.
* **Adaptive 4-Mode Slope-Delta Predictor ($\Delta_2$):**
  Each 32-sample sub-block selects the optimal integer slope factor (`0`, `1/4`, `1/2`, or `3/4`) via single-byte control headers, preventing peak overshoot on sharp percussive/cymbal transients while tracking smooth sinusoidal bass and vocal curves.
* **Byte-Aligned Variable Bit-Width (0-bit / 1-bit / 2-bit / 3-bit / 4-bit):**
  Sub-blocks dynamically scale from **0 bytes** (exact slope / digital silence) and **4 bytes** (1-bit $\pm 1$ delta) up to **16 bytes** (4-bit full dynamic transients), achieving **~6.0× – 9.5× compression** on stereo music and **10× – 16×** on mono samples.
* **Asymmetric Mid/Side Decorrelation & Stereo Width (`--wide`):**
  Stereo channels are separated into full-rate `Mid` and 4:1 horizontally subsampled `Side` reconstructed with integer linear interpolation, preserving full 5-band spectral balance (`20 Hz – 22 kHz`) while optionally enhancing static panoramic stereo width (`--wide 1.0 | 1.25 | 1.5 | 2.0`).
* **Optional `uint32` Seek Table & Bidirectional Chain:**
  Files larger than 64 KB embed a fast-seek index table (`SeekStepChunks`, ~5 seconds per entry) at `0x20`, paired with aligned `PrevPayloadLen` links in each chunk header for instant Forward (`F`) and Backward (`B`) seeking.

---

## File & Chunk Structure (v0.2 Aligned)

### 1. Main File Header (32 Bytes — `0x00..0x1F`)

| Offset | Size | Field | Description |
| :--- | :--- | :--- | :--- |
| `0x00` | 4 Bytes | `Magic` | Signature: `'R'`, `'W'`, `'C'`, `0x02` (`0x02435752`) |
| `0x04` | 1 Byte | `Channels` | `1` = Mono, `2` = Stereo |
| `0x05` | 1 Byte | `BitsPerSample` | PCM bit depth (`16` = 16-bit signed, `8` = 8-bit unsigned) |
| `0x06` | 2 Bytes | `SampleRate` | Native sample rate in Hz (`8000` to `48000` Hz) |
| `0x08` | 4 Bytes | `ChunkPCMBytes` | Fixed decoded PCM block size in bytes (`4096`) |
| `0x0C` | 4 Bytes | `TotalChunks` | Total number of encoded chunks in the file |
| `0x10` | 4 Bytes | `OrigDataBytes` | Exact original PCM payload size in bytes |
| `0x14` | 2 Bytes | `SeekTableEntries` | Number of `uint32` seek entries at `0x20` (`0` if none) |
| `0x16` | 2 Bytes | `SeekStepChunks` | Chunk interval between seek entries (`~5s`, `0` if none) |
| `0x18` | 8 Bytes | `Reserved` | Reserved (`0x00`) |

* **First Audio Chunk Offset:** `FirstChunkOffset = 32 + (SeekTableEntries * 4)`

### 2. Audio Chunk Frame (Naturally Aligned 8-Byte Header)

| Offset | Size | Field | Description |
| :--- | :--- | :--- | :--- |
| `0x00` | 2 Bytes | `PayloadLen` | Compressed payload byte length of this chunk |
| `0x02` | 2 Bytes | `MidPayloadLen` | Byte offset where the Side channel stream begins |
| `0x04` | 2 Bytes | `PrevPayloadLen` | Compressed payload length of previous chunk (`0` for first) |
| `0x06` | 1 Byte | `Reserved` | Reserved (`0x00`) |
| `0x07` | 1 Byte | `Profile` | Encoding profile (`2` = RWC v0.2 Adaptive Multi-Rate Slope-Delta) |

### 3. Sub-Block Control Byte (`[bmode:2][slope_mode:2][shift:4]`)

* `bmode = 0, shift = 15`: **0-bit** (0 bytes — digital silence / exact slope prediction)
* `bmode = 0, shift = 0..14`: **1-bit** (4 bytes — 8 samples/byte, $\pm 1$)
* `bmode = 1`: **2-bit** (8 bytes — 4 samples/byte, $-2..+1$)
* `bmode = 2`: **3-bit** (12 bytes — 8 samples/3 bytes, $-4..+3$)
* `bmode = 3`: **4-bit** (16 bytes — 2 samples/byte, $-8..+7$)

---

## Reference Tools & Usage

```bash
# Compile Portable Zero-Dependency C Encoder & Decoder (GCC / TinyCC / OpenWatcom)
gcc -O2 wav2rwc.c -o wav2rwc.exe
gcc -O2 rwc2wav.c -o rwc2wav.exe

# Encode 16-bit or 8-bit WAV into RWC v0.2 (with optional --wide & --bits 8)
wav2rwc input.wav output.rwc
wav2rwc input.wav output_w15.rwc --wide 1.5
wav2rwc input.wav output_8b.rwc --bits 8

# Decode RWC v0.2 back into standard PCM WAV
rwc2wav output.rwc decoded_output.wav

# Compile & Run Win32 Real-Time Console Player (16-bit & 8-bit)
gcc rwcplay_win32.c -lwinmm -O2 -o rwcplay.exe
rwcplay output.rwc

# Analyze Spectral Balance & SNR Fidelity
python rwc_analyzer.py input.wav 30 30
python snr.py input.wav decoded_output.wav
```

---

## Target Platforms & Executables

* **MS-DOS / PC-DOS (16-bit Real Mode):**
  * `RWCPLAY.COM` (`rwcplay.asm` + `rwc_dec.asm`) — Intel AC'97 (ICH) player with 5s F/B seek.
  * `RWCPLAY2.COM` (`rwcplay2.asm` + `rwcdec16.asm`) — Pure 8086/80286 Sound Blaster 16 player with 5s F/B seek.
* **TRDOS 386 (32-bit Protected Mode):**
  * `RWCPLAY1.PRG` (`rwcplay1.s` + `rwc_dec.s`) — AC'97 flat binary player.
  * `RWCPLAY2.PRG` (`rwcplay2.s` + `rwc_dec.s`) — Sound Blaster 16 flat binary player.
* **Windows 32/64-bit & Portable C:**
  * `wav2rwc.exe` (`wav2rwc.c`) & `rwc2wav.exe` (`rwc2wav.c`) — Zero-dependency C encoder/decoder.
  * `rwcplay.exe` (`rwcplay_win32.c`) — Real-time WinMM console player (16-bit & 8-bit).
  * `rwc2wav_asm.exe` (`rwc2wav_asm.asm`) — Bit-exact x86 assembly verification tool.

---

## Credits & License

* **Concept & Architecture Idea:** Erdoğan Tan
* **Core Algorithm & Reference Implementation:** Google Gemini (Google AI)
* **Development Dates:** December 16–20, 2026
* **License:** Free / Public Domain (Unrestricted use, modification, and distribution for any software or hardware project)
