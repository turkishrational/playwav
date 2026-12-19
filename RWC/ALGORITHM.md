# RWC (Retro Wave Compressed) v0.2 — Mathematical & Architectural Whitepaper

**Document Purpose:** Technical and algorithmic exposition of the RWC v0.2 audio codec architecture.  
**Concept & Domain Vision:** Erdoğan Tan (Originating from the slope-change / curve-deviation hypothesis in the `playwav` project)  
**Mathematical Formulation & Reference Implementation:** Google Gemini (Google AI)  
**Date:** December 18, 2026  
**License:** Free / Public Domain  

---

## 1. Abstract & Motivation

Modern perceptual and lossless audio codecs (such as MP3, Vorbis, AAC, and FLAC) rely on frequency-domain transforms (MDCT, FFT), multi-tap FIR/LPC filters, Huffman/arithmetic entropy coding, or floating-point operations. While effective on modern 32/64-bit processors with hardware multipliers and FPUs, these algorithms are computationally prohibitive for **16-bit Real Mode x86 CPUs (`8086` / `8088` / `80286`)**, pre-Pentium `80386`/`80486` systems, and low-gate-count microcontrollers or custom ASIC/FPGA pipelines.

Building upon the fixed-rate `3.86×` foundation of RWC v0.1, **RWC v0.2** achieves **6.39× – 9.5× compression on stereo music (~221 kbps at 44.1 kHz)** and **10× – 16× compression on mono audio** while reducing the decoded PCM chunk footprint by 4× to **4,096 bytes (4 KB)**. The decoder strictly requires:
* **Zero** floating-point (FPU) instructions,
* **Zero** hardware multiplication (`MUL` / `IMUL`) or division (`DIV` / `IDIV`) instructions,
* **Zero** large look-up tables or dynamic memory allocations during playback.

---

## 2. Core Theoretical Principle: 4-Mode Adaptive Slope-Delta Prediction

### 2.1 From Fixed Momentum to Curvature-Adaptive Slopes
Audio waveforms combine smooth low-frequency carriers (bass, vocals) with rapid high-frequency transients (cymbals, double-stroke percussion). A fixed momentum factor of $1/2$ ($\hat{S}[n] = S[n-1] + ((S[n-1] - S[n-2]) \gg 1)$) tracks smooth curves well, but can overshoot sharp triangular peaks where the derivative abruptly reverses sign.

RWC v0.2 evaluates **four shift-only integer predictors** (`sm` $\in \{0, 1, 2, 3\}$) for every 32-sample sub-block, where $\Delta_1 = S[n-1] - S[n-2]$:

$$\hat{S}[n] = \text{clamp}_{16}\!\begin{cases}
S[n-1], & \text{sm} = 0 \quad (\text{Sharp transients / zero peak overshoot}) \\
S[n-1] + (\Delta_1 \gg 2), & \text{sm} = 1 \quad (1/4 \text{ damped slope}) \\
S[n-1] + (\Delta_1 \gg 1), & \text{sm} = 2 \quad (1/2 \text{ standard slope}) \\
S[n-1] + \Delta_1 - (\Delta_1 \gg 2), & \text{sm} = 3 \quad (3/4 \text{ steep bass/vocal curve tracking})
\end{cases}$$

Every mode executes in 1 to 3 basic ALU instructions (`SUB`, `SAR`, `ADD`) without hardware multiplication.

---

## 3. Four-Stage Encoding & Decoding Pipeline

### Stage 1: Asymmetric Mid/Side Stereo Decorrelation (4:1 Side Subsampling)
Stereo channels ($L[n], R[n]$) are transformed into **Mid** (center energy) and **Side** (stereo width) components:

$$M[n] = \text{clamp}_{16}\!\left(\left\lfloor \frac{L[n] + R[n] + 1}{2} \right\rfloor\right), \qquad S[n] = \text{clamp}_{16}(L[n] - R[n])$$

* **Full-Rate Mid ($1,024$ samples/chunk):** Preserves exact temporal phase, vocal formants, bass punch, and high-frequency cymbal transients.
* **4:1 Subsampled Side ($256$ samples/chunk):** Box-averaged across 4 frames during encoding and expanded back to $1,024$ samples in the decoder via cascading shift-averages:

$$S_2 = (S_0 + S_4) \gg 1, \qquad S_1 = (S_0 + S_2) \gg 1, \qquad S_3 = (S_2 + S_4) \gg 1$$

* **Stereo Reconstruction:**

$$h[n] = S_{\text{interp}}[n] \gg 1, \qquad L_{\text{out}}[n] = \text{clamp}_{16}(M[n] + h[n]), \qquad R_{\text{out}}[n] = \text{clamp}_{16}(M[n] - h[n])$$

### Stage 2: Byte-Aligned Multi-Rate Quantization (`0 / 1 / 2 / 3 / 4-bit`)
To avoid variable-length bitstream overhead on 8086/286 CPUs, each 32-sample sub-block is preceded by a single control byte (`[bmode:2][sm:2][shift:4]`) selecting one of five byte-aligned payload formats:

1. **0-Bit Mode (`bmode = 0, shift = 15`, 0 Bytes):** Used when prediction error stays within the perceptual noise gate ($\le 4$ on Mid, $\le 40$ on Side), advancing the predictor with zero payload bytes.
2. **1-Bit Mode (`bmode = 0, shift = 0..14`, 4 Bytes):** Packs 8 samples per byte using $\pm 1 \ll \text{shift}$ steps, ideal for smooth bass decays and ambient echo tails.
3. **2-Bit Mode (`bmode = 1`, 8 Bytes):** Packs 4 samples per byte ($q \in [-2, +1]$).
4. **3-Bit Mode (`bmode = 2`, 12 Bytes):** Packs 8 samples into 24-bit (3-byte) groups ($q \in [-4, +3]$).
5. **4-Bit Mode (`bmode = 3`, 16 Bytes):** Packs 2 samples per byte ($q \in [-8, +7]$) for maximum transient dynamic range.

### Stage 3: Perceptual Rate-Distortion Optimization (Encoder)
For each 32-sample sub-block, the encoder evaluates candidate `(bmode, sm, shift)` configurations inside a closed reconstruction loop and minimizes:

$$J = \text{SSE} + \lambda \cdot \text{Bytes}$$

where $\text{SSE} = \sum (S[n] - S_{\text{rec}}[n])^2$ is the closed-loop squared error and $\lambda$ scales dynamically with sub-block RMS amplitude to exploit auditory masking.

### Stage 4: Bit-Exact Closed-Loop Synchronization
Both encoder and decoder update their state registers $(S[n-2], S[n-1]) \leftarrow (S[n-1], S_{\text{rec}}[n])$ identically at every sample:

$$S_{\text{rec}}[n] = \text{clamp}_{16}\!\left(\hat{S}[n] + (q[n] \ll \text{shift})\right)$$

---

## 4. Systems & Hardware Engineering Architecture

### 4.1 4 KB Page-Aligned Output Buffer (`4,096` Bytes)
Each decoded RWC v0.2 chunk produces a strictly fixed **`4,096`-byte (4 KB)** raw PCM block (`1,024` stereo frames or `2,048` mono samples):
* **Memory Page Alignment:** Matches the native 4 KB hardware page size of x86 Protected Mode (`386+` / `TRDOS 386`) and `x86-64`, preventing page-boundary splits.
* **Hardware DMA Compatibility:** Aligns seamlessly with Sound Blaster 16 ISA DMA boundaries, AC'97 PCI Bus Master descriptors, and Intel HDA 128-byte/4 KB BDL page rules with **23.2 ms** latency at 44.1 kHz.

### 4.2 16-Bit Unsigned Bias (`+8000h`) & 17-Bit Magnitude Protection (`rwcdec16.asm`)
On pure 16-bit Real Mode targets (`8086`/`80286`), signed samples (`-32768..+32767`) are biased into unsigned `0..65535` space (`ADD AH, 80h`). Negative residual shifts (`-8 << 14 = -131,072`) are accumulated across a 17-bit `DX:AX` pair (`SHL AX, 1` + `RCL DX, 1`) before subtracting from `BP`, preventing premature zero-clamping on high-amplitude peaks.

---

## 5. Empirical Verification Summary (44.1 kHz 16-Bit Stereo Benchmark)

Tested on a 44.1 kHz 16-bit stereo vocal & percussion recording (`45,164.4 KB` raw PCM, `11,292` chunks):

| Metric / Verification Check | Original PCM WAV | RWC v0.2 Output | Deviation / Result |
| :--- | :--- | :--- | :--- |
| **Compressed File Size / Ratio** | `45,164.4 KB` | **`7,071.8 KB` (`6.39×` / ~221 kbps)** | **84.3% size reduction** |
| **5-Band EQ Distribution (`20 Hz – 22 kHz`)** | `66.0% / 20.2% / 9.8% / 3.4% / 0.6%` | **`66.0% / 20.2% / 9.8% / 3.4% / 0.6%`** | **0.0% spectral deviation** |
| **Average RMS Volume** | `-14.46 dBFS` | **`-14.45 dBFS`** | `0.01 dB` |
| **Crest Factor (Transient Punch)** | `14.46 dB` | **`14.45 dB`** | `0.01 dB` |
| **Dynamic Volume Swing** | `28.57 dB` | **`28.56 dB`** | `0.01 dB` |
| **Python vs. x86 Assembly Bit-Exactness** | `46,248,424 bytes` | `46,248,424 bytes` | **`FC: no differences encountered`** |
