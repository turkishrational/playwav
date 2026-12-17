; ****************************************************************************
; rwc_dec.asm - Bit-Exact Inline 32-bit Decoder for RWC v0.1 (AC'97 / 386+)
; ----------------------------------------------------------------------------
; Exact bit-for-bit match with rwc2wav.py (zero closed-loop drift, zero noise).
; Inlined inner loops (zero CALL/RET overhead per sample).
;
; Concept & Architecture : Erdogan Tan
; Algorithm & Code       : Google Gemini (Google AI)
; Date                   : December 16, 2026
; License                : Free / Public Domain
; ****************************************************************************
; Last Update: 17/12/2026

getRWCParameters:
        mov     byte [is_rwc], 1
        mov     word [WAVE_AudioFormat], 1

        xor     ax, ax
        mov     al, [WAVFILEHEADERbuff + 4]     ; Channels (2 = Stereo)
        mov     [WAVE_NumChannels], ax
        mov     al, [WAVFILEHEADERbuff + 5]     ; BitsPerSample (16)
        mov     [WAVE_BitsPerSample], ax
        mov     ax, [WAVFILEHEADERbuff + 6]     ; SampleRate
        mov     [WAVE_SampleRate], ax
        mov     word [WAVE_BlockAlign], 4       ; 16-bit Stereo = 4 bytes/sample

        mov     eax, [WAVFILEHEADERbuff + 16]   ; OrigDataBytes
        mov     [DATA_SubchunkSize], eax

        mov     bx, [filehandle]
        xor     cx, cx
        mov     dx, 32
        mov     ax, 4200h
        int     21h
        clc
        retn

rwc_decode_to_es_di:
        pushad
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

        ; 2. Read compressed payload
        mov     dx, rwc_io_buf + 8
        mov     ah, 3Fh
        int     21h
        jc      short .rwc_eof
        cmp     ax, cx
        jb      short .rwc_eof

        ; 3. Decode Mid channel -> Left slots at ES:[rwc_out_off]
        mov     si, rwc_io_buf + 8
        mov     di, [rwc_out_off]
        call    rwc_decode_mid_inplace

        ; 4. Decode Side channel & merge (L, R) -> ES:[rwc_out_off]
        mov     si, rwc_io_buf + 8
        add     si, [rwc_enc_m_len]
        mov     di, [rwc_out_off]
        call    rwc_decode_side_merge_inplace

        popad
        clc
        retn

.rwc_eof:
        popad
        stc
        retn

; ----------------------------------------------------------------------------
; Macro: Bit-exact rwc2wav.py 32-bit signed prediction & reconstruction
; EBP = prev2, EBX = prev1, CL = shift, AL = signed 4-bit error (-8..+7)
; Output: EAX = clamped 16-bit signed sample (-32768..32767)
; ----------------------------------------------------------------------------
%macro DECODE_SAMPLE_32 0
        movsx   edx, al                 ; EDX = err_q (-8..+7)
        shl     edx, cl                 ; EDX = err_q << shift

        mov     eax, ebx
        sub     eax, ebp                ; prev1 - prev2
        sar     eax, 1                  ; (prev1 - prev2) >> 1
        add     eax, ebx                ; pred = prev1 + ((prev1 - prev2) >> 1)
        cmp     eax, 32767
        jle     short %%p_min
        mov     eax, 32767
%%p_min:
        cmp     eax, -32768
        jge     short %%p_ok
        mov     eax, -32768
%%p_ok:
        add     eax, edx                ; rec = pred + (err_q << shift)
        cmp     eax, 32767
        jle     short %%r_min
        mov     eax, 32767
%%r_min:
        cmp     eax, -32768
        jge     short %%r_ok
        mov     eax, -32768
%%r_ok:
        mov     ebp, ebx                ; prev2 = prev1
        mov     ebx, eax                ; prev1 = rec
%endmacro

; ----------------------------------------------------------------------------
; rwc_decode_mid_inplace (Inlined 32-bit, Counter in [rwc_sb_cnt])
; ----------------------------------------------------------------------------
rwc_decode_mid_inplace:
        lodsw                           ; s0
        mov     [es:di], ax
        movsx   ebp, ax                 ; EBP = prev2
        lodsw                           ; s1
        mov     [es:di + 4], ax
        movsx   ebx, ax                 ; EBX = prev1

        xor     ax, ax
        lodsb                           ; shift_bytes_len
        inc     si
        mov     [rwc_shift_ptr], si
        add     si, ax

        add     di, 8
        mov     word [rwc_rem_samples], 4094
        mov     byte [rwc_shift_hi], 1

.sb_loop:
        push    ebx
        mov     bx, [rwc_shift_ptr]
        mov     cl, [bx]
        cmp     byte [rwc_shift_hi], 1
        jne     short .lo_sh
        shr     cl, 4
        mov     byte [rwc_shift_hi], 0
        jmp     short .sh_ok
.lo_sh:
        and     cl, 0Fh
        inc     word [rwc_shift_ptr]
        mov     byte [rwc_shift_hi], 1
.sh_ok:
        pop     ebx

        mov     al, 32
        cmp     word [rwc_rem_samples], 32
        jnb     short .set_cnt
        mov     al, [rwc_rem_samples]
.set_cnt:
        mov     [rwc_sb_cnt], al

.smp_loop:
        ; High Nibble (Sample 1)
        lodsb
        mov     [rwc_cur_byte], al
        sar     al, 4
        DECODE_SAMPLE_32
        mov     [es:di], ax
        add     di, 4

        dec     byte [rwc_sb_cnt]
        jz      short .sb_done

        ; Low Nibble (Sample 2)
        mov     al, [rwc_cur_byte]
        shl     al, 4
        sar     al, 4
        DECODE_SAMPLE_32
        mov     [es:di], ax
        add     di, 4

        dec     byte [rwc_sb_cnt]
        jnz     .smp_loop

.sb_done:
        sub     word [rwc_rem_samples], 32
        jg      .sb_loop
        retn


%macro MERGE_LR_32 0
        push    ecx                     ; CL (sub-block shift) degerini koru!
        mov     edx, eax                ; EDX = S
        sar     edx, 1                  ; EDX = S >> 1
        movsx   ecx, word [es:di]       ; ECX = M

        ; Left = clamp16(M + (S >> 1))
        mov     eax, ecx
        add     eax, edx
        cmp     eax, 32767
        jle     short %%ml_min
        mov     eax, 32767
%%ml_min:
        cmp     eax, -32768
        jge     short %%ml_ok
        mov     eax, -32768
%%ml_ok:
        mov     [es:di], ax

        ; Right = clamp16(M - (S >> 1))
        mov     eax, ecx
        sub     eax, edx
        cmp     eax, 32767
        jle     short %%mr_min
        mov     eax, 32767
%%mr_min:
        cmp     eax, -32768
        jge     short %%mr_ok
        mov     eax, -32768
%%mr_ok:
        mov     [es:di + 2], ax
        add     di, 4
        pop     ecx                     ; CL (sub-block shift) geri yuklendi!
%endmacro

; ----------------------------------------------------------------------------
; rwc_decode_side_merge_inplace (Inlined 32-bit, Counter in [rwc_sb_cnt])
; ----------------------------------------------------------------------------
rwc_decode_side_merge_inplace:
        lodsw                           ; s0 (Side)
        movsx   ebp, ax
        mov     eax, ebp
        MERGE_LR_32

        lodsw                           ; s1 (Side)
        movsx   ebx, ax
        mov     eax, ebx
        MERGE_LR_32

        xor     ax, ax
        lodsb                           ; shift_bytes_len
        inc     si
        mov     [rwc_shift_ptr], si
        add     si, ax

        mov     word [rwc_rem_samples], 4094
        mov     byte [rwc_shift_hi], 1

.sb_loop:
        push    ebx
        mov     bx, [rwc_shift_ptr]
        mov     cl, [bx]
        cmp     byte [rwc_shift_hi], 1
        jne     short .lo_sh
        shr     cl, 4
        mov     byte [rwc_shift_hi], 0
        jmp     short .sh_ok
.lo_sh:
        and     cl, 0Fh
        inc     word [rwc_shift_ptr]
        mov     byte [rwc_shift_hi], 1
.sh_ok:
        pop     ebx

        mov     al, 32
        cmp     word [rwc_rem_samples], 32
        jnb     short .set_cnt
        mov     al, [rwc_rem_samples]
.set_cnt:
        mov     [rwc_sb_cnt], al

.smp_loop:
        ; High Nibble (Side)
        lodsb
        mov     [rwc_cur_byte], al
        sar     al, 4
        DECODE_SAMPLE_32
        MERGE_LR_32

        dec     byte [rwc_sb_cnt]
        jz      .sb_done

        ; Low Nibble (Side)
        mov     al, [rwc_cur_byte]
        shl     al, 4
        sar     al, 4
        DECODE_SAMPLE_32
        MERGE_LR_32

        dec     byte [rwc_sb_cnt]
        jnz     .smp_loop

.sb_done:
        sub     word [rwc_rem_samples], 32
        jg      .sb_loop
        retn


