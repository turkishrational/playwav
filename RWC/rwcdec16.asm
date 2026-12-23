; ****************************************************************************
; rwcdec16.asm - Pure 16-bit (8086/80286/80386+) Decoder for RWC v0.2 Format
; ----------------------------------------------------------------------------
; Supports both 16-bit and 8-bit (BitsPerSample = 16 or 8) Mono/Stereo RWC.
; Zero 32-bit registers, zero MUL/DIV/FPU instructions.
; Decodes 1 RWC v0.2 chunk into 4,096 bytes of PCM directly at ES:DI.
;
; Concept & Architecture : Erdogan Tan
; Algorithm & Code       : Google Gemini (Google AI)
; Date                   : December 22, 2026
; License                : Free / Public Domain
; ****************************************************************************

; ----------------------------------------------------------------------------
; getRWCParameters: Parses 32-byte RWC v0.2 header in WAVFILEHEADERbuff
; ----------------------------------------------------------------------------
getRWCParameters:
        mov     byte [is_rwc], 1

        ; SeekTableEntries @ 0x14 (u16), SeekStepChunks @ 0x16 (u16)
        ; MUST be read BEFORE writing WAVE_AudioFormat (+20)!
        mov     ax, [WAVFILEHEADERbuff + 20]
        mov     [rwc_seek_entries], ax
        mov     dx, [WAVFILEHEADERbuff + 22]
        mov     [rwc_seek_step], dx

        ; FirstChunkOffset = 32 + (SeekTableEntries * 4)
        xor     dx, dx
        shl     ax, 1
        rcl     dx, 1
        shl     ax, 1
        rcl     dx, 1
        add     ax, 32
        adc     dx, 0
        mov     [rwc_first_chunk_off], ax
        mov     [rwc_first_chunk_off + 2], dx

        ; Seek file pointer to FirstChunkOffset
        mov     cx, dx
        mov     dx, ax
        mov     bx, [filehandle]
        mov     ax, 4200h
        int     21h

        mov     word [WAVE_AudioFormat], 1

        xor     ax, ax
        mov     al, [WAVFILEHEADERbuff + 4]     ; Channels (1 = Mono, 2 = Stereo)
        mov     [rwc_src_channels], al
        mov     [WAVE_NumChannels], ax          ; Native Mono (1) or Stereo (2) for SB16
        mov     al, [WAVFILEHEADERbuff + 5]     ; BitsPerSample (8 or 16)
        mov     [rwc_src_bits], al
        mov     [WAVE_BitsPerSample], ax
        mov     ax, [WAVFILEHEADERbuff + 6]     ; SampleRate
        mov     [WAVE_SampleRate], ax

        ; BlockAlign = Channels * (Bits / 8)
        mov     ax, [WAVE_NumChannels]
        cmp     byte [rwc_src_bits], 16
        jne     short .ba8
        shl     ax, 1
.ba8:
        mov     [WAVE_BlockAlign], ax

        ; OrigDataBytes (exact PCM payload size)
        mov     ax, [WAVFILEHEADERbuff + 16]
        mov     dx, [WAVFILEHEADERbuff + 18]
        mov     [DATA_SubchunkSize], ax
        mov     [DATA_SubchunkSize + 2], dx
        clc
        retn

; ----------------------------------------------------------------------------
; rwc_decode_to_es_di:
; Reads 1 RWC v0.2 chunk from [filehandle] and writes 4,096 bytes of PCM
; (16-bit signed or 8-bit unsigned) directly to ES:DI.
; ----------------------------------------------------------------------------
rwc_decode_to_es_di:
        push    bp
        push    bx
        push    cx
        push    dx
        push    si
        push    di
        mov     [rwc_out_off], di

        ; 1. Read 8-byte aligned RWC Chunk Header
        mov     bx, [filehandle]
        mov     dx, rwc_io_buf
        mov     cx, 8
        mov     ah, 3Fh
        int     21h
        jc      .rwc_eof
        cmp     ax, 8
        jb      .rwc_eof

        mov     cx, [rwc_io_buf]                ; PayloadLen @ 0x00
        mov     ax, [rwc_io_buf + 2]            ; MidPayloadLen @ 0x02
        mov     [rwc_enc_m_len], ax
        mov     ax, [rwc_io_buf + 4]            ; PrevPayloadLen @ 0x04
        mov     [rwc_prev_plen], ax

        mov     ax, 2500                        ; Max v0.2 chunk payload < 2500 bytes (supports 8-bit)
        cmp     ax, cx
        jb      .rwc_eof

        ; 2. Read compressed payload into rwc_io_buf + 8
        mov     dx, rwc_io_buf + 8
        mov     ah, 3Fh
        int     21h
        jc      .rwc_eof
        cmp     ax, cx
        jb      .rwc_eof

        cmp     byte [rwc_src_bits], 8
        je      short .decode_8bit

        ; === 16-BIT RWC SOURCE ===
        cmp     byte [rwc_src_channels], 1
        je      short .decode_mono_16

        ; 3A. 16-bit Stereo: Decode Mid (1024) -> ES:[DI]
        mov     si, rwc_io_buf + 8
        mov     di, [rwc_out_off]
        mov     word [rwc_target_cnt], 1024
        call    rwc_decode_mid_16

        ; 4A. 16-bit Stereo: Decode Side (256) -> DS:rwc_side_buf
        mov     si, rwc_io_buf + 8
        add     si, [rwc_enc_m_len]
        call    rwc_decode_side_sub_16

        ; 5A. Interpolate 256 -> 1024 & merge (L, R) at ES:[DI]
        mov     di, [rwc_out_off]
        mov     word [rwc_rem_samples], 256
        call    rwc_merge_side_4to1_16
        jmp     short .rwc_ok

.decode_mono_16:
        mov     si, rwc_io_buf + 8
        mov     di, [rwc_out_off]
        mov     word [rwc_target_cnt], 2048
        call    rwc_decode_mono_16
        jmp     short .rwc_ok

        ; === 8-BIT RWC SOURCE (Decode in DS:rwc_pcm16_tmp, pack 4096 u8 -> ES:DI) ===
.decode_8bit:
        push    es
        push    ds
        pop     es                              ; Temporarily set ES = DS for rwc_pcm16_tmp

        cmp     byte [rwc_src_channels], 1
        je      short .decode_mono_8

        ; 8-bit Stereo: Decode Mid (2048) -> DS:rwc_pcm16_tmp
        mov     si, rwc_io_buf + 8
        mov     di, rwc_pcm16_tmp
        mov     word [rwc_target_cnt], 2048
        call    rwc_decode_mid_16

        ; Decode Side (512) -> DS:rwc_side_buf
        mov     si, rwc_io_buf + 8
        add     si, [rwc_enc_m_len]
        call    rwc_decode_side_sub_16_8b

        ; Merge 512 -> 2048 frames (4096 int16 samples) in DS:rwc_pcm16_tmp
        mov     di, rwc_pcm16_tmp
        mov     word [rwc_rem_samples], 512
        call    rwc_merge_side_4to1_16
        jmp     short .pack_8bit_out

.decode_mono_8:
        ; 8-bit Mono: Decode 4096 samples -> DS:rwc_pcm16_tmp
        mov     si, rwc_io_buf + 8
        mov     di, rwc_pcm16_tmp
        mov     word [rwc_target_cnt], 4096
        call    rwc_decode_mono_16

.pack_8bit_out:
        pop     es                              ; Restore target ES (DMA buffer segment)
        mov     si, rwc_pcm16_tmp
        mov     di, [rwc_out_off]
        mov     cx, 4096
.p8_loop:
        lodsw
        add     ax, 128
        jno     short .p8_no_ovf
        mov     ax, 7FFFh
        js      short .p8_no_ovf
        mov     ax, 8000h
.p8_no_ovf:
        mov     al, ah
        add     al, 80h
        stosb
        loop    .p8_loop

.rwc_ok:
        pop     di
        pop     si
        pop     dx
        pop     cx
        pop     bx
        pop     bp
        clc
        retn

.rwc_eof:
        pop     di
        pop     si
        pop     dx
        pop     cx
        pop     bx
        pop     bp
        stc
        retn

; ----------------------------------------------------------------------------
; Macro: Bit-Exact Signed 16-bit 4-Mode Adaptive Slope Prediction
; ----------------------------------------------------------------------------
%macro PREDICT_V2_S16 0
        mov     al, [rwc_cur_sm]
        or      al, al
        jnz     short %%not_sm0
        mov     bp, bx
        jmp     short %%p_done
%%not_sm0:
        mov     ax, bx
        sub     ax, bp
        jno     short %%diff_no_ovf
        js      short %%ovf_pos
        stc
        jmp     short %%ovf_rcr
%%ovf_pos:
        clc
%%ovf_rcr:
        rcr     ax, 1
        cmp     byte [rwc_cur_sm], 2
        je      short %%add_slope
        ja      short %%ovf_sm3
        sar     ax, 1
        jmp     short %%add_slope
%%ovf_sm3:
        mov     cx, ax
        sar     cx, 1
        add     ax, cx
        jmp     short %%add_slope

%%diff_no_ovf:
        cmp     byte [rwc_cur_sm], 2
        je      short %%sm2
        ja      short %%sm3
        sar     ax, 1
        sar     ax, 1
        jmp     short %%add_slope
%%sm2:
        sar     ax, 1
        jmp     short %%add_slope
%%sm3:
        mov     cx, ax
        sar     cx, 1
        sar     cx, 1
        sub     ax, cx

%%add_slope:
        add     ax, bx
        jno     short %%p_set
        mov     ax, 7FFFh
        js      short %%p_set
        mov     ax, 8000h
%%p_set:
        mov     bp, ax
%%p_done:
%endmacro

%macro APPLY_ERR_V2_S16 0
        cbw
        mov     cl, [rwc_cur_sh]
        or      ax, ax
        jz      short %%ae_zero
        js      short %%ae_neg
        or      cl, cl
        jz      short %%ae_add
%%ae_pos_shl:
        shl     ax, 1
        jo      short %%ae_sat_pos
        js      short %%ae_sat_pos
        dec     cl
        jnz     short %%ae_pos_shl
        jmp     short %%ae_add
%%ae_neg:
        or      cl, cl
        jz      short %%ae_add
%%ae_neg_shl:
        shl     ax, 1
        jo      short %%ae_sat_neg
        jns     short %%ae_sat_neg
        dec     cl
        jnz     short %%ae_neg_shl
%%ae_add:
        add     ax, bp
        jno     short %%ae_done
        mov     ax, 7FFFh
        js      short %%ae_done
        mov     ax, 8000h
        jmp     short %%ae_done
%%ae_sat_pos:
        mov     ax, 7FFFh
        jmp     short %%ae_done
%%ae_sat_neg:
        mov     ax, 8000h
        jmp     short %%ae_done
%%ae_zero:
        mov     ax, bp
%%ae_done:
%endmacro

%macro EMIT_SAMPLE_16 1
        mov     bp, bx
        mov     bx, ax
%if %1 == 0
        mov     [es:di], ax
        add     di, 4
%elif %1 == 1
        mov     [di], ax
        add     di, 2
%elif %1 == 2
        mov     [es:di], ax
        add     di, 2
%endif
%endmacro

%macro DECODE_CHANNEL_BODY_16 1
        lodsw
%if %1 == 0
        mov     [es:di], ax
        add     di, 4
%elif %1 == 1
        mov     [di], ax
        add     di, 2
%elif %1 == 2
        mov     [es:di], ax
        add     di, 2
%endif
        mov     bp, ax

        lodsw
%if %1 == 0
        mov     [es:di], ax
        add     di, 4
%elif %1 == 1
        mov     [di], ax
        add     di, 2
%elif %1 == 2
        mov     [es:di], ax
        add     di, 2
%endif
        mov     bx, ax

        xor     ax, ax
        lodsb
        mov     [rwc_sb_left], al
        inc     si

        mov     ax, [rwc_target_cnt]
        sub     ax, 2
        mov     [rwc_rem_samples], ax

%%sb_loop:
        cmp     byte [rwc_sb_left], 0
        je      %%ch_done
        dec     byte [rwc_sb_left]
        lodsb
        mov     ah, al
        and     al, 0Fh
        mov     [rwc_cur_sh], al
        mov     al, ah
        shr     al, 1
        shr     al, 1
        shr     al, 1
        shr     al, 1
        and     al, 03h
        mov     [rwc_cur_sm], al
        mov     al, ah
        rol     al, 1
        rol     al, 1
        and     al, 03h
        mov     cx, 32
        cmp     word [rwc_rem_samples], 32
        jnb     short %%cnt_ok
        mov     cx, [rwc_rem_samples]
%%cnt_ok:
        mov     [rwc_sb_cnt], cl
        sub     [rwc_rem_samples], cx
        cmp     al, 1
        je      %%mode_2bit
        cmp     al, 2
        je      %%mode_3bit
        cmp     al, 3
        je      %%mode_4bit

        cmp     byte [rwc_cur_sh], 15
        jne     short %%mode_1bit
%%loop_0bit:
        PREDICT_V2_S16
        mov     ax, bp
        EMIT_SAMPLE_16 %1
        dec     byte [rwc_sb_cnt]
        jnz     %%loop_0bit
        jmp     %%sb_loop

%%mode_1bit:
        mov     word [rwc_tmp_ptr], si
        add     si, 4
        mov     byte [rwc_bit_idx], 0
%%loop_1bit:
        push    si
        mov     si, [rwc_tmp_ptr]
        mov     al, [rwc_bit_idx]
        mov     cl, al
        shr     al, 1
        shr     al, 1
        shr     al, 1
        xor     ah, ah
        add     si, ax
        mov     al, [si]
        pop     si
        and     cl, 07h
        shl     al, cl
        and     al, 80h
        mov     al, 1
        jnz     short %%b1_pos
        mov     al, -1
%%b1_pos:
        push    ax
        PREDICT_V2_S16
        pop     ax
        APPLY_ERR_V2_S16
        EMIT_SAMPLE_16 %1
        inc     byte [rwc_bit_idx]
        dec     byte [rwc_sb_cnt]
        jnz     %%loop_1bit
        jmp     %%sb_loop

%%mode_2bit:
        mov     word [rwc_tmp_ptr], si
        add     si, 8
        mov     byte [rwc_bit_idx], 0
%%loop_2bit:
        push    si
        mov     si, [rwc_tmp_ptr]
        mov     al, [rwc_bit_idx]
        mov     cl, al
        shr     al, 1
        shr     al, 1
        xor     ah, ah
        add     si, ax
        mov     al, [si]
        pop     si
        and     cl, 03h
        shl     cl, 1
        shl     al, cl
        sar     al, 1
        sar     al, 1
        sar     al, 1
        sar     al, 1
        sar     al, 1
        sar     al, 1
        push    ax
        PREDICT_V2_S16
        pop     ax
        APPLY_ERR_V2_S16
        EMIT_SAMPLE_16 %1
        inc     byte [rwc_bit_idx]
        dec     byte [rwc_sb_cnt]
        jnz     %%loop_2bit
        jmp     %%sb_loop

%%mode_3bit:
        mov     word [rwc_tmp_ptr], si
        add     si, 12
%%grp3_loop:
        push    si
        mov     si, [rwc_tmp_ptr]
        mov     dh, [si]
        mov     dl, [si + 1]
        mov     al, [si + 2]
        mov     [rwc_v24_lo], al
        add     word [rwc_tmp_ptr], 3
        pop     si
        mov     ch, 8
        cmp     byte [rwc_sb_cnt], 8
        jnb     short %%g3_cnt_ok
        mov     ch, [rwc_sb_cnt]
%%g3_cnt_ok:
        sub     [rwc_sb_cnt], ch
%%s3_loop:
        mov     al, dh
        sar     al, 1
        sar     al, 1
        sar     al, 1
        sar     al, 1
        sar     al, 1
        mov     cl, 3
%%sh24:
        shl     byte [rwc_v24_lo], 1
        rcl     dl, 1
        rcl     dh, 1
        dec     cl
        jnz     short %%sh24
        push    dx
        push    cx
        push    ax
        PREDICT_V2_S16
        pop     ax
        APPLY_ERR_V2_S16
        EMIT_SAMPLE_16 %1
        pop     cx
        pop     dx
        dec     ch
        jnz     %%s3_loop
        cmp     byte [rwc_sb_cnt], 0
        jnz     %%grp3_loop
        jmp     %%sb_loop

%%mode_4bit:
        mov     word [rwc_tmp_ptr], si
        add     si, 16
        mov     byte [rwc_bit_idx], 0
%%loop_4bit:
        push    si
        mov     si, [rwc_tmp_ptr]
        mov     al, [rwc_bit_idx]
        mov     cl, al
        shr     al, 1
        xor     ah, ah
        add     si, ax
        mov     al, [si]
        pop     si
        test    cl, 01h
        jz      short %%n4_hi
        shl     al, 1
        shl     al, 1
        shl     al, 1
        shl     al, 1
%%n4_hi:
        sar     al, 1
        sar     al, 1
        sar     al, 1
        sar     al, 1
        push    ax
        PREDICT_V2_S16
        pop     ax
        APPLY_ERR_V2_S16
        EMIT_SAMPLE_16 %1
        inc     byte [rwc_bit_idx]
        dec     byte [rwc_sb_cnt]
        jnz     %%loop_4bit
        jmp     %%sb_loop
%%ch_done:
        retn
%endmacro

rwc_decode_mid_16:
        DECODE_CHANNEL_BODY_16 0
rwc_decode_side_sub_16:
        mov     di, rwc_side_buf
        mov     word [rwc_target_cnt], 256
        DECODE_CHANNEL_BODY_16 1
rwc_decode_side_sub_16_8b:
        mov     di, rwc_side_buf
        mov     word [rwc_target_cnt], 512
        DECODE_CHANNEL_BODY_16 1
rwc_decode_mono_16:
        DECODE_CHANNEL_BODY_16 2

%macro MERGE_ONE_LR_16 1
        mov     ax, %1
        sar     ax, 1
        mov     bp, [es:di]
        push    ax
        add     ax, bp
        jno     short %%l_ok
        mov     ax, 7FFFh
        js      short %%l_ok
        mov     ax, 8000h
%%l_ok:
        mov     [es:di], ax
        pop     ax
        sub     bp, ax
        jno     short %%r_ok
        mov     bp, 7FFFh
        js      short %%r_ok
        mov     bp, 8000h
%%r_ok:
        mov     [es:di + 2], bp
        add     di, 4
%endmacro

rwc_merge_side_4to1_16:
        mov     si, rwc_side_buf
.m4_loop:
        lodsw
        mov     bx, ax
        cmp     word [rwc_rem_samples], 1
        je      short .last_s
        mov     dx, [si]
        jmp     short .interp
.last_s:
        mov     dx, bx
.interp:
        mov     cx, bx
        and     cx, dx
        mov     ax, bx
        xor     ax, dx
        sar     ax, 1
        add     cx, ax                  ; CX = s2
        mov     dx, bx
        and     dx, cx
        mov     ax, bx
        xor     ax, cx
        sar     ax, 1
        add     dx, ax                  ; DX = s1
        push    cx
        push    dx
        MERGE_ONE_LR_16 bx
        pop     dx
        MERGE_ONE_LR_16 dx
        pop     cx
        push    cx
        MERGE_ONE_LR_16 cx
        pop     cx
        mov     dx, bx
        cmp     word [rwc_rem_samples], 1
        je      short .s4_eq
        mov     dx, [si]
.s4_eq:
        mov     bx, cx
        and     bx, dx
        mov     ax, cx
        xor     ax, dx
        sar     ax, 1
        add     bx, ax                  ; BX = s3
        MERGE_ONE_LR_16 bx
        dec     word [rwc_rem_samples]
        jnz     .m4_loop
        retn
