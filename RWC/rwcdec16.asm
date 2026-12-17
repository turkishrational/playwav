; ****************************************************************************
; rwcdec16.asm - Pure 16-bit (8086/80286/80386+) Decoder for RWC v0.1 Format
; ----------------------------------------------------------------------------
; Zero 32-bit registers, zero MUL/DIV/FPU instructions.
; Uses hardware Overflow Flag (JO) for instant 16-bit signed saturation.
;
; Concept & Architecture : Erdogan Tan
; Algorithm & Code       : Google Gemini (Google AI)
; Date                   : December 16, 2026
; License                : Free / Public Domain
; ****************************************************************************
; Last Update: 17/12/2026

; rwc_dec.asm (ac97, pci, rcwplay.asm) - 17/12/2026 -
; rwcdec16.asm (sb16, isa, rcwplay2.asm)

; ----------------------------------------------------------------------------
; getRWCParameters: Parses 32-byte RWC v0.1 header in WAVFILEHEADERbuff
; ----------------------------------------------------------------------------
getRWCParameters:
        mov     byte [is_rwc], 1
        mov     word [WAVE_AudioFormat], 1

        xor     ax, ax
        mov     al, [WAVFILEHEADERbuff + 4]     ; Channels (2 = Stereo)
        mov     [WAVE_NumChannels], ax
        mov     al, [WAVFILEHEADERbuff + 5]     ; BitsPerSample (16)
        mov     [WAVE_BitsPerSample], ax
        mov     ax, [WAVFILEHEADERbuff + 6]     ; SampleRate (44100, 22050, etc.)
        mov     [WAVE_SampleRate], ax
        mov     word [WAVE_BlockAlign], 4       ; 16-bit Stereo = 4 bytes/sample

        ; Copy 32-bit OrigDataBytes using 16-bit registers
        mov     ax, [WAVFILEHEADERbuff + 16]
        mov     [DATA_SubchunkSize], ax
        mov     ax, [WAVFILEHEADERbuff + 18]
        mov     [DATA_SubchunkSize + 2], ax

        ; Seek file pointer to byte 32 (start of first RWC chunk)
        mov     bx, [filehandle]
        xor     cx, cx
        mov     dx, 32
        mov     ax, 4200h
        int     21h
        clc
        retn

; ----------------------------------------------------------------------------
; rwc_decode_to_es_di:
; Reads 1 RWC chunk from [filehandle] and writes 16,384 bytes of 16-bit Stereo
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

        mov     ax, 4600
        cmp     ax, cx
        jb      short .rwc_eof

        ; 2. Read compressed payload into rwc_io_buf + 8
        mov     dx, rwc_io_buf + 8
        mov     ah, 3Fh
        int     21h
        jc      short .rwc_eof
        cmp     ax, cx
        jb      short .rwc_eof

        ; 3. Decode Mid channel -> Left slots at ES:[rwc_out_off]
        mov     si, rwc_io_buf + 8
        mov     di, [rwc_out_off]
        call    rwc_decode_mid_16

        ; 4. Decode Side channel & merge (L, R) -> ES:[rwc_out_off]
        mov     si, rwc_io_buf + 8
        add     si, [rwc_enc_m_len]
        mov     di, [rwc_out_off]
        call    rwc_decode_side_merge_16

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
; Macro: Pure 16-bit Unsigned (0..65535) Slope Prediction
; Input : BX = prev1 (0..65535), BP = prev2 (0..65535)
; Output: BP = clamped prediction (0..65535)
; ----------------------------------------------------------------------------
%macro PREDICT_U16 0
        mov     ax, bx
        sub     ax, bp                  ; unsigned diff (CF=1 if prev1 < prev2)
        jb      short %%p_neg
        shr     ax, 1                   ; positive slope / 2
        add     ax, bx
        jnc     short %%p_done
        mov     ax, 0FFFFh              ; clamp to max (65535)
        jmp     short %%p_done
%%p_neg:
        neg     ax                      ; |prev1 - prev2|
        inc     ax                      ; floor rounding toward -inf
        shr     ax, 1
        mov     cx, bx
        sub     cx, ax
        jnc     short %%p_neg_ok
        xor     cx, cx                  ; clamp to min (0)
%%p_neg_ok:
        mov     ax, cx
%%p_done:
        mov     bp, ax
%endmacro

; ----------------------------------------------------------------------------
; Macro: Apply Signed 4-bit Error (AL) to Unsigned Prediction (BP) with JC
; Output: AX = clamped sample in unsigned 0..65535 format
; ----------------------------------------------------------------------------
%macro APPLY_ERR_U16 0
        cbw                             ; AX = -8..+7
        mov     cl, [rwc_cur_shift]
        or      ax, ax
        js      short %%ae_neg
        ; Positive error: shift left and add with JC clamp to 65535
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
        ; Negative error: negate to magnitude, shift left, subtract with JC clamp to 0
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
; rwc_decode_mid_16 (Pure 16-bit 8086/286)
; ----------------------------------------------------------------------------
rwc_decode_mid_16:
        lodsw                           ; s0 (signed)
        mov     [es:di], ax
        add     ah, 80h                 ; convert to 0..65535
        mov     bp, ax                  ; BP = prev2 (unsigned)

        lodsw                           ; s1 (signed)
        mov     [es:di + 4], ax
        add     ah, 80h                 ; convert to 0..65535
        mov     bx, ax                  ; BX = prev1 (unsigned)

        xor     ax, ax
        lodsb                           ; shift_bytes_len (offset 4 -> SI = offset 5)
        inc     si                      ; skip reserved byte -> SI = offset 6!
        mov     [rwc_shift_ptr], si     ; packed_shifts starts at exact offset 6!
        add     si, ax                  ; packed_nibbles starts at exact offset 70!

        add     di, 8
        mov     word [rwc_rem_samples], 4094
        mov     byte [rwc_shift_hi], 1

.sb_loop:
        push    bx
        mov     bx, [rwc_shift_ptr]
        mov     al, [bx]
        cmp     byte [rwc_shift_hi], 1
        jne     short .lo_sh
        shr     al, 1
        shr     al, 1
        shr     al, 1
        shr     al, 1
        mov     byte [rwc_shift_hi], 0
        jmp     short .sh_ok
.lo_sh:
        and     al, 0Fh
        inc     word [rwc_shift_ptr]
        mov     byte [rwc_shift_hi], 1
.sh_ok:
        mov     [rwc_cur_shift], al
        pop     bx

        mov     al, 32
        cmp     word [rwc_rem_samples], 32
        jnb     short .set_cnt
        mov     al, [rwc_rem_samples]
.set_cnt:
        mov     [rwc_sb_cnt], al

.smp_loop:
        ; Sample 1 (High Nibble)
        PREDICT_U16
        lodsb
        mov     [rwc_cur_byte], al
        sar     al, 1
        sar     al, 1
        sar     al, 1
        sar     al, 1
        APPLY_ERR_U16
        mov     bp, bx                  ; prev2 = prev1 (unsigned)
        mov     bx, ax                  ; prev1 = rec1 (unsigned)
        sub     ah, 80h                 ; back to signed -32768..+32767
        mov     [es:di], ax
        add     di, 4

        dec     byte [rwc_sb_cnt]
        jz      .sb_done

        ; Sample 2 (Low Nibble)
        PREDICT_U16
        mov     al, [rwc_cur_byte]
        shl     al, 1
        shl     al, 1
        shl     al, 1
        shl     al, 1
        sar     al, 1
        sar     al, 1
        sar     al, 1
        sar     al, 1
        APPLY_ERR_U16
        mov     bp, bx
        mov     bx, ax
        sub     ah, 80h
        mov     [es:di], ax
        add     di, 4

        dec     byte [rwc_sb_cnt]
        jnz     .smp_loop

.sb_done:
        sub     word [rwc_rem_samples], 32
        jg      .sb_loop
        retn

; ----------------------------------------------------------------------------
; Macro: Pure 16-bit Unsigned Mid/Side -> Signed Left/Right Merge
; Input : AX = S (signed), ES:[DI] = M (signed)
; Output: ES:[DI] = Left (signed), ES:[DI+2] = Right (signed), DI += 4
; ----------------------------------------------------------------------------
%macro MERGE_LR_U16 0
        mov     cx, [es:di]             ; CX = M (signed)
        add     ch, 80h                 ; CX = M (unsigned 0..65535)
        sar     ax, 1                   ; AX = S >> 1 (-16384..+16383)
        js      short %%m_s_neg

        ; S >= 0: Left = clamp(M + |S/2|), Right = clamp(M - |S/2|)
        mov     [rwc_tmp_s], ax
        mov     ax, cx
        add     ax, [rwc_tmp_s]
        jnc     short %%ml1
        mov     ax, 0FFFFh
%%ml1:
        sub     ah, 80h
        mov     [es:di], ax

        mov     ax, cx
        sub     ax, [rwc_tmp_s]
        jnc     short %%mr1
        xor     ax, ax
%%mr1:
        sub     ah, 80h
        mov     [es:di + 2], ax
        jmp     short %%m_done
%%m_s_neg:
        ; S < 0: |S/2| = -AX -> Left = clamp(M - |S/2|), Right = clamp(M + |S/2|)
        neg     ax
        mov     [rwc_tmp_s], ax
        mov     ax, cx
        sub     ax, [rwc_tmp_s]
        jnc     short %%ml2
        xor     ax, ax
%%ml2:
        sub     ah, 80h
        mov     [es:di], ax
        mov     ax, cx
        add     ax, [rwc_tmp_s]
        jnc     short %%mr2
        mov     ax, 0FFFFh
%%mr2:
        sub     ah, 80h
        mov     [es:di + 2], ax
%%m_done:
        add     di, 4
%endmacro

; ----------------------------------------------------------------------------
; rwc_decode_side_merge_16 (Pure 16-bit 8086/286)
; ----------------------------------------------------------------------------
rwc_decode_side_merge_16:
        lodsw                           ; s0 (Side, signed)
        mov     dx, ax
        add     dh, 80h
        mov     bp, dx                  ; BP = prev2 (unsigned)
        MERGE_LR_U16
        lodsw                           ; s1 (Side, signed)
        mov     dx, ax
        add     dh, 80h
        mov     bx, dx                  ; BX = prev1 (unsigned)
        MERGE_LR_U16
        xor     ax, ax
        lodsb                           ; shift_bytes_len (offset 4 -> SI = offset 5)
        inc     si                      ; skip reserved byte -> SI = offset 6!
        mov     [rwc_shift_ptr], si     ; packed_shifts starts at exact offset 6!
        add     si, ax                  ; packed_nibbles starts at exact offset 70!
        mov     word [rwc_rem_samples], 4094
        mov     byte [rwc_shift_hi], 1
.sb_loop:
        push    bx
        mov     bx, [rwc_shift_ptr]
        mov     al, [bx]
        cmp     byte [rwc_shift_hi], 1
        jne     short .lo_sh
        shr     al, 1
        shr     al, 1
        shr     al, 1
        shr     al, 1
        mov     byte [rwc_shift_hi], 0
        jmp     short .sh_ok
.lo_sh:
        and     al, 0Fh
        inc     word [rwc_shift_ptr]
        mov     byte [rwc_shift_hi], 1
.sh_ok:
        mov     [rwc_cur_shift], al
        pop     bx
        mov     al, 32
        cmp     word [rwc_rem_samples], 32
        jnb     short .set_cnt
        mov     al, [rwc_rem_samples]
.set_cnt:
        mov     [rwc_sb_cnt], al
.smp_loop:
        ; Sample 1 (High Nibble)
        PREDICT_U16
        lodsb
        mov     [rwc_cur_byte], al
        sar     al, 1
        sar     al, 1
        sar     al, 1
        sar     al, 1
        APPLY_ERR_U16
        mov     bp, bx
        mov     bx, ax
        sub     ah, 80h                 ; AX = signed Side sample
        MERGE_LR_U16
        dec     byte [rwc_sb_cnt]
        jz      .sb_cnt_done
        ; Sample 2 (Low Nibble)
        PREDICT_U16
        mov     al, [rwc_cur_byte]
        shl     al, 1
        shl     al, 1
        shl     al, 1
        shl     al, 1
        sar     al, 1
        sar     al, 1
        sar     al, 1
        sar     al, 1
        APPLY_ERR_U16
        mov     bp, bx
        mov     bx, ax
        sub     ah, 80h                 ; AX = signed Side sample
        MERGE_LR_U16
        dec     byte [rwc_sb_cnt]
        jnz     .smp_loop
.sb_cnt_done:
        sub     word [rwc_rem_samples], 32
        jg      .sb_loop
        retn
