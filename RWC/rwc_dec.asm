; ****************************************************************************
; rwc_dec.asm - Bit-Exact Inline 32-bit Decoder for RWC v0.2 (AC'97 / 386+)
; ----------------------------------------------------------------------------
; Supports both 16-bit and 8-bit (BitsPerSample = 16 or 8) Mono/Stereo RWC.
; Pure 16-bit addressing ([SI], [BX], [ES:DI]) with 32-bit ALU arithmetic.
; Zero MUL, DIV, or FPU instructions.
;
; Concept & Architecture : Erdogan Tan
; Algorithm & Code       : Google Gemini (Google AI)
; Date                   : December 22, 2026
; License                : Free / Public Domain
; ****************************************************************************

getRWCParameters:
        mov     byte [is_rwc], 1

        ; SeekTableEntries @ 0x14 (u16), SeekStepChunks @ 0x16 (u16)
        ; MUST be read BEFORE writing WAVE_AudioFormat (+20)!
        movzx   eax, word [WAVFILEHEADERbuff + 20]
        mov     [rwc_seek_entries], ax
        mov     dx, [WAVFILEHEADERbuff + 22]
        mov     [rwc_seek_step], dx

        ; FirstChunkOffset = 32 + (SeekTableEntries * 4)
        shl     eax, 2
        add     eax, 32
        mov     [rwc_first_chunk_off], eax

        mov     dx, ax
        shr     eax, 16
        mov     cx, ax
        mov     bx, [filehandle]
        mov     ax, 4200h
        int     21h

        mov     word [WAVE_AudioFormat], 1

        xor     ax, ax
        mov     al, [WAVFILEHEADERbuff + 4]
        mov     [rwc_src_channels], al
        mov     word [WAVE_NumChannels], 2
        mov     al, [WAVFILEHEADERbuff + 5]
        mov     [rwc_src_bits], al
        mov     word [WAVE_BitsPerSample], 16
        mov     ax, [WAVFILEHEADERbuff + 6]
        mov     [WAVE_SampleRate], ax
        mov     word [WAVE_BlockAlign], 4

        ; Scale OrigDataBytes to AC'97 16-bit Stereo output bytes:
        ; 16-bit Stereo -> 1x, 16-bit Mono -> 2x, 8-bit Stereo -> 2x, 8-bit Mono -> 4x
        mov     eax, [WAVFILEHEADERbuff + 16]
        cmp     byte [rwc_src_channels], 1
        jne     short .chk_src8
        shl     eax, 1
.chk_src8:
        cmp     byte [rwc_src_bits], 8
        jne     short .set_orig
        shl     eax, 1
.set_orig:
        mov     [DATA_SubchunkSize], eax
        clc
        retn

rwc_decode_to_es_di:
        pushad
        mov     [rwc_out_off], di

        ; 1. Read 8-byte aligned RWC Chunk Header
        mov     bx, [filehandle]
        mov     dx, rwc_io_buf
        mov     cx, 8
        mov     ah, 3Fh
        int     21h
        jc      short .rwc_eof
        cmp     ax, 8
        jb      short .rwc_eof

        ; Single 32-bit read: low word = PayloadLen @ 0x00, high word = MidPayloadLen @ 0x02
        mov     eax, [rwc_io_buf]
        mov     cx, ax
        shr     eax, 16
        mov     [rwc_enc_m_len], ax
        mov     ax, [rwc_io_buf + 4]
        mov     [rwc_prev_plen], ax

        cmp     cx, 2500
        ja      short .rwc_eof

        ; 2. Read compressed payload
        mov     dx, rwc_io_buf + 8
        mov     ah, 3Fh
        int     21h
        jc      short .rwc_eof
        cmp     ax, cx
        jb      short .rwc_eof

        cmp     byte [rwc_src_bits], 8
        je      short .decode_8bit

        ; === 16-BIT RWC SOURCE ===
        cmp     byte [rwc_src_channels], 1
        je      short .decode_mono_16

        ; 3A. 16-bit Stereo: Decode Mid (1024) -> ES:[rwc_out_off]
        mov     si, rwc_io_buf + 8
        mov     di, [rwc_out_off]
        mov     word [rwc_target_cnt], 1024
        call    rwc_decode_mid_es32

        ; 4A. 16-bit Stereo: Decode Side 4:1 (256) -> DS:rwc_side_buf
        mov     si, rwc_io_buf + 8
        add     si, [rwc_enc_m_len]
        mov     di, rwc_side_buf
        mov     word [rwc_target_cnt], 256
        call    rwc_decode_side_ds32

        ; 5A. Merge Side 4:1 -> ES:[rwc_out_off] (4096 bytes written)
        mov     di, [rwc_out_off]
        mov     word [rwc_rem_samples], 256
        call    rwc_merge_side_es32
        mov     word [rwc_last_pcm_bytes], 4096
        jmp     short .rwc_ok

.rwc_eof:
        popad
        stc
        retn

.decode_mono_16:
        ; 16-bit Mono: 2048 samples duplicated to Stereo L+R = 8192 bytes
        mov     si, rwc_io_buf + 8
        mov     di, [rwc_out_off]
        mov     word [rwc_target_cnt], 2048
        call    rwc_decode_mono_es32
        mov     word [rwc_last_pcm_bytes], 8192
        jmp     short .rwc_ok

        ; === 8-BIT RWC SOURCE (Expanded directly to 16-bit Stereo for AC'97) ===
.decode_8bit:
        cmp     byte [rwc_src_channels], 1
        je      short .decode_mono_8

        ; 8-bit Stereo: 2048 Mid + 512 Side -> 8192 bytes 16-bit Stereo PCM
        mov     si, rwc_io_buf + 8
        mov     di, [rwc_out_off]
        mov     word [rwc_target_cnt], 2048
        call    rwc_decode_mid_es32

        mov     si, rwc_io_buf + 8
        add     si, [rwc_enc_m_len]
        mov     di, rwc_side_buf
        mov     word [rwc_target_cnt], 512
        call    rwc_decode_side_ds32

        mov     di, [rwc_out_off]
        mov     word [rwc_rem_samples], 512
        call    rwc_merge_side_es32
        mov     word [rwc_last_pcm_bytes], 8192
        jmp     short .rwc_ok

.decode_mono_8:
        ; 8-bit Mono: 4096 samples duplicated to Stereo L+R = 16384 bytes
        mov     si, rwc_io_buf + 8
        mov     di, [rwc_out_off]
        mov     word [rwc_target_cnt], 4096
        call    rwc_decode_mono_es32
        mov     word [rwc_last_pcm_bytes], 16384

.rwc_ok:
        popad
        clc
        retn

; ----------------------------------------------------------------------------
; Macro: 32-bit Signed 4-Mode Slope Prediction & Reconstruction
; Preserves SI, DI. Updates EBP (prev2) and EBX (prev1).
; Input: CL = shift, EDX = signed error
; ----------------------------------------------------------------------------
%macro RECONSTRUCT_V2_32 0
        shl     edx, cl                             ; edx = err_q << sh
        movzx   eax, byte [rwc_cur_sm]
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
        mov     cl, [rwc_cur_sh]
%endmacro

%macro EMIT_ES32 1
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

%macro DECODE_CHANNEL_ES32 1
        lodsw
        EMIT_ES32 %1
        movsx   ebp, ax
        lodsw
        EMIT_ES32 %1
        movsx   ebx, ax

        lodsb                                       ; sb_count
        mov     [rwc_sb_left], al
        inc     si                                  ; skip reserved byte

        mov     ax, [rwc_target_cnt]
        sub     ax, 2
        mov     [rwc_rem_samples], ax

%%sb_loop:
        cmp     byte [rwc_sb_left], 0
        je      %%done
        dec     byte [rwc_sb_left]

        lodsb                                       ; ctrl = [bmode:2][sm:2][sh:4]
        mov     dl, al
        and     dl, 0Fh
        mov     [rwc_cur_sh], dl

        mov     dl, al
        shr     dl, 4
        and     dl, 03h
        mov     [rwc_cur_sm], dl

        shr     al, 6                               ; al = bmode (0..3)

        mov     dx, 32
        cmp     word [rwc_rem_samples], 32
        jnb     short %%cnt_ok
        mov     dx, [rwc_rem_samples]
%%cnt_ok:
        mov     [rwc_sb_cnt], dl
        sub     [rwc_rem_samples], dx

        mov     cl, [rwc_cur_sh]

        cmp     al, 1
        je      %%mode_2bit
        cmp     al, 2
        je      %%mode_3bit
        cmp     al, 3
        je      %%mode_4bit

        ; --- Mode 0: 0-bit (sh == 15) or 1-bit (4 bytes) ---
        cmp     cl, 15
        jne     %%mode_1bit
%%loop_0bit:
        xor     edx, edx
        RECONSTRUCT_V2_32
        EMIT_ES32 %1
        dec     byte [rwc_sb_cnt]
        jnz     %%loop_0bit
        jmp     %%sb_loop

%%mode_1bit:
        mov     eax, [si]
        bswap   eax
        add     si, 4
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
        EMIT_ES32 %1
        dec     byte [rwc_sb_cnt]
        jnz     %%loop_1bit
        jmp     %%sb_loop

%%mode_2bit:
        mov     eax, [si]
        bswap   eax
        mov     [rwc_bit_buf], eax
        mov     eax, [si + 4]
        bswap   eax
        mov     [rwc_bit_buf2], eax
        add     si, 8

        mov     byte [rwc_bit_idx], 0
%%loop_2bit:
        cmp     byte [rwc_bit_idx], 16
        jne     short %%no_swap2
        mov     eax, [rwc_bit_buf2]
        mov     [rwc_bit_buf], eax
%%no_swap2:
        mov     edx, [rwc_bit_buf]
        mov     eax, edx
        shl     eax, 2
        mov     [rwc_bit_buf], eax
        sar     edx, 30
        RECONSTRUCT_V2_32
        EMIT_ES32 %1
        inc     byte [rwc_bit_idx]
        dec     byte [rwc_sb_cnt]
        jnz     %%loop_2bit
        jmp     %%sb_loop

%%mode_3bit:
        mov     word [rwc_grp_left], 4
%%grp3_loop:
        movzx   edx, byte [si]
        shl     edx, 16
        movzx   ecx, byte [si + 1]
        shl     ecx, 8
        or      edx, ecx
        movzx   ecx, byte [si + 2]
        or      edx, ecx
        shl     edx, 8
        add     si, 3
        mov     [rwc_bit_buf], edx

        mov     cl, [rwc_cur_sh]
        mov     al, 8
        cmp     byte [rwc_sb_cnt], 8
        jnb     short %%g3_ok
        mov     al, [rwc_sb_cnt]
%%g3_ok:
        sub     [rwc_sb_cnt], al
        mov     [rwc_grp_cnt], al
%%s3_loop:
        mov     edx, [rwc_bit_buf]
        mov     eax, edx
        shl     eax, 3
        mov     [rwc_bit_buf], eax
        sar     edx, 29
        RECONSTRUCT_V2_32
        EMIT_ES32 %1
        dec     byte [rwc_grp_cnt]
        jnz     %%s3_loop
        dec     byte [rwc_grp_left]
        jnz     %%grp3_loop
        jmp     %%sb_loop

%%mode_4bit:
        mov     byte [rwc_bit_idx], 0
%%loop_4bit:
        test    byte [rwc_bit_idx], 1
        jnz     short %%n4_lo
        lodsb
        mov     [rwc_cur_byte], al
        sar     al, 4
        jmp     short %%n4_apply
%%n4_lo:
        mov     al, [rwc_cur_byte]
        shl     al, 4
        sar     al, 4
%%n4_apply:
        movsx   edx, al
        RECONSTRUCT_V2_32
        EMIT_ES32 %1
        inc     byte [rwc_bit_idx]
        dec     byte [rwc_sb_cnt]
        jnz     %%loop_4bit
        jmp     %%sb_loop

%%done:
        retn
%endmacro

rwc_decode_mid_es32:
        DECODE_CHANNEL_ES32 0

rwc_decode_side_ds32:
        DECODE_CHANNEL_ES32 1

rwc_decode_mono_es32:
        DECODE_CHANNEL_ES32 2

%macro MERGE_ONE_ES32 1
        mov     edx, %1
        sar     edx, 1
        movsx   ecx, word [es:di]

        lea     eax, [ecx + edx]
        cmp     eax, 32767
        jle     short %%ml_min
        mov     eax, 32767
%%ml_min:
        cmp     eax, -32768
        jge     short %%ml_ok
        mov     eax, -32768
%%ml_ok:
        mov     [es:di], ax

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
%endmacro

rwc_merge_side_es32:
        mov     si, rwc_side_buf
.m4_loop:
        movsx   ebx, word [si]
        add     si, 2
        cmp     word [rwc_rem_samples], 1
        je      short .last_s
        movsx   edx, word [si]
        jmp     short .interp
.last_s:
        mov     edx, ebx
.interp:
        lea     eax, [ebx + edx]
        sar     eax, 1
        mov     [rwc_s2_tmp], eax

        lea     eax, [ebx + eax]
        sar     eax, 1
        mov     [rwc_s1_tmp], eax

        mov     eax, [rwc_s2_tmp]
        lea     eax, [eax + edx]
        sar     eax, 1
        mov     [rwc_s3_tmp], eax

        MERGE_ONE_ES32 ebx
        MERGE_ONE_ES32 dword [rwc_s1_tmp]
        MERGE_ONE_ES32 dword [rwc_s2_tmp]
        MERGE_ONE_ES32 dword [rwc_s3_tmp]

        dec     word [rwc_rem_samples]
        jnz     .m4_loop
        retn

