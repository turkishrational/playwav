/*
 * wav2rwc.c - Portable Zero-Dependency RWC v0.2 Audio Encoder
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

#define CHUNK_PCM_BYTES      4096
#define SEEK_THRESHOLD_BYTES 65536UL
#define SUBBLOCK_SIZE        32

static s16 clamp16(s32 v) {
    if (v > 32767L) return 32767;
    if (v < -32768L) return -32768;
    return (s16)v;
}

static s16 predict_next(s16 prev1, s16 prev2, int sm) {
    s32 diff, slope;
    if (sm == 0) return prev1;
    diff = (s32)prev1 - (s32)prev2;
    if (sm == 1)      slope = diff >> 2;
    else if (sm == 2) slope = diff >> 1;
    else              slope = diff - (diff >> 2);
    return clamp16((s32)prev1 + slope);
}

static int encode_subblock(const s16 *samples, int n, s16 prev1, s16 prev2,
                           u8 *out_buf, s16 *out_p1, s16 *out_p2) {
    u32 best_cost = 0xFFFFFFFFUL;
    u8  best_ctrl = 0;
    u8  best_bytes[16];
    int best_len = 0;
    s16 best_p1 = prev1, best_p2 = prev2;
    int sm, bmode, sh, i, g, k;

    for (sm = 0; sm < 4; sm++) {
        /* 1. Check 0-bit mode (sh = 15, bmode = 0) */
        s16 p1 = prev1, p2 = prev2;
        u32 err_sq = 0;
        for (i = 0; i < n; i++) {
            s16 pred = predict_next(p1, p2, sm);
            s32 d = (s32)samples[i] - (s32)pred;
            u32 d2 = (u32)(d * d);
            if (err_sq > 0xFFFFFFFFUL - d2) err_sq = 0xFFFFFFFFUL;
            else err_sq += d2;
            p2 = p1;
            p1 = pred;
        }
        if (err_sq <= (u32)(n * 16) && err_sq < best_cost) {
            best_cost = err_sq;
            best_ctrl = (u8)((sm << 4) | 15);
            best_len = 0;
            best_p1 = p1;
            best_p2 = p2;
        }

        /* 2. Check bmode 0..3 (1-bit, 2-bit, 3-bit, 4-bit) */
        for (bmode = 0; bmode < 4; bmode++) {
            int q_min = -(1 << bmode);
            int q_max = (1 << bmode) - 1;
            int bit_width = bmode + 1;
            int byte_len = (n * bit_width + 7) >> 3;
            u32 rate_penalty = (u32)byte_len * 24UL;

            for (sh = 0; sh < 15; sh++) {
                s32 half = (sh > 0) ? (1L << (sh - 1)) : 0L;
                int qs[32];
                u32 cost;

                p1 = prev1;
                p2 = prev2;
                err_sq = 0;

                for (i = 0; i < n; i++) {
                    s16 pred = predict_next(p1, p2, sm);
                    s32 diff = (s32)samples[i] - (s32)pred;
                    s32 q, d;
                    s16 rec;
                    u32 d2;

                    if (diff >= 0) q = (diff + half) >> sh;
                    else           q = -((-diff + half) >> sh);

                    if (q < q_min) q = q_min;
                    else if (q > q_max) q = q_max;

                    rec = clamp16((s32)pred + (q << sh));
                    d = (s32)samples[i] - (s32)rec;
                    d2 = (u32)(d * d);
                    if (err_sq > 0xFFFFFFFFUL - d2) {
                        err_sq = 0xFFFFFFFFUL;
                        break;
                    }
                    err_sq += d2;
                    qs[i] = (int)q;
                    p2 = p1;
                    p1 = rec;
                }

                if (err_sq > 0xFFFFFFFFUL - rate_penalty) continue;
                cost = err_sq + rate_penalty;

                if (cost < best_cost) {
                    best_cost = cost;
                    best_ctrl = (u8)((bmode << 6) | (sm << 4) | sh);
                    best_p1 = p1;
                    best_p2 = p2;

                    if (bmode == 0) {
                        u32 w = 0;
                        for (i = 0; i < 32; i++) {
                            u32 bit = (i < n && qs[i] > 0) ? 1UL : 0UL;
                            w = (w << 1) | bit;
                        }
                        best_bytes[0] = (u8)(w >> 24);
                        best_bytes[1] = (u8)(w >> 16);
                        best_bytes[2] = (u8)(w >> 8);
                        best_bytes[3] = (u8)(w);
                        best_len = 4;
                    } else if (bmode == 1) {
                        u32 w0 = 0, w1 = 0;
                        for (i = 0; i < 16; i++) {
                            u32 v = (i < n) ? ((u32)qs[i] & 0x03UL) : 0UL;
                            w0 = (w0 << 2) | v;
                        }
                        for (i = 16; i < 32; i++) {
                            u32 v = (i < n) ? ((u32)qs[i] & 0x03UL) : 0UL;
                            w1 = (w1 << 2) | v;
                        }
                        best_bytes[0] = (u8)(w0 >> 24);
                        best_bytes[1] = (u8)(w0 >> 16);
                        best_bytes[2] = (u8)(w0 >> 8);
                        best_bytes[3] = (u8)(w0);
                        best_bytes[4] = (u8)(w1 >> 24);
                        best_bytes[5] = (u8)(w1 >> 16);
                        best_bytes[6] = (u8)(w1 >> 8);
                        best_bytes[7] = (u8)(w1);
                        best_len = 8;
                    } else if (bmode == 2) {
                        int pos = 0;
                        for (g = 0; g < 4; g++) {
                            u32 v24 = 0;
                            for (k = 0; k < 8; k++) {
                                int idx = g * 8 + k;
                                u32 v = (idx < n) ? ((u32)qs[idx] & 0x07UL) : 0UL;
                                v24 = (v24 << 3) | v;
                            }
                            best_bytes[pos++] = (u8)(v24 >> 16);
                            best_bytes[pos++] = (u8)(v24 >> 8);
                            best_bytes[pos++] = (u8)(v24);
                        }
                        best_len = 12;
                    } else {
                        int pos = 0;
                        for (i = 0; i < 32; i += 2) {
                            u8 hi = (i < n) ? ((u8)qs[i] & 0x0F) : 0;
                            u8 lo = (i + 1 < n) ? ((u8)qs[i + 1] & 0x0F) : 0;
                            best_bytes[pos++] = (u8)((hi << 4) | lo);
                        }
                        best_len = 16;
                    }
                }
            }
        }
    }

    out_buf[0] = best_ctrl;
    if (best_len > 0) memcpy(out_buf + 1, best_bytes, (size_t)best_len);
    *out_p1 = best_p1;
    *out_p2 = best_p2;
    return 1 + best_len;
}

static int encode_channel(const s16 *samples, int cnt, u8 *out_buf) {
    s16 s0, s1, p1, p2;
    int rem, sb_count, pos, i;

    if (cnt <= 0) return 0;
    s0 = samples[0];
    s1 = (cnt > 1) ? samples[1] : s0;
    rem = cnt - 2;
    sb_count = (rem + SUBBLOCK_SIZE - 1) / SUBBLOCK_SIZE;

    out_buf[0] = (u8)(s0 & 0xFF);
    out_buf[1] = (u8)((s0 >> 8) & 0xFF);
    out_buf[2] = (u8)(s1 & 0xFF);
    out_buf[3] = (u8)((s1 >> 8) & 0xFF);
    out_buf[4] = (u8)sb_count;
    out_buf[5] = 0;
    pos = 6;

    p2 = s0;
    p1 = s1;
    for (i = 0; i < rem; i += SUBBLOCK_SIZE) {
        int n = rem - i;
        if (n > SUBBLOCK_SIZE) n = SUBBLOCK_SIZE;
        pos += encode_subblock(samples + 2 + i, n, p1, p2, out_buf + pos, &p1, &p2);
    }
    return pos;
}

static s16 apply_stereo_wide(s32 side_val, int wide_mode) {
    if (wide_mode == 1)      side_val = side_val + (side_val >> 2); /* 1.25x */
    else if (wide_mode == 2) side_val = side_val + (side_val >> 1); /* 1.50x */
    else if (wide_mode == 3) side_val = side_val << 1;              /* 2.00x */
    return clamp16(side_val);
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

int main(int argc, char **argv) {
    const char *wav_path = NULL;
    char rwc_path[512];
    int wide_mode = 0, seek_sec = 5, i;
    FILE *fin, *fout;
    u8 hdr[12], sub_hdr[8], fmt_buf[40], file_hdr[32];
    u16 audio_fmt = 0, channels = 0, bits = 0;
    u32 sample_rate = 0, data_bytes = 0, orig_data_bytes = 0;
    u32 total_chunks, seek_step = 0, seek_entries = 0;
    u32 first_chunk_offset, cur_chunk_off, c_idx;
    u32 *seek_table = NULL;
    u8 raw_chunk[4096];
    s16 pcm_blk[2048];
    s16 mid_blk[1024], side_sub[256];
    u8 payload_buf[1400];
    u16 prev_plen = 0;
    long out_total;

    if (argc < 2) {
        printf("Usage: wav2rwc <input.wav> [output.rwc] [--wide 1.0|1.25|1.5|2.0] [--seek 5]\n");
        return 1;
    }

    wav_path = argv[1];
    rwc_path[0] = '\0';

    for (i = 2; i < argc; i++) {
        if (strcmp(argv[i], "--wide") == 0 && i + 1 < argc) {
            const char *v = argv[++i];
            if (strcmp(v, "1.25") == 0 || strcmp(v, "1") == 0) wide_mode = 1;
            else if (strcmp(v, "1.5") == 0 || strcmp(v, "1.50") == 0 || strcmp(v, "2") == 0) wide_mode = 2;
            else if (strcmp(v, "2.0") == 0 || strcmp(v, "3") == 0) wide_mode = 3;
            else wide_mode = 0;
        } else if (strcmp(argv[i], "--seek") == 0 && i + 1 < argc) {
            seek_sec = atoi(argv[++i]);
        } else if (argv[i][0] != '-' && rwc_path[0] == '\0') {
            strncpy(rwc_path, argv[i], sizeof(rwc_path) - 1);
            rwc_path[sizeof(rwc_path) - 1] = '\0';
        }
    }

    if (rwc_path[0] == '\0') {
        const char *dot = strrchr(wav_path, '.');
        size_t len = dot ? (size_t)(dot - wav_path) : strlen(wav_path);
        if (len > sizeof(rwc_path) - 5) len = sizeof(rwc_path) - 5;
        memcpy(rwc_path, wav_path, len);
        strcpy(rwc_path + len, ".rwc");
    }

    fin = fopen(wav_path, "rb");
    if (!fin) {
        fprintf(stderr, "Error: Cannot open input file '%s'\n", wav_path);
        return 1;
    }

    if (fread(hdr, 1, 12, fin) != 12 || memcmp(hdr, "RIFF", 4) != 0 || memcmp(hdr + 8, "WAVE", 4) != 0) {
        fprintf(stderr, "Error: Invalid RIFF/WAVE header.\n");
        fclose(fin);
        return 1;
    }

    while (fread(sub_hdr, 1, 8, fin) == 8) {
        u32 sub_sz = rd_u32(sub_hdr + 4);
        if (memcmp(sub_hdr, "fmt ", 4) == 0) {
            u32 to_read = (sub_sz < sizeof(fmt_buf)) ? sub_sz : sizeof(fmt_buf);
            if (fread(fmt_buf, 1, to_read, fin) != to_read) break;
            if (sub_sz > to_read) fseek(fin, (long)(sub_sz - to_read), SEEK_CUR);
            audio_fmt   = rd_u16(fmt_buf + 0);
            channels    = rd_u16(fmt_buf + 2);
            sample_rate = rd_u32(fmt_buf + 4);
            bits        = rd_u16(fmt_buf + 14);
        } else if (memcmp(sub_hdr, "data", 4) == 0) {
            data_bytes = sub_sz;
            break;
        } else {
            fseek(fin, (long)((sub_sz + 1UL) & ~1UL), SEEK_CUR);
        }
    }

    if (audio_fmt != 1 || (channels != 1 && channels != 2) || (bits != 8 && bits != 16) || data_bytes == 0) {
        fprintf(stderr, "Error: Unsupported WAV format (need PCM 8/16-bit Mono/Stereo).\n");
        fclose(fin);
        return 1;
    }

    orig_data_bytes = (bits == 16) ? data_bytes : (data_bytes * 2UL);
    total_chunks = (orig_data_bytes + (CHUNK_PCM_BYTES - 1UL)) / CHUNK_PCM_BYTES;

    if (orig_data_bytes > SEEK_THRESHOLD_BYTES && seek_sec > 0) {
        u32 frames_per_chunk = (CHUNK_PCM_BYTES / 2UL) / channels;
        seek_step = ((sample_rate * (u32)seek_sec) + (frames_per_chunk / 2UL)) / frames_per_chunk;
        if (seek_step == 0) seek_step = 1;
        seek_entries = (total_chunks + seek_step - 1UL) / seek_step;
        seek_table = (u32 *)calloc(seek_entries, sizeof(u32));
        if (!seek_table) {
            fprintf(stderr, "Error: Out of memory for seek table.\n");
            fclose(fin);
            return 1;
        }
    }

    fout = fopen(rwc_path, "wb");
    if (!fout) {
        fprintf(stderr, "Error: Cannot create output file '%s'\n", rwc_path);
        free(seek_table);
        fclose(fin);
        return 1;
    }

    first_chunk_offset = 32UL + (seek_entries * 4UL);
    memset(file_hdr, 0, 32);
    memcpy(file_hdr, "RWC\x02", 4);
    file_hdr[4] = (u8)channels;
    file_hdr[5] = 16;
    wr_u16(file_hdr + 6, (u16)sample_rate);
    wr_u32(file_hdr + 8, CHUNK_PCM_BYTES);
    wr_u32(file_hdr + 12, total_chunks);
    wr_u32(file_hdr + 16, orig_data_bytes);
    wr_u16(file_hdr + 20, (u16)seek_entries);
    wr_u16(file_hdr + 22, (u16)seek_step);

    fwrite(file_hdr, 1, 32, fout);
    if (seek_entries > 0) {
        u8 zero4[4] = {0, 0, 0, 0};
        u32 e;
        for (e = 0; e < seek_entries; e++) fwrite(zero4, 1, 4, fout);
    }

    cur_chunk_off = first_chunk_offset;
    for (c_idx = 0; c_idx < total_chunks; c_idx++) {
        u32 in_chunk_bytes = (bits == 16) ? 4096UL : 2048UL;
        u32 rem_in = data_bytes - (c_idx * in_chunk_bytes);
        size_t to_read = (rem_in < in_chunk_bytes) ? (size_t)rem_in : (size_t)in_chunk_bytes;
        size_t got = fread(raw_chunk, 1, to_read, fin);
        u16 mid_plen, plen;
        u8 ch_hdr[8];

        if (got < in_chunk_bytes) memset(raw_chunk + got, (bits == 16) ? 0 : 128, in_chunk_bytes - got);

        if (bits == 16) {
            for (i = 0; i < 2048; i++) pcm_blk[i] = (s16)rd_u16(raw_chunk + i * 2);
        } else {
            for (i = 0; i < 2048; i++) pcm_blk[i] = (s16)(((int)raw_chunk[i] - 128) << 8);
        }

        if (seek_entries > 0 && (c_idx % seek_step) == 0) {
            u32 idx = c_idx / seek_step;
            if (idx < seek_entries) seek_table[idx] = cur_chunk_off;
        }

        if (channels == 1) {
            mid_plen = (u16)encode_channel(pcm_blk, 2048, payload_buf);
            plen = mid_plen;
        } else {
            int f;
            for (f = 0; f < 1024; f++) {
                s32 l_val = pcm_blk[f * 2];
                s32 r_val = pcm_blk[f * 2 + 1];
                mid_blk[f] = (s16)((l_val + r_val) >> 1);
                if ((f & 3) == 0) {
                    side_sub[f >> 2] = apply_stereo_wide(l_val - r_val, wide_mode);
                }
            }
            mid_plen = (u16)encode_channel(mid_blk, 1024, payload_buf);
            plen = (u16)(mid_plen + encode_channel(side_sub, 256, payload_buf + mid_plen));
        }

        wr_u16(ch_hdr + 0, plen);
        wr_u16(ch_hdr + 2, mid_plen);
        wr_u16(ch_hdr + 4, prev_plen);
        ch_hdr[6] = 0;
        ch_hdr[7] = 2;

        fwrite(ch_hdr, 1, 8, fout);
        fwrite(payload_buf, 1, plen, fout);
        cur_chunk_off += 8UL + (u32)plen;
        prev_plen = plen;
    }

    if (seek_entries > 0) {
        u32 e;
        fseek(fout, 32L, SEEK_SET);
        for (e = 0; e < seek_entries; e++) {
            u8 b4[4];
            if (seek_table[e] == 0) seek_table[e] = cur_chunk_off;
            wr_u32(b4, seek_table[e]);
            fwrite(b4, 1, 4, fout);
        }
        fseek(fout, 0L, SEEK_END);
    }

    out_total = ftell(fout);
    fclose(fout);
    fclose(fin);
    free(seek_table);

    printf("Encoded : %s -> %s\n", wav_path, rwc_path);
    printf("Format  : %lu Hz, %s, 16-bit\n", (unsigned long)sample_rate, (channels == 2) ? "Stereo" : "Mono");
    printf("Size    : %lu B -> %ld B (Ratio: %.2fx, SeekEntries: %lu)\n",
           (unsigned long)orig_data_bytes, out_total,
           (out_total > 0) ? ((double)orig_data_bytes / (double)out_total) : 0.0,
           (unsigned long)seek_entries);
    return 0;
}
