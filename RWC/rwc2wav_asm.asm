; ****************************************************************************
; rwc2wav_asm.asm - Windows 32-bit Verification Tool for RWC v0.2 Decoder
; ----------------------------------------------------------------------------
; Build with NASM + MinGW GCC (32-bit):
;   nasm -f win32 rwc2wav_asm.asm -o rwc2wav_asm.obj
;   gcc -m32 rwc2wav_asm.obj -o rwc2wav_asm.exe
;
; Usage:
;   rwc2wav_asm.exe test_v2.rwc asm_v2.wav
;   fc /b test_v2_dec.wav asm_v2.wav
; ****************************************************************************
; 18/12/2026 - 19/12/2026 - Google AI (& Erdogan Tan)

[BITS 32]

global _main
extern _fopen, _fread, _fwrite, _fseek, _fclose, _printf

section .data
    mode_rb         db "rb", 0
    mode_wb         db "wb", 0
    msg_usage       db "Usage: rwc2wav_asm <input_v2.rwc> <output.wav>", 13, 10, 0
    msg_err_open    db "Error: Cannot open input/output file.", 13, 10, 0
    msg_err_hdr     db "Error: Invalid RWC v0.2 file header.", 13, 10, 0
    msg_done        db "Decoded RWC v0.2 (%u Hz, %u chunks) -> %s", 13, 10, 0

    align 4
    wav_hdr:
        db "RIFF"
        dd 0
        db "WAVEfmt "
        dd 16
        dw 1
        dw 2
        dd 44100
        dd 176400
        dw 4
        dw 16
        db "data"
        dd 0

section .bss
    alignb 4
    fin              resd 1
    fout             resd 1
    sample_rate      resd 1
    chunk_pcm_bytes  resd 1
    total_chunks     resd 1
    orig_data_bytes  resd 1
    written_bytes    resd 1
    rwc_src_channels resd 1
    rwc_enc_m_len    resd 1
    rwc_out_ptr      resd 1
    rwc_target_cnt   resd 1
    rwc_rem_samples  resd 1
    rwc_sb_left      resd 1
    rwc_sb_cnt       resd 1
    rwc_cur_sh       resd 1
    rwc_cur_sm       resd 1
    rwc_bit_buf      resd 1
    rwc_bit_buf2     resd 1
    rwc_bit_idx      resd 1
    rwc_tmp_ptr      resd 1
    rwc_grp_cnt      resd 1
    rwc_s1_tmp       resd 1
    rwc_s2_tmp       resd 1
    rwc_s3_tmp       resd 1

    file_hdr_buf     resb 32
    rwc_io_buf       resb 1216
    pcm_out_buf      resb 8192
    rwc_side_buf     resw 256

section .text
_main:
    push    ebp
    mov     ebp, esp
    push    ebx
    push    esi
    push    edi

    cmp     dword [ebp + 8], 3
    jge     short .args_ok
    push    msg_usage
    call    _printf
    add     esp, 4
    jmp     .exit_fail

.args_ok:
    mov     esi, [ebp + 12]
    push    mode_rb
    push    dword [esi + 4]
    call    _fopen
    add     esp, 8
    test    eax, eax
    jz      .err_open
    mov     [fin], eax

    push    dword [fin]
    push    32
    push    1
    push    file_hdr_buf
    call    _fread
    add     esp, 16
    cmp     eax, 32
    jne     .err_hdr

    ; Verify Magic "RWC\x02" (0x02435752)
    cmp     dword [file_hdr_buf], 02435752h
    jne     .err_hdr

    movzx   eax, byte [file_hdr_buf + 4]
    mov     [rwc_src_channels], eax
    mov     [wav_hdr + 22], ax
    movzx   ecx, word [file_hdr_buf + 6]
    mov     [sample_rate], ecx
    mov     [wav_hdr + 24], ecx

    ; BlockAlign = channels * 2, ByteRate = SampleRate * BlockAlign
    shl     eax, 1
    mov     [wav_hdr + 32], ax
    imul    ecx, eax
    mov     [wav_hdr + 28], ecx

    mov     eax, [file_hdr_buf + 8]
    mov     [chunk_pcm_bytes], eax
    mov     eax, [file_hdr_buf + 12]
    mov     [total_chunks], eax
    mov     eax, [file_hdr_buf + 16]
    mov     [orig_data_bytes], eax
    mov     [wav_hdr + 40], eax
    add     eax, 36
    mov     [wav_hdr + 4], eax

    ; 19/12/2026 
    ; Skip optional uint32 Seek Table at 0x20 if SeekTableEntries > 0
    movzx   eax, word [file_hdr_buf + 20]
    test    eax, eax
    jz      short .no_seek_tbl
    shl     eax, 2
    add     eax, 32
    push    0                       ; SEEK_SET
    push    eax
    push    dword [fin]
    call    _fseek
    add     esp, 12
.no_seek_tbl:

    mov     esi, [ebp + 12]
    push    mode_wb
    push    dword [esi + 8]
    call    _fopen
    add     esp, 8
    test    eax, eax
    jz      .err_open
    mov     [fout], eax

    push    dword [fout]
    push    44
    push    1
    push    wav_hdr
    call    _fwrite
    add     esp, 16

    mov     dword [written_bytes], 0

.chunk_loop:
    mov     eax, [total_chunks]
    test    eax, eax
    jz      .decode_done
    dec     dword [total_chunks]

    mov     edi, pcm_out_buf
    call    rwc_decode_win32_v2
    jc      .decode_done

    mov     ecx, [orig_data_bytes]
    sub     ecx, [written_bytes]
    cmp     ecx, 4096
    jbe     short .write_part
    mov     ecx, 4096
.write_part:
    add     [written_bytes], ecx
    push    dword [fout]
    push    ecx
    push    1
    push    pcm_out_buf
    call    _fwrite
    add     esp, 16
    jmp     short .chunk_loop

.decode_done:
    push    dword [fin]
    call    _fclose
    add     esp, 4
    push    dword [fout]
    call    _fclose
    add     esp, 4

    mov     esi, [ebp + 12]
    push    dword [esi + 8]
    push    dword [file_hdr_buf + 12]
    push    dword [sample_rate]
    push    msg_done
    call    _printf
    add     esp, 16
    xor     eax, eax
    jmp     .exit

.err_open:
    push    msg_err_open
    call    _printf
    add     esp, 4
    jmp     short .exit_fail
.err_hdr:
    push    msg_err_hdr
    call    _printf
    add     esp, 4
.exit_fail:
    mov     eax, 1
.exit:
    pop     edi
    pop     esi
    pop     ebx
    pop     ebp
    ret

rwc_decode_win32_v2:
    pushad
    mov     [rwc_out_ptr], edi

    push    dword [fin]
    push    8
    push    1
    push    rwc_io_buf
    call    _fread
    add     esp, 16
    cmp     eax, 8
    jb      .rwc_eof

    ; 19/12/2026
    ; Single 32-bit aligned read: 
    ; EDX = PayloadLen @ 0x00, EAX = MidPayloadLen @ 0x02
    mov     eax, [rwc_io_buf]
    movzx   edx, ax
    shr     eax, 16
    mov     [rwc_enc_m_len], eax
    cmp     edx, 1200
    ja      .rwc_eof

    push    edx
    push    dword [fin]
    push    edx
    push    1
    push    rwc_io_buf + 8
    call    _fread
    add     esp, 16
    pop     edx
    cmp     eax, edx
    jb      short .rwc_eof

    cmp     dword [rwc_src_channels], 1
    je      short .decode_mono

    mov     esi, rwc_io_buf + 8
    mov     edi, [rwc_out_ptr]
    mov     dword [rwc_target_cnt], 1024
    call    rwc_decode_mid_32

    mov     esi, rwc_io_buf + 8
    add     esi, [rwc_enc_m_len]
    mov     edi, rwc_side_buf
    mov     dword [rwc_target_cnt], 256
    call    rwc_decode_side_32

    mov     edi, [rwc_out_ptr]
    call    rwc_merge_side_4to1_32
    jmp     short .ok

.decode_mono:
    ; Native 1:1 Mono output (2048 samples = 4096 bytes)
    mov     esi, rwc_io_buf + 8
    mov     edi, [rwc_out_ptr]
    mov     dword [rwc_target_cnt], 2048
    call    rwc_decode_side_32      ; Mode 1 writes contiguous 16-bit words!

.ok:
    popad
    clc
    retn
.rwc_eof:
    popad
    stc
    retn

; ----------------------------------------------------------------------------
; Macro: 32-bit Signed 4-Mode Slope Prediction & Reconstruction
; EBP = prev2, EBX = prev1, CL = shift, EDX = signed error
; ----------------------------------------------------------------------------
%macro RECONSTRUCT_V2_32 0
        shl     edx, cl                             ; edx = err_q << sh
        mov     eax, [rwc_cur_sm]
        test    eax, eax
        jnz     short %%not_sm0
        mov     eax, ebx                            ; sm 0: pred = prev1
        jmp     short %%pred_ok
%%not_sm0:
        mov     ecx, ebx
        sub     ecx, ebp                            ; diff = prev1 - prev2
        cmp     eax, 2
        je      short %%sm2
        ja      short %%sm3
        sar     ecx, 2                              ; sm 1: diff >> 2
        jmp     short %%add_p
%%sm2:
        sar     ecx, 1                              ; sm 2: diff >> 1
        jmp     short %%add_p
%%sm3:
        mov     eax, ecx                            ; sm 3: diff - (diff >> 2)
        sar     eax, 2
        sub     ecx, eax
%%add_p:
        lea     eax, [ebx + ecx]
        cmp     eax, 32767
        jle     short %%p_min
        mov     eax, 32767
%%p_min:
        cmp     eax, -32768
        jge     short %%pred_ok
        mov     eax, -32768
%%pred_ok:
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
        mov     ecx, [rwc_cur_sh]
%endmacro

%macro EMIT_32 1
%if %1 == 0
        mov     [edi], ax
        add     edi, 4
%elif %1 == 1
        mov     [edi], ax
        add     edi, 2
%elif %1 == 2
        mov     [edi], ax
        mov     [edi + 2], ax
        add     edi, 4
%endif
%endmacro

%macro DECODE_CHANNEL_32 1
        lodsw
        EMIT_32 %1
        movsx   ebp, ax
        lodsw
        EMIT_32 %1
        movsx   ebx, ax

        movzx   eax, byte [esi]                     ; sb_count
        mov     [rwc_sb_left], eax
        add     esi, 2

        mov     eax, [rwc_target_cnt]
        sub     eax, 2
        mov     [rwc_rem_samples], eax

%%sb_loop:
        cmp     dword [rwc_sb_left], 0
        je      %%done
        dec     dword [rwc_sb_left]

        movzx   eax, byte [esi]
        inc     esi
        mov     edx, eax
        and     edx, 0Fh
        mov     [rwc_cur_sh], edx

        mov     edx, eax
        shr     edx, 4
        and     edx, 03h
        mov     [rwc_cur_sm], edx

        shr     eax, 6                              ; bmode (0..3)

        mov     edx, 32
        cmp     dword [rwc_rem_samples], 32
        jnb     short %%cnt_ok
        mov     edx, [rwc_rem_samples]
%%cnt_ok:
        mov     [rwc_sb_cnt], edx
        sub     [rwc_rem_samples], edx

        mov     ecx, [rwc_cur_sh]

        cmp     eax, 1
        je      %%mode_2bit
        cmp     eax, 2
        je      %%mode_3bit
        cmp     eax, 3
        je      %%mode_4bit

        ; --- Mode 0: 0-bit (sh == 15) or 1-bit (4 bytes) ---
        cmp     ecx, 15
        jne     %%mode_1bit
%%loop_0bit:
        xor     edx, edx
        RECONSTRUCT_V2_32
        EMIT_32 %1
        dec     dword [rwc_sb_cnt]
        jnz     %%loop_0bit
        jmp     %%sb_loop

%%mode_1bit:
        mov     eax, [esi]                          ; Read 4 bytes (32 bits)
        bswap   eax                                 ; MSB first
        add     esi, 4
        mov     [rwc_bit_buf], eax
%%loop_1bit:
        mov     eax, [rwc_bit_buf]
        shl     eax, 1
        mov     [rwc_bit_buf], eax
        mov     edx, 1
        jc      short %%b1_ok
        mov     edx, -1
%%b1_ok:
        RECONSTRUCT_V2_32
        EMIT_32 %1
        dec     dword [rwc_sb_cnt]
        jnz     %%loop_1bit
        jmp     %%sb_loop

%%mode_2bit:
        ; 8 bytes = two 32-bit words (16 samples each)
        mov     eax, [esi]
        bswap   eax
        mov     [rwc_bit_buf], eax
        mov     eax, [esi + 4]
        bswap   eax
        mov     [rwc_bit_buf2], eax
        add     esi, 8

        mov     dword [rwc_bit_idx], 0
%%loop_2bit:
        cmp     dword [rwc_bit_idx], 16
        jne     short %%no_swap2
        mov     eax, [rwc_bit_buf2]
        mov     [rwc_bit_buf], eax
%%no_swap2:
        mov     edx, [rwc_bit_buf]
        mov     eax, edx
        shl     eax, 2
        mov     [rwc_bit_buf], eax
        sar     edx, 30                             ; Top 2 bits sign-extended (-2..+1)
        RECONSTRUCT_V2_32
        EMIT_32 %1
        inc     dword [rwc_bit_idx]
        dec     dword [rwc_sb_cnt]
        jnz     %%loop_2bit
        jmp     %%sb_loop

%%mode_3bit:
        ; 12 bytes = 4 groups of 3 bytes (8 samples per 24-bit group)
        mov     [rwc_tmp_ptr], esi
        add     esi, 12
%%grp3_loop:
        mov     eax, [rwc_tmp_ptr]
        movzx   edx, byte [eax]
        shl     edx, 16
        movzx   ecx, byte [eax + 1]
        shl     ecx, 8
        or      edx, ecx
        movzx   ecx, byte [eax + 2]
        or      edx, ecx
        shl     edx, 8                              ; Top 24 bits of EDX
        add     dword [rwc_tmp_ptr], 3
        mov     [rwc_bit_buf], edx

        mov     ecx, [rwc_cur_sh]
        mov     eax, 8
        cmp     dword [rwc_sb_cnt], 8
        jnb     short %%g3_ok
        mov     eax, [rwc_sb_cnt]
%%g3_ok:
        sub     [rwc_sb_cnt], eax
        mov     [rwc_grp_cnt], eax
%%s3_loop:
        mov     edx, [rwc_bit_buf]
        mov     eax, edx
        shl     eax, 3
        mov     [rwc_bit_buf], eax
        sar     edx, 29                             ; Top 3 bits sign-extended (-4..+3)
        RECONSTRUCT_V2_32
        EMIT_32 %1
        dec     dword [rwc_grp_cnt]
        jnz     %%s3_loop
        cmp     dword [rwc_sb_cnt], 0
        jnz     %%grp3_loop
        jmp     %%sb_loop
%%mode_4bit:
        mov     [rwc_tmp_ptr], esi
        add     esi, 16
        mov     dword [rwc_bit_idx], 0
%%loop_4bit:
        mov     eax, [rwc_bit_idx]
        mov     edx, eax
        shr     eax, 1
        add     eax, [rwc_tmp_ptr]
        movsx   eax, byte [eax]
        test    edx, 1
        jz      short %%n4_hi
        shl     al, 4
%%n4_hi:
        sar     al, 4
        movsx   edx, al
        RECONSTRUCT_V2_32
        EMIT_32 %1
        inc     dword [rwc_bit_idx]
        dec     dword [rwc_sb_cnt]
        jnz     %%loop_4bit
        jmp     %%sb_loop
%%done:
        retn
%endmacro

rwc_decode_mid_32:
        DECODE_CHANNEL_32 0
rwc_decode_side_32:
        DECODE_CHANNEL_32 1
rwc_decode_mono_32:
        DECODE_CHANNEL_32 2

; ----------------------------------------------------------------------------
; rwc_merge_side_4to1_32:
; Interpolates 256 Side samples -> 1024 and merges (L, R) at [EDI]
; ----------------------------------------------------------------------------
%macro MERGE_ONE_32 1
        mov     edx, %1
        sar     edx, 1
        movsx   ecx, word [edi]
        lea     eax, [ecx + edx]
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
%endmacro

rwc_merge_side_4to1_32:
        mov     esi, rwc_side_buf
        mov     dword [rwc_rem_samples], 256
.m4_loop:
        movsx   ebx, word [esi]                     ; s0
        add     esi, 2
        cmp     dword [rwc_rem_samples], 1
        je      short .last_s
        movsx   edx, word [esi]                     ; s4
        jmp     short .interp
.last_s:
        mov     edx, ebx
.interp:
        lea     eax, [ebx + edx]
        sar     eax, 1                              ; s2 = (s0 + s4) >> 1
        mov     [rwc_s2_tmp], eax
        lea     eax, [ebx + eax]
        sar     eax, 1                              ; s1 = (s0 + s2) >> 1
        mov     [rwc_s1_tmp], eax
        mov     eax, [rwc_s2_tmp]
        lea     eax, [eax + edx]
        sar     eax, 1                              ; s3 = (s2 + s4) >> 1
        mov     [rwc_s3_tmp], eax
        MERGE_ONE_32 ebx                            ; s0
        MERGE_ONE_32 dword [rwc_s1_tmp]             ; s1
        MERGE_ONE_32 dword [rwc_s2_tmp]             ; s2
        MERGE_ONE_32 dword [rwc_s3_tmp]             ; s3
        dec     dword [rwc_rem_samples]
        jnz     .m4_loop
        retn
