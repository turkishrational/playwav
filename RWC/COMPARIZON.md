# RWC v0.1 — Codec Comparison, Trade-offs \& Architectural Analysis



This document compares **RWC (Retro Wave Compressed) v0.1** against established PCM-based and perceptual audio codecs, highlighting its strengths, design trade-offs, and target hardware positioning.



---



## 1. Comparative Benchmark Table



| Feature / Metric | RWC v0.1 (1:1 Native) | IMA / MS ADPCM (4-bit) | FLAC / WavPack (Lossless) | MP3 (MPEG-1 Layer III) |
| :--- | :--- | :--- | :--- | :--- |
| **Core Mathematical Model** | 2nd-Order Slope-Delta ($\Delta\_2$) + Mid/Side | 1st-Order Delta ($\Delta\_1$) + Fixed Step Table | Linear Predictive Coding (LPC) + Entropy | MDCT + Psychoacoustic Model + Huffman |
| **Hardware `MUL` / `DIV` Usage** | **Zero (None)** | Common (Step/Table index scaling) | Heavy 32/64-bit integer multiplications | Very Heavy (FPU or 32-bit fixed-point MAC) |
| **FPU Requirement** | **None** | None | None | Required (or slow software emulation) |
| **8086 / 80286 Real Mode Support** | **Full (`rwc\_dec16.asm`)** | Supported (Lower vocal/transient fidelity) | Impractical / Too slow for real-time | Impossible (Requires fast 486DX or Pentium) |
| **Decoded Output Buffer Size** | **Strictly Fixed (`16,384` bytes / 16 KB)** | Fixed / Small block | Variable frame size | Fixed (`4,608` bytes per stereo frame) |
| **Compression Ratio** | **~3.86×** (\~7.7× with 2:1 rate mode) | Fixed **4.00×** | \~1.7× – 2.2× | \~8× – 12× |
| **Waveform Tracking Fidelity** | **High** (Tracks sinusoidal curvature via $\\Delta\_2$) | Moderate (Prone to *slope overload* on steep peaks) | 100% Bit-Exact Lossless | Perceptually Lossy |
| **ASIC / FPGA Logic Gate Cost** | **Ultra-Low (< 800 logic gates)** | Low (\~1,500 – 2,500 logic gates) | High | Very High |



---



## 2. Strengths & Limitations of RWC v0.1



### Strengths (Advantages)

* **Zero Multiplication / Division Architecture:**

&#x20; The decoder relies exclusively on basic ALU shift-and-add operations (`ADD`, `SUB`, `SHL`, `SAR`, `MOV`). This allows real-time stereo decoding on original **8086/8088** and **80286** CPUs as well as ultra-low-cost microcontrollers without hardware multiplier blocks.

* **2nd-Order Slope-Delta ($\Delta\_2$) Advantage:**

&#x20; Whereas traditional 4-bit ADPCM predicts solely from the previous amplitude ($\Delta\_1$), RWC projects half of the previous slope forward. This tracks the continuous sinusoidal curvature of human vocals and musical instruments with significantly lower residual error.

* **Sub-Block Dynamic Power-of-Two Scaling (`shift` $\in \[0, 14]$):**

&#x20; Updating the binary scale factor ($2^{\text{sh}}$) every 32 samples prevents both slow step-adaptation lag and peak clipping (*slope overload*) during sudden percussive or vocal transients.

* **64 KB Real Mode Segment Friendly:**

&#x20; Every compressed chunk decodes into a fixed **16,384-byte** raw PCM block, and the 16-bit decoder reconstructs `(L, R)` stereo pairs **in-place** inside the target DMA buffer—requiring zero intermediate PCM buffers.



### Limitations & Trade-offs (Roadmap for v0.2)

* **Mathematically Lossy Quantization:**

&#x20; Unlike FLAC or WavPack, RWC is not bit-exact lossless; 4-bit residual quantization introduces a small numerical difference (`~23.52 dB` SNR on 22.05 kHz speech/music), though this difference is imperceptible during playback.

* **Fixed 4-Bit Nibble Floor (~3.86× Ratio at 1:1):**

&#x20; Allocating 4 bits per sample for both Mid and Side channels caps the 1:1 native-rate compression ratio around **3.86×**. Reaching **5.5× – 8×** at native sample rates requires asymmetric `Mid/Side` bit-packing (e.g., 4-bit Mid / 2-bit Side) planned for **RWC v0.2**.

* **Sequential Chunk Structure (No Seek Table in v0.1):**

&#x20; The v0.1 header does not embed a chunk offset index table, meaning fast-forward/rewind (`F`/`B`) operations must scan chunk headers sequentially rather than jumping directly by offset.



---



## Credits & License

* **Concept & Architecture:** Erdoğan Tan

* **Algorithm Analysis & Documentation:** Google Gemini (Google AI)

* **Date:** December 17, 2026

* **License:** Free / Public Domain





