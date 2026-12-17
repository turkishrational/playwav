# RWC — Retro Wave Compressed Audio Format



**RWC (`.rwc`)** is an ultra-fast, integer-only, compressed PCM audio format designed specifically for **MS-DOS / PC-DOS 16-bit Real Mode**, **TRDOS 386 (32-bit)**, pre-Pentium x86 CPUs (`8086` / `80286` / `80386` / `80486`), and low-cost 16/32-bit microcontrollers or custom ASIC/FPGA hardware.



Unlike MP3, OGG, FLAC, or WavPack—which require floating-point math, 32/64-bit integer multiplications, or large look-up tables—the **RWC decoder uses zero multiplications (`MUL`/`IMUL`), zero divisions (`DIV`), and zero FPU instructions**. Every sample is reconstructed using only basic ALU operations: `ADD`, `SUB`, `SHL`, `SAR`, and `MOV`.



---



## Key Architectural Innovations



* **Variable Compressed Input $\\rightarrow$ Fixed Raw PCM Output:**

&#x20; Standard codecs produce variable-sized PCM frames or require large ring buffers. RWC reads variable-sized compressed chunks from disk (e.g., 2–4 KB) and decodes them directly into a **fixed-size raw PCM DMA output buffer** (e.g., `16,384` bytes = 16 KB), fitting seamlessly inside a single 64 KB Real Mode segment without extra memory copying.

* **Three-Stage Pure Integer Pipeline:**

&#x20; 1. **Mid/Side Stereo Decorrelation:** Splits Left/Right channels into Mid ($M = (L + R) \gg 1$) and Side ($S = L - R$) using simple shifts and additions.

&#x20; 2. **2nd-Order Slope Prediction ($\Delta\_2$):** Predicts the next waveform point from the previous slope ($\hat{S}\[n] = S\[n-1] + ((S\[n-1] - S\[n-2]) \gg 1$) and stores only the quantized residual error.

&#x20; 3. **Sub-Block Dynamic Shift Scaling:** Every 32-sample sub-block dynamically selects an optimal power-of-two scale factor (`shift = 0..11`) and packs residuals into **4-bit signed nibbles**, achieving **~4x compression at native sample rates (1:1)** and **~7.7x–8x compression** with optional 2x rate reduction—turning a 40 MB WAV file into a ~5–10 MB file playable directly from USB drives in Real Mode DOS via ROM BIOS.

* **Hardware & ASIC Ready:**

&#x20; Because the decoding datapath relies exclusively on shift-and-add arithmetic, it can be implemented in a few hundred logic gates on low-cost silicon/FPGA devices without hardware multiplier blocks.



---



## File & Chunk Structure (v0.1)



### 1. Main File Header (32 Bytes)



| Offset | Size | Field | Description |
| :--- | :--- | :--- | :--- |
| `0x00` | 4 Bytes | `Magic` | Signature: `'R'`, `'W'`, `'C'`, `0x01` |
| `0x04` | 1 Byte | `Channels` | Number of audio channels (`2` = Stereo) |
| `0x05` | 1 Byte | `BitsPerSample` | PCM bit depth (`16` = 16-bit signed) |
| `0x06` | 2 Bytes | `SampleRate` | Native sample rate in Hz (e.g., `44100`, `22050`) |
| `0x08` | 4 Bytes | `ChunkPCMBytes` | Fixed decoded PCM block size in bytes (default: `16384`) |
| `0x0C` | 4 Bytes | `TotalChunks` | Total number of encoded chunks in the file |
| `0x10` | 4 Bytes | `OrigDataBytes` | Exact original PCM payload size in bytes |
| `0x14` | 12 Bytes | `Reserved` | Reserved for future extensions (`0x00`) |



### 2. Audio Chunk Frame

Each chunk consists of an **8-byte header** followed by the compressed Mid and Side channel payloads:

* `PayloadLen` (`uint16`): Total compressed byte length of this chunk.

* `Profile` (`uint8`): Encoding profile (`1` = 1:1 Native Rate 2nd-Order Slope + 4-bit Nibble).

* `MidPayloadLen` (`uint16`): Byte offset where the Side channel stream begins.

* `Reserved` (`3 bytes`): Padding / future flags.



---



## Reference Tools & Usage



This repository includes dependency-free Python reference tools to encode `.wav` files into `.rwc` and decode `.rwc` back into `.wav` for testing and verification:



```bash

# Encode a 16-bit Stereo WAV file into RWC (1:1 native sample rate)

python wav2rwc.py input.wav output.rwc



# Decode an RWC file back into standard PCM WAV using pure integer shift/add math

python rwc2wav.py output.rwc decoded\_output.wav

```



---



## Target Platforms

* **MS-DOS / PC-DOS (16-bit Real Mode):** Sound Blaster 16, AC'97 (VRA & Non-VRA 48 kHz), USB mass storage playback via ROM BIOS.

* **TRDOS 386 (32-bit Protected Mode):** Flat binary `.PRG` playback with ping-pong DMA buffers and Signal Response Byte (SRB) synchronization.

* **Embedded & Retro Hardware:** 8086/80286/80386 systems, low-cost 16/32-bit MCUs, and custom ASIC/FPGA audio decoders.



---



## Credits & License

* **Concept & Architecture Idea:** Erdoğan Tan

* **Core Algorithm & Reference Implementation:** Google Gemini (Google AI)

* **First Version Development Date:** December 16, 2026

* **License:** Free / Public Domain (Unrestricted use, modification, and distribution for any software or hardware project)



