; ****************************************************************************
; rwcdec16.asm - Pure 16-bit (8086/80286/80386+) Decoder for RWC v0.2 Format
; ----------------------------------------------------------------------------
; Zero 32-bit registers, zero MUL/DIV/FPU instructions.
; Decodes 1 RWC v0.2 chunk into 4,096 bytes (1024 stereo or 2048 mono 16-bit
; PCM samples) directly at ES:DI.
;
; Concept & Architecture : Erdogan Tan
; Algorithm & Code       : Google Gemini (Google AI)
; Date                   : December 19, 2026
; License                : Free / Public Domain
; ****************************************************************************

; 19/12/2026

; ----------------------------------------------------------------------------
; getRWCParameters: Parses 32-byte RWC v0.2 header in WAVFILEHEADERbuff
; ----------------------------------------------------------------------------
getRWCParameters:
        mov     byte [is_rwc], 1

        ; SeekTableEntries @ 0x14 (u16), SeekStepChunks @ 0x16 (u16)
        ; WAVE_AudioFormat (+20) yazilmadan ONCE okunmalidir!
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
        mov     [WAVE_NumChannels], ax          ; Native Mono (1) or Stereo (2) for SB16!
        mov     al, [WAVFILEHEADERbuff + 5]     ; BitsPerSample (16)
        mov     [WAVE_BitsPerSample], ax
        mov     ax, [WAVFILEHEADERbuff + 6]     ; SampleRate
        mov     [WAVE_SampleRate], ax

        ; BlockAlign = Channels * 2 (2 for Mono, 4 for Stereo)
        mov     ax, [WAVE_NumChannels]
        shl     ax, 1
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
; Reads 1 RWC v0.2 chunk from [filehandle] and writes 4,096 bytes of 16-bit
; PCM samples directly to ES:DI (Pure 8086/286 registers).
; ----------------------------------------------------------------------------
rwc_decode_to_es_di:
        push    bp
        push    bx
        push    cx
        push    dx
        push    si
        push    di
        mov     [rwc_out_off], di

        ; 1. Read 8-byte aligned RWC Chunk Header:
        ;    0x00: PayloadLen (u16), 0x02: MidPayloadLen (u16),
        ;    0x04: PrevPayloadLen (u16), 0x06: Reserved (u8), 0x07: Profile (u8)
        mov     bx, [filehandle]
        mov     dx, rwc_io_buf
        mov     cx, 8
        mov     ah, 3Fh
        int     21h
        jc      short .rwc_eof
        cmp     ax, 8
        jb      short .rwc_eof

        mov     cx, [rwc_io_buf]        ; PayloadLen @ 0x00
        mov     ax, [rwc_io_buf + 2]    ; MidPayloadLen @ 0x02 (aligned!)
        mov     [rwc_enc_m_len], ax
        mov     ax, [rwc_io_buf + 4]    ; PrevPayloadLen @ 0x04 (aligned!)
        mov     [rwc_prev_plen], ax

        mov     ax, 1200                ; Max v0.2 chunk payload < 1200 bytes
        cmp     ax, cx
        jb      short .rwc_eof

        ; 2. Read compressed payload into rwc_io_buf + 8
        mov     dx, rwc_io_buf + 8
        mov     ah, 3Fh
        int     21h
        jc      short .rwc_eof
        cmp     ax, cx
        jb      short .rwc_eof

        cmp     byte [rwc_src_channels], 1
        je      short .decode_mono

        ; 3A. Stereo: Decode Mid channel (1024 samples) -> Left slots at ES:[DI]
        mov     si, rwc_io_buf + 8
        mov     di, [rwc_out_off]
        mov     word [rwc_target_cnt], 1024
        call    rwc_decode_mid_16

        ; 4A. Stereo: Decode 4:1 Side channel (256 samples) -> rwc_side_buf (512 bytes)
        mov     si, rwc_io_buf + 8
        add     si, [rwc_enc_m_len]
        call    rwc_decode_side_sub_16

        ; 5A. Interpolate 256 Side samples -> 1024 & merge (L, R) in-place at ES:[DI]
        mov     di, [rwc_out_off]
        call    rwc_merge_side_4to1_16
        jmp     short .rwc_ok

.decode_mono:
        ; 3B. Mono: Decode 2048 samples -> contiguous 16-bit PCM at ES:[DI] (4096 bytes)
        mov     si, rwc_io_buf + 8
        mov     di, [rwc_out_off]
        mov     word [rwc_target_cnt], 2048
        call    rwc_decode_mono_16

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
; Input : BX = prev1 (signed -32768..+32767), BP = prev2 (signed)
; Output: BP = clamped signed prediction (-32768..+32767)
; ----------------------------------------------------------------------------
%macro PREDICT_V2_S16 0
        mov     al, [rwc_cur_sm]
        or      al, al
        jnz     short %%not_sm0
        mov     bp, bx                  ; sm 0: pred = prev1
        jmp     short %%p_done
%%not_sm0:
        ; Compute diff = prev1 - prev2 safely without 16-bit overflow
        ; When prev1 and prev2 have opposite signs, diff can reach +/-65535
        mov     ax, bx
        sub     ax, bp                  ; AX = low 16 bits of (prev1 - prev2)
        jno     short %%diff_no_ovf
        ; Overflow occurred: shift right by 1 with carry-in from opposite sign!
        ; If OF=1 and SF=1 (wrapped positive->negative, true diff > +32767), CF=0 -> RCR gives +16384..+32767
        ; If OF=1 and SF=0 (wrapped negative->positive, true diff < -32768), CF=1 -> RCR gives -32768..-16385
        js      short %%ovf_pos
        stc
        jmp     short %%ovf_rcr
%%ovf_pos:
        clc
%%ovf_rcr:
        rcr     ax, 1                   ; AX = (prev1 - prev2) >> 1 (exact!)
        cmp     byte [rwc_cur_sm], 2
        je      short %%add_slope       ; sm 2 already is diff >> 1!
        ja      short %%ovf_sm3
        sar     ax, 1                   ; sm 1: (diff >> 1) >> 1 = diff >> 2
        jmp     short %%add_slope
%%ovf_sm3:
        mov     cx, ax                  ; sm 3: (diff >> 1) + (diff >> 2)
        sar     cx, 1
        add     ax, cx
        jmp     short %%add_slope

%%diff_no_ovf:
        cmp     byte [rwc_cur_sm], 2
        je      short %%sm2
        ja      short %%sm3
        sar     ax, 1                   ; sm 1: diff >> 2
        sar     ax, 1
        jmp     short %%add_slope
%%sm2:
        sar     ax, 1                   ; sm 2: diff >> 1
        jmp     short %%add_slope
%%sm3:
        mov     cx, ax                  ; sm 3: diff - (diff >> 2)
        sar     cx, 1
        sar     cx, 1
        sub     ax, cx

%%add_slope:
        add     ax, bx                  ; pred = prev1 + slope
        jno     short %%p_set
        mov     ax, 7FFFh               ; Saturate +32767
        js      short %%p_set
        mov     ax, 8000h               ; Saturate -32768
%%p_set:
        mov     bp, ax
%%p_done:
%endmacro

; ----------------------------------------------------------------------------
; Macro: Apply Signed Error (AL) to Signed Prediction (BP) with [rwc_cur_sh]
; Output: AX = saturated signed sample (-32768..+32767)
; ----------------------------------------------------------------------------
%macro APPLY_ERR_V2_S16 0
        cbw                             ; AX = signed q (-8..+7)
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
        add     ax, bp                  ; pred + (q << sh)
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

; ----------------------------------------------------------------------------
; Macro: Output one decoded signed sample (AX) to destination mode
; Mode 0: ES:[DI] (stride 4, Stereo Mid slot)
; Mode 1: [DI] (stride 2, DS:rwc_side_buf)
; Mode 2: ES:[DI] (stride 2, Native Mono PCM)
; ----------------------------------------------------------------------------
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

; ----------------------------------------------------------------------------
; Macro: Core v0.2 Channel Decoder Loop (Instantiated for Mid, Side, Mono)
; ----------------------------------------------------------------------------
%macro DECODE_CHANNEL_BODY_16 1
        lodsw                           ; s0 (signed)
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
        mov     bp, ax                  ; BP = prev2 (signed)

        lodsw                           ; s1 (signed)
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
        mov     bx, ax                  ; BX = prev1 (signed)

        xor     ax, ax
        lodsb                           ; sb_count
        mov     [rwc_sb_left], al
        inc     si                      ; skip reserved byte

        mov     ax, [rwc_target_cnt]
        sub     ax, 2
        mov     [rwc_rem_samples], ax

%%sb_loop:
        cmp     byte [rwc_sb_left], 0
        je      %%ch_done
        dec     byte [rwc_sb_left]
        lodsb                           ; ctrl = [bmode:2][sm:2][sh:4]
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
        and     al, 03h                 ; AL = bmode (0..3)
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

        ; --- Mode 0: Either 0-bit (sh == 15) or 1-bit (4 bytes) ---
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
rwc_decode_mono_16:
        DECODE_CHANNEL_BODY_16 2

; 18/12/2026

; ----------------------------------------------------------------------------
; rwc_merge_side_4to1_16:
; Interpolates 256 Side samples in [rwc_side_buf] -> 1024 samples and merges
; with Mid samples at ES:[DI] in-place.
; ----------------------------------------------------------------------------

%macro MERGE_ONE_LR_16 1
        ; %1 = register holding signed Side sample (AX, BX, CX, or DX)
        mov     ax, %1
        sar     ax, 1                   ; hs = S >> 1
        mov     bp, [es:di]             ; BP = signed M
        push    ax
        add     ax, bp
        jno     short %%l_ok
        mov     ax, 7FFFh               ; Positive overflow (SF=1) -> +32767
        js      short %%l_ok
        mov     ax, 8000h               ; Negative overflow (SF=0) -> -32768
%%l_ok:
        mov     [es:di], ax
        pop     ax
        sub     bp, ax
        jno     short %%r_ok
        mov     bp, 7FFFh               ; Positive overflow (SF=1) -> +32767
        js      short %%r_ok
        mov     bp, 8000h               ; Negative overflow (SF=0) -> -32768
%%r_ok:
        mov     [es:di + 2], bp
        add     di, 4
%endmacro

rwc_merge_side_4to1_16:
        mov     si, rwc_side_buf
        mov     word [rwc_rem_samples], 256
.m4_loop:
        lodsw
        mov     bx, ax                  ; BX = s0
        cmp     word [rwc_rem_samples], 1
        je      short .last_s
        mov     dx, [si]                ; DX = s4
        jmp     short .interp
.last_s:
        mov     dx, bx                  ; s4 = s0 at boundary
.interp:
        ; s2 = (s0 + s4) >> 1 (32-bit safe via sign extension to avoid overflow)
        mov     ax, bx
        cwd
        mov     cx, dx
        mov     ax, [si - 2]
        cmp     word [rwc_rem_samples], 1
        jne     short .has_next
        mov     dx, ax
        jmp     short .calc_s2
.has_next:
        mov     dx, [si]
.calc_s2:
        ; Exact signed average without 16-bit overflow: (a & b) + ((a ^ b) >> 1)
        mov     cx, bx
        and     cx, dx
        mov     ax, bx
        xor     ax, dx
        sar     ax, 1
        add     cx, ax                  ; CX = s2 = (s0 + s4) >> 1
        ; s1 = (s0 + s2) >> 1
        mov     dx, bx
        and     dx, cx
        mov     ax, bx
        xor     ax, cx
        sar     ax, 1
        add     dx, ax                  ; DX = s1
        push    cx                      ; Save s2
        push    dx                      ; Save s1
        MERGE_ONE_LR_16 bx              ; Step 0: s0
        pop     dx
        MERGE_ONE_LR_16 dx              ; Step 1: s1
        pop     cx
        push    cx
        MERGE_ONE_LR_16 cx              ; Step 2: s2
        pop     cx
        ; s3 = (s2 + s4) >> 1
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
        MERGE_ONE_LR_16 bx              ; Step 3: s3
        dec     word [rwc_rem_samples]
        jnz     .m4_loop
        retn

