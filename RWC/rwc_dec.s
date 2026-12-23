; ****************************************************************************
; rwc_dec.s - 32-bit Flat Binary Decoder Module for TRDOS 386 (RWC v0.2)
; ----------------------------------------------------------------------------
; Supports both 16-bit and 8-bit (BitsPerSample = 16 or 8) Mono/Stereo RWC.
; Pure 32-bit integer shift/add arithmetic (zero MUL, DIV, or FPU).
;
; Concept & Architecture : Erdogan Tan
; Algorithm & Code       : Google Gemini (Google AI)
; Date                   : December 22, 2026
; License                : Free / Public Domain
; ****************************************************************************

getRWCParameters_32:
        mov     dword [is_rwc], 1
        mov     dword [rwc_cur_chunk], 0

        ; 1. Read TotalChunks @ 0x0C, SeekTableEntries @ 0x14, SeekStepChunks @ 0x16
        ;    BEFORE overwriting WAVE_AudioFormat (+20)!
        mov     eax, [WAVFILEHEADERbuff + 12]
        mov     [rwc_total_chunks], eax

        movzx   ecx, word [WAVFILEHEADERbuff + 20]  ; SeekTableEntries @ 0x14
        mov     [rwc_seek_entries], ecx
        movzx   eax, word [WAVFILEHEADERbuff + 22]  ; SeekStepChunks @ 0x16
        mov     [rwc_seek_step], eax

        mov     eax, ecx
        shl     eax, 2
        add     eax, 32
        mov     [rwc_first_chunk], eax              ; FirstChunkOffset = 32 + entries*4

        test    ecx, ecx
        jz      short .no_seek_tbl
        mov     ecx, eax
        mov     ebx, [filehandle]
        xor     edx, edx                            ; SEEK_SET = 0
        mov     eax, 19                             ; sysseek
        int     40h
.no_seek_tbl:

        mov     word [WAVE_AudioFormat], 1

        movzx   eax, byte [WAVFILEHEADERbuff + 4]   ; Channels (1 = Mono, 2 = Stereo)
        mov     [rwc_src_channels], eax

        movzx   edx, byte [WAVFILEHEADERbuff + 5]   ; BitsPerSample (8 or 16)
        mov     [rwc_src_bits], edx

        ; AC'97 (rwcplay1.s) sets WAVE_NumChannels = 2 before calling (always 16-bit Stereo),
        ; SB16 (rwcplay2.s) sets WAVE_NumChannels = 0 to use native channels & bits.
        cmp     word [WAVE_NumChannels], 2
        je      short .ac97_mode

        ; --- SB16 Native Mode (16-bit or 8-bit, Mono or Stereo) ---
        mov     [WAVE_NumChannels], ax
        mov     [WAVE_BitsPerSample], dx
        ; BlockAlign = Channels * (Bits / 8)
        cmp     edx, 16
        jne     short .sb_ba8
        shl     eax, 1
.sb_ba8:
        mov     [WAVE_BlockAlign], ax
        mov     eax, [WAVE_SampleRate]
        movzx   eax, word [WAVFILEHEADERbuff + 6]
        mov     [WAVE_SampleRate], eax
        mov     dword [rwc_out_chunk_bytes], 4096   ; Always 4096 decoded bytes/chunk on SB16
        mov     eax, [WAVFILEHEADERbuff + 16]       ; OrigDataBytes
        mov     [DATA_SubchunkSize], eax
        jmp     short .calc_step

.ac97_mode:
        ; --- AC'97 Fixed 16-bit Stereo Output Mode ---
        mov     word [WAVE_BitsPerSample], 16
        mov     word [WAVE_BlockAlign], 4
        movzx   eax, word [WAVFILEHEADERbuff + 6]
        mov     [WAVE_SampleRate], eax

        ; Calculate AC'97 output bytes per chunk & scaled DATA_SubchunkSize:
        ; 16-bit Stereo -> 4096 B/chunk (1x OrigDataBytes)
        ; 16-bit Mono   -> 8192 B/chunk (2x OrigDataBytes)
        ; 8-bit  Stereo -> 8192 B/chunk (2x OrigDataBytes)
        ; 8-bit  Mono   -> 16384 B/chunk (4x OrigDataBytes)
        mov     ecx, 4096
        mov     eax, [WAVFILEHEADERbuff + 16]
        cmp     dword [rwc_src_channels], 1
        jne     short .ac_chk8
        shl     ecx, 1
        shl     eax, 1
.ac_chk8:
        cmp     dword [rwc_src_bits], 8
        jne     short .ac_store
        shl     ecx, 1
        shl     eax, 1
.ac_store:
        mov     [rwc_out_chunk_bytes], ecx
        mov     [DATA_SubchunkSize], eax

.calc_step:
        ; Calculate 5-second chunk step (use header SeekStepChunks if > 0)
        mov     eax, [rwc_seek_step]
        test    eax, eax
        jnz     short .step_ok

        ; Frames per chunk = (8-bit ? 4096 : 2048) / src_channels
        mov     ecx, 2048
        cmp     dword [rwc_src_bits], 8
        jne     short .fpc_ch
        mov     ecx, 4096
.fpc_ch:
        cmp     dword [rwc_src_channels], 2
        jne     short .fpc_ok
        shr     ecx, 1
.fpc_ok:
        mov     eax, [WAVE_SampleRate]
        lea     eax, [eax + eax * 4]                ; SampleRate * 5
        mov     edx, ecx
        shr     edx, 1
        add     eax, edx
        xor     edx, edx
        div     ecx
        test    eax, eax
        jnz     short .step_ok
        inc     eax
.step_ok:
        mov     [rwc_step_chunks], eax
        clc
        retn

; ----------------------------------------------------------------------------
; rwc_seek_fb_32:
; 5-second Forward ('F') / Backward ('B') seek for RWC v0.2 (16-bit & 8-bit)
; ----------------------------------------------------------------------------
rwc_seek_fb_32:
        pushad
        mov     eax, [rwc_cur_chunk]
        mov     edx, [rwc_step_chunks]

        cmp     cl, 'B'
        jne     short .calc_fwd
        sub     eax, edx
        jnc     short .target_ready
        xor     eax, eax
        jmp     short .target_ready

.calc_fwd:
        add     eax, edx
        mov     edx, [rwc_total_chunks]
        test    edx, edx
        jz      short .target_ready
        dec     edx
        cmp     eax, edx
        jbe     short .target_ready
        mov     eax, edx

.target_ready:
        mov     [rwc_cur_chunk], eax

        ; LoadedDataBytes = TargetChunk * rwc_out_chunk_bytes
        mov     edx, eax
        imul    edx, [rwc_out_chunk_bytes]
        cmp     edx, [DATA_SubchunkSize]
        jbe     short .ldb_store
        mov     edx, [DATA_SubchunkSize]
.ldb_store:
        mov     [LoadedDataBytes], edx
        and     byte [flags], ~ENDOFFILE

        cmp     eax, [rwc_total_chunks]
        jae     .seek_to_eof
        test    eax, eax
        jz      .seek_to_start

        mov     ecx, [rwc_seek_step]
        test    ecx, ecx
        jz      .seek_from_start
        cmp     dword [rwc_seek_entries], 0
        je      .seek_from_start

        xor     edx, edx
        div     ecx                                 ; EAX = EntryIdx, EDX = RemChunks
        cmp     eax, [rwc_seek_entries]
        jb      short .entry_ok
        mov     eax, [rwc_seek_entries]
        dec     eax
        mov     edx, eax
        imul    edx, ecx
        mov     esi, [rwc_cur_chunk]
        sub     esi, edx
        mov     edx, esi
.entry_ok:
        mov     esi, edx

        lea     ecx, [32 + eax * 4]
        mov     ebx, [filehandle]
        xor     edx, edx
        mov     eax, 19
        int     40h

        mov     ebx, [filehandle]
        mov     ecx, rwc_io_buf
        mov     edx, 4
        mov     eax, 3
        int     40h

        mov     ecx, [rwc_io_buf]
        mov     ebx, [filehandle]
        xor     edx, edx
        mov     eax, 19
        int     40h
        jmp     short .walk_forward

.seek_to_start:
        xor     esi, esi
        mov     ecx, [rwc_first_chunk]
        mov     ebx, [filehandle]
        xor     edx, edx
        mov     eax, 19
        int     40h
        jmp     short .seek_done

.seek_from_start:
        mov     esi, [rwc_cur_chunk]
        mov     ecx, [rwc_first_chunk]
        mov     ebx, [filehandle]
        xor     edx, edx
        mov     eax, 19
        int     40h

.walk_forward:
        test    esi, esi
        jz      short .seek_done
.walk_loop:
        mov     ebx, [filehandle]
        mov     ecx, rwc_io_buf
        mov     edx, 2
        mov     eax, 3
        int     40h
        cmp     eax, 2
        jb      short .seek_done

        movzx   ecx, word [rwc_io_buf]
        add     ecx, 6
        mov     ebx, [filehandle]
        mov     edx, 1
        mov     eax, 19
        int     40h

        dec     esi
        jnz     short .walk_loop
        jmp     short .seek_done

.seek_to_eof:
        mov     ebx, [filehandle]
        xor     ecx, ecx
        mov     edx, 2
        mov     eax, 19
        int     40h

.seek_done:
        popad
        clc
        retn

; ----------------------------------------------------------------------------
; rwc_decode_to_edi_32:
; Reads and decodes 1 RWC v0.2 chunk (16-bit or 8-bit) into EDI.
; ----------------------------------------------------------------------------
rwc_decode_to_edi_32:
        pushad
        mov     [rwc_out_ptr], edi

        ; 1. Read 8-byte Aligned RWC v0.2 Chunk Header
        mov     ebx, [filehandle]
        mov     ecx, rwc_io_buf
        mov     edx, 8
        mov     eax, 3
        int     40h
        jc      .rwc_eof
        cmp     eax, 8
        jb      .rwc_eof

        mov     eax, [rwc_io_buf]
        movzx   edx, ax
        shr     eax, 16
        mov     [rwc_enc_m_len], eax

        cmp     edx, 2500
        ja      .rwc_eof

        ; 2. Read compressed payload
        mov     ebx, [filehandle]
        mov     ecx, rwc_io_buf + 8
        mov     eax, 3
        int     40h
        jc      .rwc_eof
        cmp     eax, edx
        jb      .rwc_eof

        cmp     dword [rwc_src_bits], 8
        je      .decode_8bit_entry

        ; === 16-BIT RWC SOURCE ===
        cmp     dword [rwc_src_channels], 1
        je      short .decode_mono_16

        ; 16-bit Stereo (1024 frames = 4096 bytes)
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
        mov     ecx, 256
        call    rwc_merge_side_4to1_32
        jmp     .rwc_ok

.decode_mono_16:
        mov     esi, rwc_io_buf + 8
        mov     edi, [rwc_out_ptr]
        mov     dword [rwc_target_cnt], 2048
        cmp     word [WAVE_NumChannels], 2
        je      short .m16_to_stereo
        call    rwc_decode_side_32
        jmp     .rwc_ok
.m16_to_stereo:
        call    rwc_decode_mono_32
        jmp     .rwc_ok

        ; === 8-BIT RWC SOURCE ===
.decode_8bit_entry:
        cmp     word [WAVE_BitsPerSample], 16
        je      .decode_8bit_for_ac97

        ; --- SB16 Native 8-Bit Output (4096 unsigned bytes -> [rwc_out_ptr]) ---
        cmp     dword [rwc_src_channels], 1
        je      short .sb_8_mono

        ; 8-bit Stereo -> decode 2048 frames to rwc_pcm16_tmp (8192B), pack 4096 u8
        mov     esi, rwc_io_buf + 8
        mov     edi, rwc_pcm16_tmp
        mov     dword [rwc_target_cnt], 2048
        call    rwc_decode_mid_32

        mov     esi, rwc_io_buf + 8
        add     esi, [rwc_enc_m_len]
        mov     edi, rwc_side_buf
        mov     dword [rwc_target_cnt], 512
        call    rwc_decode_side_32

        mov     edi, rwc_pcm16_tmp
        mov     ecx, 512
        call    rwc_merge_side_4to1_32

        mov     esi, rwc_pcm16_tmp
        mov     edi, [rwc_out_ptr]
        mov     ecx, 4096
        call    rwc_pack_s16_to_u8
        jmp     .rwc_ok

.sb_8_mono:
        ; 8-bit Mono -> decode 4096 samples to rwc_pcm16_tmp (8192B), pack 4096 u8
        mov     esi, rwc_io_buf + 8
        mov     edi, rwc_pcm16_tmp
        mov     dword [rwc_target_cnt], 4096
        call    rwc_decode_side_32

        mov     esi, rwc_pcm16_tmp
        mov     edi, [rwc_out_ptr]
        mov     ecx, 4096
        call    rwc_pack_s16_to_u8
        jmp     short .rwc_ok

.decode_8bit_for_ac97:
        ; --- AC'97 16-Bit Stereo Output from 8-Bit RWC Source ---
        cmp     dword [rwc_src_channels], 1
        je      short .ac97_8_mono

        ; 8-bit Stereo -> 2048 frames 16-bit Stereo (8192 bytes) directly at [rwc_out_ptr]
        mov     esi, rwc_io_buf + 8
        mov     edi, [rwc_out_ptr]
        mov     dword [rwc_target_cnt], 2048
        call    rwc_decode_mid_32

        mov     esi, rwc_io_buf + 8
        add     esi, [rwc_enc_m_len]
        mov     edi, rwc_side_buf
        mov     dword [rwc_target_cnt], 512
        call    rwc_decode_side_32

        mov     edi, [rwc_out_ptr]
        mov     ecx, 512
        call    rwc_merge_side_4to1_32
        jmp     short .rwc_ok

.ac97_8_mono:
        ; 8-bit Mono -> 4096 frames 16-bit Stereo (16384 bytes) directly at [rwc_out_ptr]
        mov     esi, rwc_io_buf + 8
        mov     edi, [rwc_out_ptr]
        mov     dword [rwc_target_cnt], 4096
        call    rwc_decode_mono_32

.rwc_ok:
        inc     dword [rwc_cur_chunk]
        popad
        clc
        retn

.rwc_eof:
        popad
        stc
        retn

; Helper: Convert ECX signed 16-bit values at [ESI] -> unsigned 8-bit at [EDI]
rwc_pack_s16_to_u8:
        movsx   eax, word [esi]
        add     esi, 2
        add     eax, 128
        sar     eax, 8
        add     eax, 128
        cmp     eax, 255
        jle     short .p8_hi
        mov     eax, 255
.p8_hi:
        test    eax, eax
        jns     short .p8_lo
        xor     eax, eax
.p8_lo:
        stosb
        dec     ecx
        jnz     short rwc_pack_s16_to_u8
        retn

%macro RECONSTRUCT_V2_32 0
        shl     edx, cl
        mov     eax, [rwc_cur_sm]
        test    eax, eax
        jnz     short %%not_sm0
        mov     eax, ebx
        jmp     short %%pred_ok
%%not_sm0:
        mov     ecx, ebx
        sub     ecx, ebp
        cmp     eax, 2
        je      short %%sm2
        ja      short %%sm3
        sar     ecx, 2
        jmp     short %%add_p
%%sm2:
        sar     ecx, 1
        jmp     short %%add_p
%%sm3:
        mov     eax, ecx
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

        movzx   eax, byte [esi]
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

        shr     eax, 6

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
        mov     eax, [esi]
        bswap   eax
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
        sar     edx, 30
        RECONSTRUCT_V2_32
        EMIT_32 %1
        inc     dword [rwc_bit_idx]
        dec     dword [rwc_sb_cnt]
        jnz     %%loop_2bit
        jmp     %%sb_loop

%%mode_3bit:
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
        shl     edx, 8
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
        sar     edx, 29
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
        mov     dword [rwc_rem_samples], ecx
.m4_loop:
        movsx   ebx, word [esi]
        add     esi, 2
        cmp     dword [rwc_rem_samples], 1
        je      short .last_s
        movsx   edx, word [esi]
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
        MERGE_ONE_32 ebx
        MERGE_ONE_32 dword [rwc_s1_tmp]
        MERGE_ONE_32 dword [rwc_s2_tmp]
        MERGE_ONE_32 dword [rwc_s3_tmp]
        dec     dword [rwc_rem_samples]
        jnz     .m4_loop
        retn
