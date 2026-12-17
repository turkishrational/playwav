; ****************************************************************************
; rwc_dec.s - 32-bit Flat Binary Decoder Module for TRDOS 386 (RWC v0.1)
; ----------------------------------------------------------------------------
; Pure 32-bit integer shift/add arithmetic (zero MUL, DIV, or FPU).
; Decodes 1 RWC chunk into 16,384 bytes (4096 stereo 16-bit PCM samples) at EDI.
;
; Concept & Architecture : Erdogan Tan
; Algorithm & Code       : Google Gemini (Google AI)
; Date                   : December 16, 2026
; License                : Free / Public Domain
; ****************************************************************************
; Last Update: 17/12/2026

; ----------------------------------------------------------------------------
; getRWCParameters_32:
; Parses 32-byte RWC v0.1 header in WAVFILEHEADERbuff and seeks file pointer
; to byte 32 (start of first RWC chunk).
; ----------------------------------------------------------------------------
getRWCParameters_32:
        mov     dword [is_rwc], 1
        mov     word [WAVE_AudioFormat], 1

        movzx   eax, byte [WAVFILEHEADERbuff + 4]   ; Channels (2 = Stereo)
        mov     [WAVE_NumChannels], ax
        movzx   eax, byte [WAVFILEHEADERbuff + 5]   ; BitsPerSample (16)
        mov     [WAVE_BitsPerSample], ax
        movzx   eax, word [WAVFILEHEADERbuff + 6]   ; SampleRate (44100, 22050, etc.)
        mov     [WAVE_SampleRate], eax
        mov     word [WAVE_BlockAlign], 4           ; 16-bit Stereo = 4 bytes/sample

        mov     eax, [WAVFILEHEADERbuff + 16]       ; OrigDataBytes
        mov     [DATA_SubchunkSize], eax

        ; sysseek: EAX = 19, EBX = filehandle, ECX = 32, EDX = 0 (SEEK_SET)
        mov     ebx, [filehandle]
        mov     ecx, 32
        xor     edx, edx
        mov     eax, 19
        int     40h
        clc
        retn

; ----------------------------------------------------------------------------
; rwc_decode_to_edi_32:
; Input : EDI = Target 16 KB raw PCM output buffer address (flat 32-bit)
; Output: CF = 0 on success (16,384 bytes written), CF = 1 on EOF or error
; ----------------------------------------------------------------------------
rwc_decode_to_edi_32:
        pushad
        mov     [rwc_out_ptr], edi

        ; 1. Read 8-byte RWC Chunk Header
        ; sysread: EAX = 3, EBX = filehandle, ECX = rwc_io_buf, EDX = 8
        mov     ebx, [filehandle]
        mov     ecx, rwc_io_buf
        mov     edx, 8
        mov     eax, 3
        int     40h
        jc      short .rwc_eof
        cmp     eax, 8
        jb      short .rwc_eof

        movzx   edx, word [rwc_io_buf]              ; PayloadLen (byte count)
        movzx   eax, word [rwc_io_buf + 3]          ; EncMLen
        mov     [rwc_enc_m_len], eax

        cmp     edx, 4600
        ja      short .rwc_eof

        ; 2. Read compressed payload into rwc_io_buf + 8
        ; sysread: EAX = 3, EBX = filehandle, ECX = rwc_io_buf + 8, EDX = PayloadLen
        mov     ebx, [filehandle]
        mov     ecx, rwc_io_buf + 8
        ; EDX already holds PayloadLen
        mov     eax, 3
        int     40h
        jc      short .rwc_eof
        cmp     eax, edx
        jb      short .rwc_eof

        ; 3. Decode Mid channel -> Left slots at [rwc_out_ptr]
        mov     esi, rwc_io_buf + 8
        mov     edi, [rwc_out_ptr]
        call    rwc_decode_mid_32

        ; 4. Decode Side channel & merge (L, R) -> [rwc_out_ptr]
        mov     esi, rwc_io_buf + 8
        add     esi, [rwc_enc_m_len]
        mov     edi, [rwc_out_ptr]
        call    rwc_decode_side_merge_32

        popad
        clc
        retn

.rwc_eof:
        popad
        stc
        retn

; ----------------------------------------------------------------------------
; Macro: Bit-exact 32-bit signed prediction & reconstruction
; EBP = prev2, EBX = prev1, CL = shift, AL = signed 4-bit error (-8..+7)
; Output: EAX = clamped 16-bit signed sample (-32768..32767)
; ----------------------------------------------------------------------------
%macro DECODE_SAMPLE_FLAT32 0
        movsx   edx, al
        shl     edx, cl

        mov     eax, ebx
        sub     eax, ebp
        sar     eax, 1
        add     eax, ebx
        cmp     eax, 32767
        jle     short %%p_min
        mov     eax, 32767
%%p_min:
        cmp     eax, -32768
        jge     short %%p_ok
        mov     eax, -32768
%%p_ok:
        add     eax, edx
        cmp     eax, 32767
        jle     short %%r_min
        mov     eax, 32767
%%r_min:
        cmp     eax, -32768
        jge     short %%r_ok
        mov     eax, -32768
%%r_ok:
        mov     ebp, ebx
        mov     ebx, eax
%endmacro

; ----------------------------------------------------------------------------
; rwc_decode_mid_32 (All state variables 32-bit DWORD)
; ----------------------------------------------------------------------------
rwc_decode_mid_32:
        lodsw
        mov     [edi], ax
        movsx   ebp, ax
        lodsw
        mov     [edi + 4], ax
        movsx   ebx, ax

        xor     eax, eax
        lodsb                                       ; shift_bytes_len
        inc     esi
        mov     [rwc_shift_ptr], esi
        add     esi, eax

        add     edi, 8
        mov     dword [rwc_rem_samples], 4094
        mov     dword [rwc_shift_hi], 1

.sb_loop:
        mov     edx, [rwc_shift_ptr]
        mov     cl, [edx]
        cmp     dword [rwc_shift_hi], 1
        jne     short .lo_sh
        shr     cl, 4
        mov     dword [rwc_shift_hi], 0
        jmp     short .sh_ok
.lo_sh:
        and     cl, 0Fh
        inc     dword [rwc_shift_ptr]
        mov     dword [rwc_shift_hi], 1
.sh_ok:
        mov     eax, 32
        cmp     dword [rwc_rem_samples], 32
        jnb     short .set_cnt
        mov     eax, [rwc_rem_samples]
.set_cnt:
        mov     [rwc_sb_cnt], eax

.smp_loop:
        lodsb
        mov     [rwc_cur_byte], eax
        sar     al, 4
        DECODE_SAMPLE_FLAT32
        mov     [edi], ax
        add     edi, 4

        dec     dword [rwc_sb_cnt]
        jz      short .sb_done

        mov     eax, [rwc_cur_byte]
        shl     al, 4
        sar     al, 4
        DECODE_SAMPLE_FLAT32
        mov     [edi], ax
        add     edi, 4

        dec     dword [rwc_sb_cnt]
        jnz     .smp_loop

.sb_done:
        sub     dword [rwc_rem_samples], 32
        jg      .sb_loop
        retn

; ----------------------------------------------------------------------------
; Macro: Bit-exact Mid/Side -> Left/Right Merge (EAX = S, [EDI] = M)
; ----------------------------------------------------------------------------
%macro MERGE_LR_FLAT32 0
        push    ecx                                 ; Preserve CL (sub-block shift)
        mov     edx, eax
        sar     edx, 1
        movsx   ecx, word [edi]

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
        mov     [edi], ax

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
        mov     [edi + 2], ax
        add     edi, 4
        pop     ecx
%endmacro

; ----------------------------------------------------------------------------
; rwc_decode_side_merge_32 (All state variables 32-bit DWORD)
; ----------------------------------------------------------------------------
rwc_decode_side_merge_32:
        lodsw
        movsx   ebp, ax
        mov     eax, ebp
        MERGE_LR_FLAT32

        lodsw
        movsx   ebx, ax
        mov     eax, ebx
        MERGE_LR_FLAT32

        xor     eax, eax
        lodsb
        inc     esi
        mov     [rwc_shift_ptr], esi
        add     esi, eax

        mov     dword [rwc_rem_samples], 4094
        mov     dword [rwc_shift_hi], 1

.sb_loop:
        mov     edx, [rwc_shift_ptr]
        mov     cl, [edx]
        cmp     dword [rwc_shift_hi], 1
        jne     short .lo_sh
        shr     cl, 4
        mov     dword [rwc_shift_hi], 0
        jmp     short .sh_ok
.lo_sh:
        and     cl, 0Fh
        inc     dword [rwc_shift_ptr]
        mov     dword [rwc_shift_hi], 1
.sh_ok:
        mov     eax, 32
        cmp     dword [rwc_rem_samples], 32
        jnb     short .set_cnt
        mov     eax, [rwc_rem_samples]
.set_cnt:
        mov     [rwc_sb_cnt], eax

.smp_loop:
        lodsb
        mov     [rwc_cur_byte], eax
        sar     al, 4
        DECODE_SAMPLE_FLAT32
        MERGE_LR_FLAT32

        dec     dword [rwc_sb_cnt]
        jz      .sb_cnt_done

        mov     eax, [rwc_cur_byte]
        shl     al, 4
        sar     al, 4
        DECODE_SAMPLE_FLAT32
        MERGE_LR_FLAT32

        dec     dword [rwc_sb_cnt]
        jnz     .smp_loop

.sb_cnt_done:
        sub     dword [rwc_rem_samples], 32
        jg      .sb_loop
        retn
