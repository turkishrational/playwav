; ****************************************************************************
; rwcdec16.asm - Pure 16-bit (8086/80286/80386+) Decoder for RWC v0.2 Format
; ----------------------------------------------------------------------------
; Zero 32-bit registers, zero MUL/DIV/FPU instructions.
; Decodes 1 RWC v0.2 chunk into 4,096 bytes (1024 stereo or 2048 mono 16-bit
; PCM samples) directly at ES:DI.
;
; Concept & Architecture : Erdogan Tan
; Algorithm & Code       : Google Gemini (Google AI)
; Date                   : December 18, 2026
; License                : Free / Public Domain
; ****************************************************************************

; ----------------------------------------------------------------------------
; getRWCParameters: Parses 32-byte RWC v0.2 header in WAVFILEHEADERbuff
; ----------------------------------------------------------------------------
getRWCParameters:
        mov     byte [is_rwc], 1
        mov     word [WAVE_AudioFormat], 1

        xor     ax, ax
        mov     al, [WAVFILEHEADERbuff + 4]     ; Channels (1 = Mono, 2 = Stereo)
        mov     [rwc_src_channels], al
        mov     word [WAVE_NumChannels], 2      ; Always output Stereo to DAC
        mov     al, [WAVFILEHEADERbuff + 5]     ; BitsPerSample (16)
        mov     [WAVE_BitsPerSample], ax
        mov     ax, [WAVFILEHEADERbuff + 6]     ; SampleRate
        mov     [WAVE_SampleRate], ax
        mov     word [WAVE_BlockAlign], 4       ; 16-bit Stereo = 4 bytes/sample

        ; OrigDataBytes (if Mono source, double output size for Stereo expansion)
        mov     ax, [WAVFILEHEADERbuff + 16]
        mov     dx, [WAVFILEHEADERbuff + 18]
        cmp     byte [rwc_src_channels], 1
        jne     short .set_orig_sz
        shl     ax, 1
        rcl     dx, 1
.set_orig_sz:
        mov     [DATA_SubchunkSize], ax
        mov     [DATA_SubchunkSize + 2], dx

        ; Seek file pointer to byte 32
        mov     bx, [filehandle]
        xor     cx, cx
        mov     dx, 32
        mov     ax, 4200h
        int     21h
        clc
        retn

; ----------------------------------------------------------------------------
; rwc_decode_to_es_di:
; Reads 1 RWC v0.2 chunk from [filehandle] and writes 4,096 bytes of 16-bit
; Stereo PCM samples directly to ES:DI (Pure 8086/286 registers).
; ----------------------------------------------------------------------------
rwc_decode_to_es_di:
        push    bp
        push    bx
        push    cx
        push    dx
        push    si
        push    di
        mov     [rwc_out_off], di

        ; 1. Read 8-byte RWC Chunk Header
        mov     bx, [filehandle]
        mov     dx, rwc_io_buf
        mov     cx, 8
        mov     ah, 3Fh
        int     21h
        jc      short .rwc_eof
        cmp     ax, 8
        jb      short .rwc_eof

        mov     cx, [rwc_io_buf]        ; PayloadLen
        mov     ax, [rwc_io_buf + 3]    ; EncMLen
        mov     [rwc_enc_m_len], ax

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
        ; 3B. Mono: Decode 2048 samples -> duplicate to (L, R) at ES:[DI] (8192 bytes)
        mov     si, rwc_io_buf + 8
        mov     di, [rwc_out_off]
        mov     word [rwc_target_cnt], 2048
        call    rwc_decode_mono_stereo_16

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
; Macro: Pure 16-bit Unsigned (0..65535) 4-Mode Adaptive Slope Prediction
; Input : BX = prev1 (0..65535), BP = prev2 (0..65535), [rwc_cur_sm] = 0..3
; Output: BP = clamped prediction (0..65535)
; ----------------------------------------------------------------------------
%macro PREDICT_V2_U16 0
        mov     al, [rwc_cur_sm]
        or      al, al
        jnz     short %%not_sm0
        mov     bp, bx                  ; slope_mode 0: pred = prev1
        jmp     %%p_done
%%not_sm0:
        mov     ax, bx
        sub     ax, bp                  ; unsigned diff (CF=1 if prev1 < prev2)
        jb      short %%p_neg

        ; Positive slope (diff >= 0)
        cmp     byte [rwc_cur_sm], 2
        je      short %%pos_sm2
        ja      short %%pos_sm3
        shr     ax, 1                   ; slope_mode 1: diff >> 2
        shr     ax, 1
        jmp     short %%pos_add
%%pos_sm2:
        shr     ax, 1                   ; slope_mode 2: diff >> 1
        jmp     short %%pos_add
%%pos_sm3:
        mov     cx, ax                  ; slope_mode 3: diff - (diff >> 2)
        shr     cx, 1
        shr     cx, 1
        sub     ax, cx
%%pos_add:
        add     ax, bx
        jnc     short %%p_set
        mov     ax, 0FFFFh
        jmp     short %%p_set

%%p_neg:
        ; Negative slope (diff < 0): floor division toward -inf
        neg     ax                      ; |diff|
        cmp     byte [rwc_cur_sm], 2
        je      short %%neg_sm2
        ja      short %%neg_sm3
        add     ax, 3                   ; ceil(|diff| / 4)
        shr     ax, 1
        shr     ax, 1
        jmp     short %%neg_sub
%%neg_sm2:
        inc     ax                      ; ceil(|diff| / 2)
        shr     ax, 1
        jmp     short %%neg_sub
%%neg_sm3:
        mov     cx, ax                  ; |diff| - (|diff| >> 2) == floor(3*diff/4)
        shr     cx, 1
        shr     cx, 1
        sub     ax, cx
%%neg_sub:
        mov     cx, bx
        sub     cx, ax
        jnc     short %%neg_ok
        xor     cx, cx
%%neg_ok:
        mov     ax, cx
%%p_set:
        mov     bp, ax
%%p_done:
%endmacro

; ----------------------------------------------------------------------------
; Macro: Apply Signed Error (AL) to Unsigned Prediction (BP) with [rwc_cur_sh]
; Output: AX = clamped sample in unsigned 0..65535 format
; ----------------------------------------------------------------------------
%macro APPLY_ERR_V2_U16 0
        cbw
        mov     cl, [rwc_cur_sh]
        or      ax, ax
        js      short %%ae_neg
        or      cl, cl
        jz      short %%ae_pos_add
%%ae_pos_shl:
        shl     ax, 1
        jc      short %%ae_max
        dec     cl
        jnz     short %%ae_pos_shl
%%ae_pos_add:
        add     ax, bp
        jnc     short %%ae_done
%%ae_max:
        mov     ax, 0FFFFh
        jmp     short %%ae_done
%%ae_neg:
        neg     ax
        or      cl, cl
        jz      short %%ae_neg_sub
%%ae_neg_shl:
        shl     ax, 1
        jc      short %%ae_min
        dec     cl
        jnz     short %%ae_neg_shl
%%ae_neg_sub:
        mov     cx, bp
        sub     cx, ax
        jnc     short %%ae_neg_ok
%%ae_min:
        xor     cx, cx
%%ae_neg_ok:
        mov     ax, cx
%%ae_done:
%endmacro

; ----------------------------------------------------------------------------
; Macro: Output one decoded unsigned sample (AX) to destination mode
; Mode 0: ES:[DI] (stride 4, Mid slot), Mode 1: [DI] (stride 2, rwc_side_buf),
; Mode 2: ES:[DI] & ES:[DI+2] (stride 4, Mono->Stereo)
; ----------------------------------------------------------------------------
%macro EMIT_SAMPLE_16 1
        mov     bp, bx
        mov     bx, ax
        sub     ah, 80h                 ; Convert back to signed -32768..+32767
%if %1 == 0
        mov     [es:di], ax
        add     di, 4
%elif %1 == 1
        mov     [di], ax
        add     di, 2
%elif %1 == 2
        mov     [es:di], ax
        mov     [es:di + 2], ax
        add     di, 4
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
        mov     [es:di + 2], ax
        add     di, 4
%endif
        add     ah, 80h
        mov     bp, ax                  ; BP = prev2 (unsigned)

        lodsw                           ; s1 (signed)
%if %1 == 0
        mov     [es:di], ax
        add     di, 4
%elif %1 == 1
        mov     [di], ax
        add     di, 2
%elif %1 == 2
        mov     [es:di], ax
        mov     [es:di + 2], ax
        add     di, 4
%endif
        add     ah, 80h
        mov     bx, ax                  ; BX = prev1 (unsigned)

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
        PREDICT_V2_U16
        mov     ax, bp
        EMIT_SAMPLE_16 %1
        dec     byte [rwc_sb_cnt]
        jnz     %%loop_0bit
        jmp     %%sb_loop
%%mode_1bit:
        mov     word [rwc_tmp_ptr], si
        add     si, 4                   ; Advance SI past 4 packed 1-bit bytes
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
        PREDICT_V2_U16
        pop     ax
        APPLY_ERR_V2_U16
        EMIT_SAMPLE_16 %1
        inc     byte [rwc_bit_idx]
        dec     byte [rwc_sb_cnt]
        jnz     %%loop_1bit
        jmp     %%sb_loop
%%mode_2bit:
        mov     word [rwc_tmp_ptr], si
        add     si, 8                   ; Advance SI past 8 packed 2-bit bytes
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
        sar     al, 1                   ; Sign-extended 2-bit (-2..+1)
        push    ax
        PREDICT_V2_U16
        pop     ax
        APPLY_ERR_V2_U16
        EMIT_SAMPLE_16 %1
        inc     byte [rwc_bit_idx]
        dec     byte [rwc_sb_cnt]
        jnz     %%loop_2bit
        jmp     %%sb_loop
%%mode_3bit:
        ; 12 bytes = 4 groups of 3 bytes (8 samples per 24-bit group)
        mov     word [rwc_tmp_ptr], si
        add     si, 12
%%grp3_loop:
        push    si
        mov     si, [rwc_tmp_ptr]
        mov     dh, [si]                ; byte0 (bits 23..16)
        mov     dl, [si + 1]            ; byte1 (bits 15..8)
        mov     al, [si + 2]            ; byte2 (bits 7..0)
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
        sar     al, 1                   ; Top 3 bits sign-extended (-4..+3)
; Shift 24-bit register (DH:DL:[rwc_v24_lo]) left by 3 bits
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
        PREDICT_V2_U16
        pop     ax
        APPLY_ERR_V2_U16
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
        add     si, 16                  ; Advance SI past 16 packed 4-bit bytes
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
        sar     al, 1                   ; Sign-extended 4-bit (-8..+7)
        push    ax
        PREDICT_V2_U16
        pop     ax
        APPLY_ERR_V2_U16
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
        rwc_decode_mono_stereo_16:
        DECODE_CHANNEL_BODY_16 2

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
        mov     ax, 7FFFh
        jns     short %%l_ok
        mov     ax, 8000h
%%l_ok:
        mov     [es:di], ax
        pop     ax
        sub     bp, ax
        jno     short %%r_ok
        mov     bp, 7FFFh
        jns     short %%r_ok
        mov     bp, 8000h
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

