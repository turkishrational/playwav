; ****************************************************************************
; rwc2wav_asm.asm - Windows 32-bit Verification Tool for RWC Assembly Decoder
; ----------------------------------------------------------------------------
; Uses the exact same 32-bit decoder routines as rwc_dec.s (TRDOS 386) to
; decode an .RWC file into a standard .WAV file for bit-exact comparison
; against rwc2wav.py.
;
; Build with NASM + MinGW GCC (32-bit):
;   nasm -f win32 rwc2wav_asm.asm -o rwc2wav_asm.obj
;   gcc -m32 rwc2wav_asm.obj -o rwc2wav_asm.exe
;
; Usage:
;   rwc2wav_asm.exe yillar22.rwc asm_out.wav
;   fc /b yillar.wav asm_out.wav
;
; Concept & Architecture : Erdogan Tan
; Algorithm & Code       : Google Gemini (Google AI)
; Date                   : December 17, 2026
; License                : Free / Public Domain
; ****************************************************************************

[BITS 32]

global _main
extern _fopen
extern _fread
extern _fwrite
extern _fclose
extern _printf

section .data
    mode_rb         db "rb", 0
    mode_wb         db "wb", 0
    msg_usage       db "Usage: rwc2wav_asm <input.rwc> <output.wav>", 13, 10, 0
    msg_err_open    db "Error: Cannot open input/output file.", 13, 10, 0
    msg_err_hdr     db "Error: Invalid RWC file header.", 13, 10, 0
    msg_done        db "Decoded successfully (%u Hz, %u chunks) -> %s", 13, 10, 0

    ; Standard 44-byte RIFF/WAVE header template
    align 4
    wav_hdr:
        db "RIFF"
        dd 0                    ; +4 : RIFF size (OrigDataBytes + 36)
        db "WAVE"
        db "fmt "
        dd 16                   ; +16: PCM fmt chunk size
        dw 1                    ; +20: AudioFormat = 1 (PCM)
        dw 2                    ; +22: NumChannels = 2
        dd 22050                ; +24: SampleRate
        dd 88200                ; +28: ByteRate (SampleRate * 4)
        dw 4                    ; +32: BlockAlign = 4
        dw 16                   ; +34: BitsPerSample = 16
        db "data"
        dd 0                    ; +40: Data size (OrigDataBytes)

section .bss
    alignb 4
    fin             resd 1
    fout            resd 1
    sample_rate     resd 1
    chunk_pcm_bytes resd 1
    total_chunks    resd 1
    orig_data_bytes resd 1
    written_bytes   resd 1

    ; Exact same state variables as rwc_dec.s
    rwc_shift_hi    resd 1
    rwc_cur_byte    resd 1
    rwc_cur_shift   resd 1
    rwc_enc_m_len   resd 1
    rwc_shift_ptr   resd 1
    rwc_rem_samples resd 1
    rwc_out_ptr     resd 1
    rwc_sb_cnt      resd 1

    file_hdr_buf    resb 32
    rwc_io_buf      resb 4608
    pcm_out_buf     resb 16384

section .text

_main:
    push    ebp
    mov     ebp, esp
    push    ebx
    push    esi
    push    edi

    ; Check argc >= 3
    mov     eax, [ebp + 8]          ; argc
    cmp     eax, 3
    jge     short .args_ok
    push    msg_usage
    call    _printf
    add     esp, 4
    jmp     .exit_fail

.args_ok:
    mov     esi, [ebp + 12]         ; argv
    ; Open input RWC file: fopen(argv[1], "rb")
    push    mode_rb
    push    dword [esi + 4]
    call    _fopen
    add     esp, 8
    test    eax, eax
    jz      .err_open
    mov     [fin], eax

    ; Read 32-byte RWC Main Header
    push    dword [fin]
    push    32
    push    1
    push    file_hdr_buf
    call    _fread
    add     esp, 16
    cmp     eax, 32
    jne     .err_hdr

    ; Verify Magic "RWC\x01"
    cmp     dword [file_hdr_buf], 01435752h
    jne     .err_hdr

    movzx   eax, word [file_hdr_buf + 6]
    mov     [sample_rate], eax
    mov     eax, [file_hdr_buf + 8]
    mov     [chunk_pcm_bytes], eax
    mov     eax, [file_hdr_buf + 12]
    mov     [total_chunks], eax
    mov     eax, [file_hdr_buf + 16]
    mov     [orig_data_bytes], eax

    ; Fill 44-byte WAV header
    mov     eax, [sample_rate]
    mov     [wav_hdr + 24], eax
    shl     eax, 2                  ; SampleRate * 4
    mov     [wav_hdr + 28], eax
    mov     eax, [orig_data_bytes]
    mov     [wav_hdr + 40], eax
    add     eax, 36
    mov     [wav_hdr + 4], eax

    ; Open output WAV file: fopen(argv[2], "wb")
    mov     esi, [ebp + 12]
    push    mode_wb
    push    dword [esi + 8]
    call    _fopen
    add     esp, 8
    test    eax, eax
    jz      .err_open
    mov     [fout], eax

    ; Write 44-byte WAV header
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
    call    rwc_decode_to_edi_win32
    jc      .decode_done

    ; Write decoded bytes (trim padding on final chunk)
    mov     ecx, [orig_data_bytes]
    sub     ecx, [written_bytes]
    cmp     ecx, 16384
    jbe     short .write_part
    mov     ecx, 16384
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

; ============================================================================
; EXACT CORE FROM rwc_dec.s (Zero modifications to decoder math)
; ============================================================================

rwc_decode_to_edi_win32:
    pushad
    mov     [rwc_out_ptr], edi

    ; 1. Read 8-byte RWC Chunk Header
    push    dword [fin]
    push    8
    push    1
    push    rwc_io_buf
    call    _fread
    add     esp, 16
    cmp     eax, 8
    jb      short .rwc_eof

    movzx   edx, word [rwc_io_buf]
    movzx   eax, word [rwc_io_buf + 3]
    mov     [rwc_enc_m_len], eax

    cmp     edx, 4600
    ja      short .rwc_eof

    ; 2. Read compressed payload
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

    ; 3. Decode Mid channel -> Left slots
    mov     esi, rwc_io_buf + 8
    mov     edi, [rwc_out_ptr]
    call    rwc_decode_mid_32

    ; 4. Decode Side channel & merge (L, R)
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

rwc_decode_mid_32:
    lodsw
    mov     [edi], ax
    movsx   ebp, ax
    lodsw
    mov     [edi + 4], ax
    movsx   ebx, ax

    xor     eax, eax
    lodsb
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

%macro MERGE_LR_FLAT32 0
    push    ecx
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
