/*
 * rwc2wav.c - Portable Zero-Dependency RWC v0.2 Decoder (16-bit & 8-bit)
 * Compatible with GCC, TinyCC (Windows / TRDOS 386), and OpenWatcom (DOS).
 *
 * Concept & Architecture : Erdogan Tan
 * Algorithm & Code       : Google Gemini (Google AI)
 * Date                   : December 20, 2026
 * License                : Free / Public Domain
 */

#include <stdio.h>
#include <stdlib.h>
#include <string.h>

typedef unsigned char  u8;
typedef unsigned short u16;
typedef short          s16;
typedef unsigned long  u32;
typedef long           s32;

static s16 clamp16(s32 v) {
    if (v > 32767L) return 32767;
    if (v < -32768L) return -32768;
    return (s16)v;
}

static u8 s16_to_u8(s16 v) {
    s32 u = (((s32)v + 128L) >> 8) + 128L;
    if (u > 255L) return 255;
    if (u < 0L)   return 0;
    return (u8)u;
}

static s16 reconstruct_v2(s16 prev1, s16 prev2, int sm, int sh, s32 err_q) {
    s32 pred, diff, slope;
    if (sm == 0) {
        pred = prev1;
    } else {
        diff = (s32)prev1 - (s32)prev2;
        if (sm == 1)      slope = diff >> 2;
        else if (sm == 2) slope = diff >> 1;
        else              slope = diff - (diff >> 2);
        pred = clamp16((s32)prev1 + slope);
    }
    return clamp16(pred + (err_q << sh));
}

static u16 rd_u16(const u8 *p) {
    return (u16)p[0] | ((u16)p[1] << 8);
}

static u32 rd_u32(const u8 *p) {
    return (u32)p[0] | ((u32)p[1] << 8) | ((u32)p[2] << 16) | ((u32)p[3] << 24);
}

static void wr_u16(u8 *p, u16 v) {
    p[0] = (u8)(v & 0xFF);
    p[1] = (u8)((v >> 8) & 0xFF);
}

static void wr_u32(u8 *p, u32 v) {
    p[0] = (u8)(v & 0xFF);
    p[1] = (u8)((v >> 8) & 0xFF);
    p[2] = (u8)((v >> 16) & 0xFF);
    p[3] = (u8)((v >> 24) & 0xFF);
}

static void decode_channel(const u8 *buf, int target_cnt, s16 *out) {
    s16 s0 = (s16)rd_u16(buf + 0);
    s16 s1 = (s16)rd_u16(buf + 2);
    int sb_left = buf[4];
    int pos = 6;
    int out_idx = 0;
    s16 p2 = s0, p1 = s1;

    if (out_idx < target_cnt) out[out_idx++] = s0;
    if (out_idx < target_cnt) out[out_idx++] = s1;

    while (sb_left > 0 && out_idx < target_cnt) {
        u8 ctrl = buf[pos++];
        int sh = ctrl & 0x0F;
        int sm = (ctrl >> 4) & 0x03;
        int bmode = (ctrl >> 6) & 0x03;
        int cnt = target_cnt - out_idx;
        int i, g, k;

        if (cnt > 32) cnt = 32;
        sb_left--;

        if (bmode == 0 && sh == 15) {
            for (i = 0; i < cnt; i++) {
                s16 rec = reconstruct_v2(p1, p2, sm, 0, 0);
                out[out_idx++] = rec;
                p2 = p1;
                p1 = rec;
            }
        } else if (bmode == 0) {
            u32 w = ((u32)buf[pos] << 24) | ((u32)buf[pos + 1] << 16) |
                    ((u32)buf[pos + 2] << 8) | (u32)buf[pos + 3];
            pos += 4;
            for (i = 0; i < cnt; i++) {
                s32 err_q = (w & 0x80000000UL) ? 1L : -1L;
                s16 rec = reconstruct_v2(p1, p2, sm, sh, err_q);
                w <<= 1;
                out[out_idx++] = rec;
                p2 = p1;
                p1 = rec;
            }
        } else if (bmode == 1) {
            u32 w0 = ((u32)buf[pos] << 24) | ((u32)buf[pos + 1] << 16) |
                     ((u32)buf[pos + 2] << 8) | (u32)buf[pos + 3];
            u32 w1 = ((u32)buf[pos + 4] << 24) | ((u32)buf[pos + 5] << 16) |
                     ((u32)buf[pos + 6] << 8) | (u32)buf[pos + 7];
            u32 w = w0;
            pos += 8;
            for (i = 0; i < cnt; i++) {
                int q2;
                s32 err_q;
                s16 rec;
                if (i == 16) w = w1;
                q2 = (int)((w >> 30) & 0x03UL);
                err_q = (q2 >= 2) ? (q2 - 4) : q2;
                w <<= 2;
                rec = reconstruct_v2(p1, p2, sm, sh, err_q);
                out[out_idx++] = rec;
                p2 = p1;
                p1 = rec;
            }
        } else if (bmode == 2) {
            int rem = cnt;
            for (g = 0; g < 4; g++) {
                u32 v24 = ((u32)buf[pos] << 16) | ((u32)buf[pos + 1] << 8) | (u32)buf[pos + 2];
                int n = (rem > 8) ? 8 : rem;
                pos += 3;
                v24 <<= 8;
                for (k = 0; k < n; k++) {
                    int q3 = (int)((v24 >> 29) & 0x07UL);
                    s32 err_q = (q3 >= 4) ? (q3 - 8) : q3;
                    s16 rec = reconstruct_v2(p1, p2, sm, sh, err_q);
                    v24 <<= 3;
                    out[out_idx++] = rec;
                    p2 = p1;
                    p1 = rec;
                }
                rem -= n;
            }
        } else {
            for (i = 0; i < cnt; i++) {
                u8 b = buf[pos + (i >> 1)];
                int nib = (i & 1) ? (b & 0x0F) : (b >> 4);
                s32 err_q = (nib >= 8) ? (nib - 16) : nib;
                s16 rec = reconstruct_v2(p1, p2, sm, sh, err_q);
                out[out_idx++] = rec;
                p2 = p1;
                p1 = rec;
            }
            pos += 16;
        }
    }
}

int main(int argc, char **argv) {
    const char *rwc_path;
    char wav_path[512];
    FILE *fin, *fout;
    u8 file_hdr[32], wav_hdr[44];
    u8 channels, bits;
    u16 sample_rate, seek_entries, block_align;
    u32 total_chunks, orig_data_bytes, written_bytes = 0, c_idx;
    u8 ch_hdr[8], payload[2600], pcm_out[4096];
    s16 mid_buf[4096], side_buf[512];

    if (argc < 2) {
        printf("Usage: rwc2wav <input.rwc> [output.wav]\n");
        return 1;
    }

    rwc_path = argv[1];
    if (argc >= 3) {
        strncpy(wav_path, argv[2], sizeof(wav_path) - 1);
        wav_path[sizeof(wav_path) - 1] = '\0';
    } else {
        const char *dot = strrchr(rwc_path, '.');
        size_t len = dot ? (size_t)(dot - rwc_path) : strlen(rwc_path);
        if (len > sizeof(wav_path) - 5) len = sizeof(wav_path) - 5;
        memcpy(wav_path, rwc_path, len);
        strcpy(wav_path + len, ".wav");
    }

    fin = fopen(rwc_path, "rb");
    if (!fin) {
        fprintf(stderr, "Error: Cannot open '%s'\n", rwc_path);
        return 1;
    }

    if (fread(file_hdr, 1, 32, fin) != 32 || memcmp(file_hdr, "RWC\x02", 4) != 0) {
        fprintf(stderr, "Error: Not a valid RWC v0.2 file.\n");
        fclose(fin);
        return 1;
    }

    channels        = file_hdr[4];
    bits            = file_hdr[5];
    sample_rate     = rd_u16(file_hdr + 6);
    total_chunks    = rd_u32(file_hdr + 12);
    orig_data_bytes = rd_u32(file_hdr + 16);
    seek_entries    = rd_u16(file_hdr + 20);
    block_align     = (u16)(channels * (bits / 8));

    if (seek_entries > 0) {
        fseek(fin, (long)(32UL + (u32)seek_entries * 4UL), SEEK_SET);
    }

    fout = fopen(wav_path, "wb");
    if (!fout) {
        fprintf(stderr, "Error: Cannot create '%s'\n", wav_path);
        fclose(fin);
        return 1;
    }

    memcpy(wav_hdr, "RIFF", 4);
    wr_u32(wav_hdr + 4, 36UL + orig_data_bytes);
    memcpy(wav_hdr + 8, "WAVEfmt ", 8);
    wr_u32(wav_hdr + 16, 16UL);
    wr_u16(wav_hdr + 20, 1);
    wr_u16(wav_hdr + 22, channels);
    wr_u32(wav_hdr + 24, sample_rate);
    wr_u32(wav_hdr + 28, (u32)sample_rate * (u32)block_align);
    wr_u16(wav_hdr + 32, block_align);
    wr_u16(wav_hdr + 34, bits);
    memcpy(wav_hdr + 36, "data", 4);
    wr_u32(wav_hdr + 40, orig_data_bytes);
    fwrite(wav_hdr, 1, 44, fout);

    for (c_idx = 0; c_idx < total_chunks; c_idx++) {
        u16 plen, mid_plen;
        u32 to_write;
        int samples_cnt = (bits == 16) ? 2048 : 4096;
        int i;

        if (fread(ch_hdr, 1, 8, fin) != 8) break;
        plen = rd_u16(ch_hdr + 0);
        mid_plen = rd_u16(ch_hdr + 2);
        if (plen > sizeof(payload) || fread(payload, 1, plen, fin) != plen) break;

        if (channels == 1) {
            decode_channel(payload, samples_cnt, mid_buf);
            if (bits == 16) {
                for (i = 0; i < 2048; i++) wr_u16(pcm_out + i * 2, (u16)mid_buf[i]);
            } else {
                for (i = 0; i < 4096; i++) pcm_out[i] = s16_to_u8(mid_buf[i]);
            }
        } else {
            int frames = samples_cnt / 2;
            int side_cnt = frames / 4;
            decode_channel(payload, frames, mid_buf);
            decode_channel(payload + mid_plen, side_cnt, side_buf);
            for (i = 0; i < side_cnt; i++) {
                s32 s0 = side_buf[i];
                s32 s4 = (i + 1 < side_cnt) ? side_buf[i + 1] : s0;
                s32 s2 = (s0 + s4) >> 1;
                s32 s1 = (s0 + s2) >> 1;
                s32 s3 = (s2 + s4) >> 1;
                s32 sv[4];
                int k;
                sv[0] = s0; sv[1] = s1; sv[2] = s2; sv[3] = s3;
                for (k = 0; k < 4; k++) {
                    int f = i * 4 + k;
                    s32 m = mid_buf[f];
                    s32 hs = sv[k] >> 1;
                    s16 l_out = clamp16(m + hs);
                    s16 r_out = clamp16(m - hs);
                    if (bits == 16) {
                        wr_u16(pcm_out + f * 4 + 0, (u16)l_out);
                        wr_u16(pcm_out + f * 4 + 2, (u16)r_out);
                    } else {
                        pcm_out[f * 2 + 0] = s16_to_u8(l_out);
                        pcm_out[f * 2 + 1] = s16_to_u8(r_out);
                    }
                }
            }
        }

        to_write = orig_data_bytes - written_bytes;
        if (to_write > 4096UL) to_write = 4096UL;
        if (to_write > 0) {
            fwrite(pcm_out, 1, (size_t)to_write, fout);
            written_bytes += to_write;
        }
    }

    fclose(fout);
    fclose(fin);
    printf("Decoded : %s -> %s (%lu bytes, %u-bit)\n",
           rwc_path, wav_path, (unsigned long)written_bytes, bits);
    return 0;
}
