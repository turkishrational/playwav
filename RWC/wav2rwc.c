/*
 * wav2rwc.c - Portable Zero-Dependency RWC v0.2 Audio Encoder
 * Exact port of reference evaluate_subblock_fast (~7.6x ratio, <1s encode),
 * extended with 4-sample anti-aliased Side, --wide stereo width, and --bits 8.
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

static int encode_subblock_fast(const s16 *samples, int n, s16 prev2, s16 prev1,
                                int is_side, int is_8bit, u8 *out_buf,
                                s16 *out_p2, s16 *out_p1) {
    static const int sm_order[4] = {0, 2, 1, 3};
    static const int cand_bmode[4] = {0, 1, 2, 3};
    static const int cand_is1[4]   = {1, 0, 0, 0};
    static const int cand_minq[4]  = {-1, -2, -4, -8};
    static const int cand_maxq[4]  = {1, 1, 3, 7};
    static const int cand_bcost[4] = {4, 8, 12, 16};

    s32 gate = is_8bit ? (is_side ? 1024L : 256L) : (is_side ? 40L : 4L);
    int idx_s, c, sm, k, i;
    unsigned long long best_score = 0xFFFFFFFFFFFFFFFFULL;
    int best_bmode = 1, best_sm = 2, best_sh = 0;
    u32 abs_sum = 0;
    unsigned long long blk_energy, rd_lambda;
    s16 first_s, p0[4];
    s32 abs_err0[4];

    /* 1. Fast 0-bit silence/slope gate check */
    for (idx_s = 0; idx_s < 4; idx_s++) {
        s16 tp2 = prev2, tp1 = prev1;
        int ok = 1;
        sm = sm_order[idx_s];
        for (k = 0; k < n; k++) {
            s16 pred = predict_next(tp1, tp2, sm);
            s32 err = (s32)samples[k] - (s32)pred;
            if (err > gate || err < -gate) {
                ok = 0;
                break;
            }
            tp2 = tp1;
            tp1 = pred;
        }
        if (ok) {
            out_buf[0] = (u8)((sm << 4) | 15);
            *out_p2 = tp2;
            *out_p1 = tp1;
            return 1;
        }
    }

    /* 2. Energy-adaptive Rate-Distortion Lambda (exact match with reference) */
    for (k = 0; k < n; k++) {
        s32 v = samples[k];
        abs_sum += (u32)(v >= 0 ? v : -v);
    }
    blk_energy = (unsigned long long)(abs_sum >> 5);
    rd_lambda = blk_energy * (unsigned long long)(is_side ? 85 : 34);
    if (rd_lambda < 5500ULL) rd_lambda = 5500ULL;

    first_s = samples[0];
    for (sm = 0; sm < 4; sm++) {
        s32 e;
        p0[sm] = predict_next(prev1, prev2, sm);
        e = (s32)first_s - (s32)p0[sm];
        abs_err0[sm] = (e >= 0) ? e : -e;
    }

    for (c = 0; c < 4; c++) {
        int bmode = cand_bmode[c];
        int is_1bit = cand_is1[c];
        int min_q = cand_minq[c];
        int max_q = cand_maxq[c];
        int max_pos = is_1bit ? 2 : max_q;
        unsigned long long base_cost = (unsigned long long)cand_bcost[c] * rd_lambda;

        if (base_cost >= best_score) continue;

        for (sm = 0; sm < 4; sm++) {
            s32 e0 = abs_err0[sm];
            int min_sh = is_8bit ? 8 : 0;
            int chosen_sh = 14;
            int sh;
            s16 tp2, tp1;
            s32 half;
            unsigned long long sse = 0, score;

            while (min_sh < 14 && e0 > ((s32)(max_pos + 1) << min_sh)) {
                min_sh++;
            }

            for (sh = min_sh; sh < 15; sh++) {
                int overload = 0;
                s32 lim1 = 2L << sh;
                half = (sh > 0) ? (1L << (sh - 1)) : 0L;
                tp2 = prev2;
                tp1 = prev1;

                for (k = 0; k < n; k++) {
                    s16 pred = predict_next(tp1, tp2, sm);
                    s32 err = (s32)samples[k] - (s32)pred;
                    s32 qr;

                    if (is_1bit) {
                        if (err > lim1 || err < -lim1) {
                            overload = 1;
                            break;
                        }
                        qr = (err >= 0) ? 1 : -1;
                    } else {
                        if (sh == 0)       qr = err;
                        else if (err >= 0) qr = (err + half) >> sh;
                        else               qr = -((-err + half) >> sh);

                        if (qr < min_q || qr > max_q) {
                            overload = 1;
                            break;
                        }
                    }
                    tp2 = tp1;
                    tp1 = clamp16((s32)pred + (qr << sh));
                }
                if (!overload) {
                    chosen_sh = sh;
                    break;
                }
            }

            tp2 = prev2;
            tp1 = prev1;
            half = (chosen_sh > 0) ? (1L << (chosen_sh - 1)) : 0L;
            for (k = 0; k < n; k++) {
                s16 pred = predict_next(tp1, tp2, sm);
                s16 sk = samples[k];
                s32 err = (s32)sk - (s32)pred;
                s32 q, d;
                s16 rec;

                if (is_1bit) {
                    q = (err >= 0) ? 1 : -1;
                } else {
                    if (chosen_sh == 0)  q = err;
                    else if (err >= 0)   q = (err + half) >> chosen_sh;
                    else                 q = -((-err + half) >> chosen_sh);

                    if (q < min_q) q = min_q;
                    else if (q > max_q) q = max_q;
                }
                rec = clamp16((s32)pred + (q << chosen_sh));
                d = (s32)sk - (s32)rec;
                sse += (unsigned long long)((long long)d * (long long)d);
                tp2 = tp1;
                tp1 = rec;
            }

            score = sse + base_cost;
            if (score < best_score) {
                best_score = score;
                best_bmode = bmode;
                best_sm = sm;
                best_sh = chosen_sh;
            }
        }
    }

    /* 3. Emit chosen subblock bits */
    out_buf[0] = (u8)(((best_bmode & 3) << 6) | ((best_sm & 3) << 4) | (best_sh & 15));
    {
        s16 tp2 = prev2, tp1 = prev1;
        s32 half = (best_sh > 0) ? (1L << (best_sh - 1)) : 0L;

        if (best_bmode == 0) {
            u8 bits[32];
            for (i = 0; i < 32; i++) bits[i] = 1;
            for (k = 0; k < n; k++) {
                s16 pred = predict_next(tp1, tp2, best_sm);
                s32 q;
                if ((s32)samples[k] - (s32)pred >= 0) {
                    q = 1; bits[k] = 1;
                } else {
                    q = -1; bits[k] = 0;
                }
                tp2 = tp1;
                tp1 = clamp16((s32)pred + (q << best_sh));
            }
            for (i = 0; i < 4; i++) {
                int b = i * 8;
                out_buf[1 + i] = (u8)(
                    (bits[b] << 7) | (bits[b + 1] << 6) |
                    (bits[b + 2] << 5) | (bits[b + 3] << 4) |
                    (bits[b + 4] << 3) | (bits[b + 5] << 2) |
                    (bits[b + 6] << 1) | bits[b + 7]
                );
            }
            *out_p2 = tp2;
            *out_p1 = tp1;
            return 5;
        } else if (best_bmode == 1) {
            u8 qv[32];
            memset(qv, 0, 32);
            for (k = 0; k < n; k++) {
                s16 pred = predict_next(tp1, tp2, best_sm);
                s32 err = (s32)samples[k] - (s32)pred;
                s32 q = (best_sh == 0) ? err : ((err >= 0) ? ((err + half) >> best_sh) : -((-err + half) >> best_sh));
                if (q < -2) q = -2; else if (q > 1) q = 1;
                qv[k] = (u8)(q & 3);
                tp2 = tp1;
                tp1 = clamp16((s32)pred + (q << best_sh));
            }
            for (i = 0; i < 8; i++) {
                int b = i * 4;
                out_buf[1 + i] = (u8)((qv[b] << 6) | (qv[b + 1] << 4) | (qv[b + 2] << 2) | qv[b + 3]);
            }
            *out_p2 = tp2;
            *out_p1 = tp1;
            return 9;
        } else if (best_bmode == 2) {
            u8 qv[32];
            memset(qv, 0, 32);
            for (k = 0; k < n; k++) {
                s16 pred = predict_next(tp1, tp2, best_sm);
                s32 err = (s32)samples[k] - (s32)pred;
                s32 q = (best_sh == 0) ? err : ((err >= 0) ? ((err + half) >> best_sh) : -((-err + half) >> best_sh));
                if (q < -4) q = -4; else if (q > 3) q = 3;
                qv[k] = (u8)(q & 7);
                tp2 = tp1;
                tp1 = clamp16((s32)pred + (q << best_sh));
            }
            for (i = 0; i < 4; i++) {
                int b = i * 8;
                u32 v24 = ((u32)qv[b] << 21) | ((u32)qv[b + 1] << 18) |
                          ((u32)qv[b + 2] << 15) | ((u32)qv[b + 3] << 12) |
                          ((u32)qv[b + 4] << 9)  | ((u32)qv[b + 5] << 6)  |
                          ((u32)qv[b + 6] << 3)  | (u32)qv[b + 7];
                out_buf[1 + i * 3 + 0] = (u8)((v24 >> 16) & 255);
                out_buf[1 + i * 3 + 1] = (u8)((v24 >> 8) & 255);
                out_buf[1 + i * 3 + 2] = (u8)(v24 & 255);
            }
            *out_p2 = tp2;
            *out_p1 = tp1;
            return 13;
        } else {
            u8 qv[32];
            memset(qv, 0, 32);
            for (k = 0; k < n; k++) {
                s16 pred = predict_next(tp1, tp2, best_sm);
                s32 err = (s32)samples[k] - (s32)pred;
                s32 q = (best_sh == 0) ? err : ((err >= 0) ? ((err + half) >> best_sh) : -((-err + half) >> best_sh));
                if (q < -8) q = -8; else if (q > 7) q = 7;
                qv[k] = (u8)(q & 15);
                tp2 = tp1;
                tp1 = clamp16((s32)pred + (q << best_sh));
            }
            for (i = 0; i < 16; i++) {
                int b = i * 2;
                out_buf[1 + i] = (u8)((qv[b] << 4) | qv[b + 1]);
            }
            *out_p2 = tp2;
            *out_p1 = tp1;
            return 17;
        }
    }
}

static int encode_channel_v2(const s16 *samples, int total, int is_side, int is_8bit, u8 *out_buf) {
    s16 s0 = samples[0];
    s16 s1 = (total > 1) ? samples[1] : s0;
    s16 prev2 = s0, prev1 = s1;
    int sb_count = (total - 2 + SUBBLOCK_SIZE - 1) / SUBBLOCK_SIZE;
    int pos = 6, idx = 2;

    out_buf[0] = (u8)(s0 & 0xFF);
    out_buf[1] = (u8)((s0 >> 8) & 0xFF);
    out_buf[2] = (u8)(s1 & 0xFF);
    out_buf[3] = (u8)((s1 >> 8) & 0xFF);
    out_buf[4] = (u8)sb_count;
    out_buf[5] = 0;

    while (idx < total) {
        int n = total - idx;
        if (n > SUBBLOCK_SIZE) n = SUBBLOCK_SIZE;
        pos += encode_subblock_fast(samples + idx, n, prev2, prev1, is_side, is_8bit,
                                    out_buf + pos, &prev2, &prev1);
        idx += n;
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
    int wide_mode = 0, seek_sec = 5, target_bits = 0, no_seek = 0, i;
    FILE *fin, *fout;
    u8 hdr[12], sub_hdr[8], fmt_buf[40], file_hdr[32];
    u16 audio_fmt = 0, channels = 0, in_bits = 0, out_bits = 16;
    u32 sample_rate = 0, data_bytes = 0, total_samples = 0, orig_data_bytes = 0;
    u32 total_chunks, samples_per_chunk, seek_step = 0, seek_entries = 0;
    u32 first_chunk_offset, cur_chunk_off, c_idx;
    u32 *seek_table = NULL;
    u8 raw_chunk[8192];
    s16 pcm_blk[4096];
    s16 mid_blk[2048], side_full[2048], side_sub[512];
    u8 payload_buf[2600];
    u16 prev_plen = 0;
    long out_total;

    if (argc < 2) {
        printf("Usage: wav2rwc <input.wav> [output.rwc] [--bits 8|16] [--wide 1.0|1.25|1.5|2.0] [--seek 5]\n");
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
        } else if (strcmp(argv[i], "--no-seek-table") == 0) {
            no_seek = 1;
        } else if ((strcmp(argv[i], "--bits") == 0 || strcmp(argv[i], "-b") == 0) && i + 1 < argc) {
            target_bits = atoi(argv[++i]);
        } else if (strcmp(argv[i], "--b8") == 0 || strcmp(argv[i], "-8") == 0) {
            target_bits = 8;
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
            in_bits     = rd_u16(fmt_buf + 14);
        } else if (memcmp(sub_hdr, "data", 4) == 0) {
            data_bytes = sub_sz;
            break;
        } else {
            fseek(fin, (long)((sub_sz + 1UL) & ~1UL), SEEK_CUR);
        }
    }

    if (audio_fmt != 1 || (channels != 1 && channels != 2) || (in_bits != 8 && in_bits != 16) || data_bytes == 0) {
        fprintf(stderr, "Error: Unsupported WAV format (need PCM 8/16-bit Mono/Stereo).\n");
        fclose(fin);
        return 1;
    }

    out_bits = (target_bits == 8) ? 8 : ((target_bits == 16) ? 16 : in_bits);
    total_samples = (in_bits == 16) ? (data_bytes / 2UL) : data_bytes;
    orig_data_bytes = (out_bits == 16) ? (total_samples * 2UL) : total_samples;
    samples_per_chunk = (out_bits == 16) ? 2048UL : 4096UL;
    total_chunks = (orig_data_bytes + (CHUNK_PCM_BYTES - 1UL)) / CHUNK_PCM_BYTES;

    if (!no_seek && orig_data_bytes > SEEK_THRESHOLD_BYTES && seek_sec > 0) {
        u32 frames_per_chunk = samples_per_chunk / channels;
        u32 chunks_per_sec = (sample_rate + (frames_per_chunk / 2UL)) / frames_per_chunk;
        if (chunks_per_sec == 0) chunks_per_sec = 1;
        seek_step = chunks_per_sec * (u32)seek_sec;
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
    file_hdr[5] = (u8)out_bits;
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
        u32 in_chunk_bytes = samples_per_chunk * (u32)(in_bits / 8);
        u32 rem_in = data_bytes - (c_idx * in_chunk_bytes);
        size_t to_read = (rem_in < in_chunk_bytes) ? (size_t)rem_in : (size_t)in_chunk_bytes;
        size_t got = fread(raw_chunk, 1, to_read, fin);
        u16 mid_plen, plen;
        u8 ch_hdr[8];
        int is_8 = (out_bits == 8) ? 1 : 0;

        if (got < in_chunk_bytes) memset(raw_chunk + got, (in_bits == 16) ? 0 : 128, in_chunk_bytes - got);

        if (in_bits == 16 && out_bits == 16) {
            for (i = 0; i < (int)samples_per_chunk; i++)
                pcm_blk[i] = (s16)rd_u16(raw_chunk + i * 2);
        } else if (in_bits == 16 && out_bits == 8) {
            for (i = 0; i < (int)samples_per_chunk; i++) {
                s32 s16_in = (s16)rd_u16(raw_chunk + i * 2);
                u32 u16_in = (u32)(s16_in + 32768L);
                u32 u8_out = (u16_in + 128UL) >> 8;
                if (u8_out > 255UL) u8_out = 255UL;
                pcm_blk[i] = (s16)(((s32)u8_out - 128L) << 8);
            }
        } else {
            for (i = 0; i < (int)samples_per_chunk; i++)
                pcm_blk[i] = (s16)(((int)raw_chunk[i] - 128) << 8);
        }

        if (seek_entries > 0 && (c_idx % seek_step) == 0) {
            u32 idx = c_idx / seek_step;
            if (idx < seek_entries) seek_table[idx] = cur_chunk_off;
        }

        if (channels == 1) {
            mid_plen = (u16)encode_channel_v2(pcm_blk, (int)samples_per_chunk, 0, is_8, payload_buf);
            plen = mid_plen;
        } else {
            int frames = (int)(samples_per_chunk / 2);
            int f;
            for (f = 0; f < frames; f++) {
                s32 l_val = pcm_blk[f * 2];
                s32 r_val = pcm_blk[f * 2 + 1];
                mid_blk[f] = clamp16((l_val + r_val + 1L) >> 1);
                side_full[f] = apply_stereo_wide(l_val - r_val, wide_mode);
            }
            for (f = 0; f < frames; f += 4) {
                side_sub[f >> 2] = clamp16(((s32)side_full[f] + (s32)side_full[f + 1] +
                                            (s32)side_full[f + 2] + (s32)side_full[f + 3] + 2L) >> 2);
            }
            mid_plen = (u16)encode_channel_v2(mid_blk, frames, 0, is_8, payload_buf);
            plen = (u16)(mid_plen + encode_channel_v2(side_sub, frames >> 2, 1, is_8, payload_buf + mid_plen));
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
    printf("Format  : %lu Hz, %s, %u-bit\n",
           (unsigned long)sample_rate, (channels == 2) ? "Stereo" : "Mono", out_bits);
    printf("Size    : %lu B -> %ld B (Ratio: %.2fx, SeekEntries: %lu)\n",
           (unsigned long)orig_data_bytes, out_total,
           (out_total > 0) ? ((double)orig_data_bytes / (double)out_total) : 0.0,
           (unsigned long)seek_entries);
    return 0;
}




