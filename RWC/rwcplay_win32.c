/*
 * rwcplay_win32.c — Real-Time Win32 Console Player for RWC v0.2
 * Plays 16-bit and 8-bit Mono/Stereo .rwc files using WinMM waveOut API.
 * Supports aligned 8-byte chunk headers and optional uint32 seek table.
 * Build: gcc rwcplay_win32.c -lwinmm -O2 -o rwcplay.exe
 *
 * Concept & Architecture : Erdogan Tan
 * Algorithm & Code       : Google Gemini (Google AI)
 * Date                   : December 20, 2026
 * License                : Free / Public Domain
 */

#include <windows.h>
#include <mmsystem.h>
#include <stdio.h>
#include <stdint.h>

#pragma comment(lib, "winmm.lib")

#define NUM_BUFFERS 4
#define CHUNK_BYTES 4096

static void print_banner(void) {
    printf("; 20/12/2026\n");
    printf("; --------------------------------------------------\n");
    printf("; RWC — Retro Wave Compressed Audio Format (v0.2)\n");
    printf("; Concept & Architecture : Erdogan Tan\n");
    printf("; Algorithm & Code       : Google Gemini (Google AI)\n");
    printf("; Date                   : December 20, 2026\n");
    printf("; License                : Free / Public Domain\n");
    printf("; --------------------------------------------------\n");
}

static inline int16_t clamp16(int32_t v) {
    if (v > 32767) return 32767;
    if (v < -32768) return -32768;
    return (int16_t)v;
}

static inline uint8_t s16_to_u8(int16_t v) {
    int32_t u = (((int32_t)v + 128) >> 8) + 128;
    if (u > 255) return 255;
    if (u < 0)   return 0;
    return (uint8_t)u;
}

static inline int16_t predict_v2(int16_t p2, int16_t p1, int sm) {
    int32_t diff = (int32_t)p1 - (int32_t)p2;
    int32_t pred;
    if (sm == 0) pred = p1;
    else if (sm == 1) pred = p1 + (diff >> 2);
    else if (sm == 2) pred = p1 + (diff >> 1);
    else pred = p1 + diff - (diff >> 2);
    return clamp16(pred);
}

static void decode_channel_v2(const uint8_t *buf, int16_t *out, int count) {
    int16_t s0 = (int16_t)(buf[0] | (buf[1] << 8));
    int16_t s1 = (int16_t)(buf[2] | (buf[3] << 8));
    uint8_t sb_count = buf[4];
    int pos = 6;

    out[0] = s0;
    out[1] = s1;
    int16_t p2 = s0, p1 = s1;
    int idx = 2;

    for (int sb = 0; sb < sb_count && idx < count; sb++) {
        uint8_t ctrl = buf[pos++];
        int bmode = (ctrl >> 6) & 0x03;
        int sm    = (ctrl >> 4) & 0x03;
        int sh    = ctrl & 0x0F;
        int end   = idx + 32;
        if (end > count) end = count;

        if (bmode == 0 && sh == 15) {
            while (idx < end) {
                int16_t pr = predict_v2(p2, p1, sm);
                out[idx++] = pr;
                p2 = p1; p1 = pr;
            }
        } else if (bmode == 0) {
            for (int b = 0; idx < end; b++) {
                int bit = (buf[pos + (b >> 3)] >> (7 - (b & 7))) & 1;
                int32_t q = bit ? 1 : -1;
                int16_t pr = predict_v2(p2, p1, sm);
                int16_t rc = clamp16((int32_t)pr + (q << sh));
                out[idx++] = rc;
                p2 = p1; p1 = rc;
            }
            pos += 4;
        } else if (bmode == 1) {
            for (int b = 0; idx < end; b++) {
                int shift_amt = 6 - ((b & 3) << 1);
                int raw_q = (buf[pos + (b >> 2)] >> shift_amt) & 3;
                int32_t q = (raw_q & 2) ? (raw_q - 4) : raw_q;
                int16_t pr = predict_v2(p2, p1, sm);
                int16_t rc = clamp16((int32_t)pr + (q << sh));
                out[idx++] = rc;
                p2 = p1; p1 = rc;
            }
            pos += 8;
        } else if (bmode == 2) {
            const uint8_t *gp = buf + pos;
            int rem = end - idx;
            while (rem > 0) {
                uint32_t v24 = ((uint32_t)gp[0] << 16)

                             | ((uint32_t)gp[1] << 8) | gp[2];
                gp += 3;
                int take = rem >= 8 ? 8 : rem;
                for (int k = 0; k < take; k++) {
                    int raw_q = (v24 >> (21 - k * 3)) & 7;
                    int32_t q = (raw_q & 4) ? (raw_q - 8) : raw_q;
                    int16_t pr = predict_v2(p2, p1, sm);
                    int16_t rc = clamp16((int32_t)pr + (q << sh));
                    out[idx++] = rc;
                    p2 = p1; p1 = rc;
                }
                rem -= take;
            }
            pos += 12;
        } else {
            for (int b = 0; idx < end; b++) {
                uint8_t bv = buf[pos + (b >> 1)];
                int raw_q = (b & 1) ? (bv & 0x0F) : ((bv >> 4) & 0x0F);
                int32_t q = (raw_q & 8) ? (raw_q - 16) : raw_q;
                int16_t pr = predict_v2(p2, p1, sm);
                int16_t rc = clamp16((int32_t)pr + (q << sh));
                out[idx++] = rc;
                p2 = p1; p1 = rc;
            }
            pos += 16;
        }
    }
}

int main(int argc, char **argv) {
    if (argc < 2) {
        print_banner();
        printf("Usage: rwcplay <file_v2.rwc>\n");
        return 1;
    }

    FILE *f = fopen(argv[1], "rb");
    if (!f) { printf("Cannot open %s\n", argv[1]); return 1; }

    uint8_t hdr[32];
    if (fread(hdr, 1, 32, f) != 32 || memcmp(hdr, "RWC\x02", 4) != 0) {
        printf("Invalid RWC v0.2 header.\n");
        fclose(f);
        return 1;
    }

    uint8_t channels = hdr[4];
    uint8_t bits = hdr[5];
    uint16_t sample_rate = hdr[6] | (hdr[7] << 8);
    uint32_t total_chunks = *(uint32_t *)(hdr + 12);
    uint32_t orig_bytes = *(uint32_t *)(hdr + 16);
    uint16_t seek_entries = hdr[20] | (hdr[21] << 8);

    if ((channels != 1 && channels != 2) || (bits != 8 && bits != 16)) {
        printf("Unsupported RWC format (%u ch, %u-bit).\n", channels, bits);
        fclose(f);
        return 1;
    }

    if (seek_entries > 0) {
        fseek(f, 32L + (long)seek_entries * 4L, SEEK_SET);
    }

    WAVEFORMATEX wfx = {0};
    wfx.wFormatTag = WAVE_FORMAT_PCM;
    wfx.nChannels = channels;
    wfx.nSamplesPerSec = sample_rate;
    wfx.wBitsPerSample = bits;
    wfx.nBlockAlign = channels * (bits / 8);
    wfx.nAvgBytesPerSec = sample_rate * wfx.nBlockAlign;

    HWAVEOUT hWaveOut;
    if (waveOutOpen(&hWaveOut, WAVE_MAPPER, &wfx, 0, 0, CALLBACK_NULL)
        != MMSYSERR_NOERROR) {
        printf("Failed to open audio device.\n");
        fclose(f);
        return 1;
    }

    printf("Playing RWC v0.2: %s (%u Hz, %s, %u-bit, %u chunks, Seek: %u)\n",
           argv[1], sample_rate,
           channels == 2 ? "Stereo" : "Mono",
           bits, total_chunks, seek_entries);

    WAVEHDR whdr[NUM_BUFFERS] = {0};
    uint8_t pcm_buf[NUM_BUFFERS][CHUNK_BYTES];
    uint8_t io_buf[2600];
    int16_t mid[4096], side[512];

    for (int i = 0; i < NUM_BUFFERS; i++) {
        whdr[i].lpData = (LPSTR)pcm_buf[i];
        whdr[i].dwBufferLength = CHUNK_BYTES;
        waveOutPrepareHeader(hWaveOut, &whdr[i], sizeof(WAVEHDR));
        whdr[i].dwFlags |= WHDR_DONE;
    }

    uint32_t played_bytes = 0;
    int cur_buf = 0;
    int samples_per_chunk = (bits == 16) ? 2048 : 4096;

    for (uint32_t c = 0; c < total_chunks; c++) {
        while (!(whdr[cur_buf].dwFlags & WHDR_DONE)) Sleep(2);

        uint8_t chdr[8];
        if (fread(chdr, 1, 8, f) != 8) break;
        uint16_t plen = chdr[0] | (chdr[1] << 8);
        uint16_t mlen = chdr[2] | (chdr[3] << 8);
        if (plen > sizeof(io_buf) || fread(io_buf, 1, plen, f) != plen) break;

        if (channels == 2) {
            int frames = samples_per_chunk / 2;
            int side_cnt = frames / 4;
            decode_channel_v2(io_buf, mid, frames);
            decode_channel_v2(io_buf + mlen, side, side_cnt);
            int16_t *dst16 = (int16_t *)pcm_buf[cur_buf];
            uint8_t *dst8  = pcm_buf[cur_buf];

            for (int i = 0; i < side_cnt; i++) {
                int16_t s0 = side[i];
                int16_t s4 = (i + 1 < side_cnt) ? side[i + 1] : s0;
                int16_t s2 = (s0 + s4) >> 1;
                int16_t s1 = (s0 + s2) >> 1;
                int16_t s3 = (s2 + s4) >> 1;
                int16_t sv[4] = {s0, s1, s2, s3};
                for (int k = 0; k < 4; k++) {
                    int idx = (i << 2) + k;
                    int16_t M = mid[idx];
                    int16_t hs = sv[k] >> 1;
                    int16_t L = clamp16((int32_t)M + hs);
                    int16_t R = clamp16((int32_t)M - hs);
                    if (bits == 16) {
                        dst16[idx * 2]     = L;
                        dst16[idx * 2 + 1] = R;
                    } else {
                        dst8[idx * 2]      = s16_to_u8(L);
                        dst8[idx * 2 + 1]  = s16_to_u8(R);
                    }
                }
            }
        } else {
            decode_channel_v2(io_buf, mid, samples_per_chunk);
            if (bits == 16) {
                memcpy(pcm_buf[cur_buf], mid, CHUNK_BYTES);
            } else {
                uint8_t *dst8 = pcm_buf[cur_buf];
                for (int i = 0; i < samples_per_chunk; i++) {
                    dst8[i] = s16_to_u8(mid[i]);
                }
            }
        }

        uint32_t rem = orig_bytes - played_bytes;
        whdr[cur_buf].dwBufferLength = (rem < CHUNK_BYTES) ? rem : CHUNK_BYTES;
        played_bytes += whdr[cur_buf].dwBufferLength;

        waveOutWrite(hWaveOut, &whdr[cur_buf], sizeof(WAVEHDR));
        cur_buf = (cur_buf + 1) % NUM_BUFFERS;
    }

    for (int i = 0; i < NUM_BUFFERS; i++) {
        while (!(whdr[i].dwFlags & WHDR_DONE)) Sleep(5);
        waveOutUnprepareHeader(hWaveOut, &whdr[i], sizeof(WAVEHDR));
    }

    waveOutClose(hWaveOut);
    fclose(f);
    printf("Playback finished.\n");
    return 0;
}
