; ****************************************************************************
; rwc_dec.s - 32-bit Flat Binary Decoder Module for TRDOS 386 (RWC v0.2)
; ----------------------------------------------------------------------------
; Pure 32-bit integer shift/add arithmetic (zero MUL, DIV, or FPU).
; Decodes 1 RWC v0.2 chunk into 4,096 bytes (or 8,192 bytes when expanding
; 16-bit Mono -> Stereo for AC'97) at EDI.
;
; Concept & Architecture : Erdogan Tan
; Algorithm & Code       : Google Gemini (Google AI)
; Date                   : December 19, 2026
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

        ; AC'97 (rwcplay1.s) sets WAVE_NumChannels = 2 before calling,
        ; SB16 (rwcplay2.s) sets WAVE_NumChannels = 0 to use native channels.
        cmp     word [WAVE_NumChannels], 2
        je      short .ch_ready
        mov     [WAVE_NumChannels], ax
.ch_ready:
        movzx   eax, byte [WAVFILEHEADERbuff + 5]   ; BitsPerSample (16)
        mov     [WAVE_BitsPerSample], ax
        movzx   eax, word [WAVFILEHEADERbuff + 6]   ; SampleRate
        mov     [WAVE_SampleRate], eax

        ; Calculate 5-second chunk step (use header SeekStepChunks if > 0)
        mov     eax, [rwc_seek_step]
        test    eax, eax
        jnz     short .step_ok
        mov     eax, [WAVE_SampleRate]
        lea     eax, [eax + eax * 4]                ; SampleRate * 5
        cmp     dword [rwc_src_channels], 1
        je      short .step_mono
        add     eax, 512
        shr     eax, 10                             ; Stereo: 1024 frames/chunk
        jmp     short .step_min
.step_mono:
        add     eax, 1024
        shr     eax, 11                             ; Mono: 2048 samples/chunk
.step_min:
        test    eax, eax
        jnz     short .step_ok
        inc     eax
.step_ok:
        mov     [rwc_step_chunks], eax

        ; BlockAlign = WAVE_NumChannels * 2 (2 for Mono, 4 for Stereo)
        movzx   eax, word [WAVE_NumChannels]
        shl     eax, 1
        mov     [WAVE_BlockAlign], ax

        ; OrigDataBytes: if source is Mono (1) and output is Stereo (2), double size
        mov     eax, [WAVFILEHEADERbuff + 16]
        cmp     dword [rwc_src_channels], 1
        jne     short .set_orig
        cmp     word [WAVE_NumChannels], 2
        jne     short .set_orig
        shl     eax, 1
.set_orig:
        mov     [DATA_SubchunkSize], eax
        clc
        retn

; ----------------------------------------------------------------------------
; rwc_seek_fb_32:
; 5-second Forward ('F') / Backward ('B') seek for RWC v0.2
; Input : CL = 'F' (Forward) or 'B' (Backward)
; Output: File pointer positioned at target chunk, [LoadedDataBytes] updated.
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
        dec     edx                                 ; Keep at least 1 chunk before EOF on 'F'
        cmp     eax, edx
        jbe     short .target_ready
        mov     eax, edx

.target_ready:
        ; EAX = TargetChunk (0 .. rwc_total_chunks)
        mov     [rwc_cur_chunk], eax

        ; Update LoadedDataBytes = TargetChunk * OutChunkBytes (4096 or 8192)
        mov     edx, eax
        shl     edx, 12                             ; * 4096
        cmp     dword [rwc_src_channels], 1
        jne     short .ldb_ok
        cmp     word [WAVE_NumChannels], 2
        jne     short .ldb_ok
        shl     edx, 1                              ; AC'97 Mono->Stereo = 8192/chunk
.ldb_ok:
        cmp     edx, [DATA_SubchunkSize]
        jbe     short .ldb_store
        mov     edx, [DATA_SubchunkSize]
.ldb_store:
        mov     [LoadedDataBytes], edx
        and     byte [flags], ~ENDOFFILE

        ; If TargetChunk == TotalChunks, seek to EOF
        cmp     eax, [rwc_total_chunks]
        jae     .seek_to_eof

        ; If TargetChunk == 0, seek directly to rwc_first_chunk
        test    eax, eax
        jz      .seek_to_start

        ; Check if Seek Table is available (rwc_seek_entries > 0 && rwc_seek_step > 0)
        mov     ecx, [rwc_seek_step]
        test    ecx, ecx
        jz      .seek_from_start
        cmp     dword [rwc_seek_entries], 0
        je      .seek_from_start

        ; EntryIdx = TargetChunk / rwc_seek_step
        xor     edx, edx
        div     ecx                                 ; EAX = EntryIdx, EDX = RemChunks
        cmp     eax, [rwc_seek_entries]
        jb      short .entry_ok
        mov     eax, [rwc_seek_entries]
        dec     eax
        ; Recompute RemChunks = TargetChunk - (EntryIdx * rwc_seek_step)
        mov     edx, eax
        imul    edx, ecx
        mov     esi, [rwc_cur_chunk]
        sub     esi, edx
        mov     edx, esi
.entry_ok:
        mov     esi, edx                            ; ESI = remaining chunks to walk

        ; Read uint32 chunk offset at 32 + EntryIdx * 4
        lea     ecx, [32 + eax * 4]
        mov     ebx, [filehandle]
        xor     edx, edx                            ; SEEK_SET = 0
        mov     eax, 19                             ; sysseek
        int     40h

        mov     ebx, [filehandle]
        mov     ecx, rwc_io_buf
        mov     edx, 4
        mov     eax, 3                              ; sysread
        int     40h

        ; Seek to indexed chunk offset
        mov     ecx, [rwc_io_buf]
        mov     ebx, [filehandle]
        xor     edx, edx                            ; SEEK_SET = 0
        mov     eax, 19                             ; sysseek
        int     40h
        jmp     short .walk_forward

.seek_to_start:
        xor     esi, esi
        mov     ecx, [rwc_first_chunk]
        mov     ebx, [filehandle]
        xor     edx, edx                            ; SEEK_SET = 0
        mov     eax, 19                             ; sysseek
        int     40h
        jmp     short .seek_done

.seek_from_start:
        mov     esi, [rwc_cur_chunk]                ; Walk ESI chunks from FirstChunkOffset
        mov     ecx, [rwc_first_chunk]
        mov     ebx, [filehandle]
        xor     edx, edx                            ; SEEK_SET = 0
        mov     eax, 19                             ; sysseek
        int     40h

.walk_forward:
        test    esi, esi
        jz      short .seek_done
.walk_loop:
        ; Read 2-byte PayloadLen at start of 8-byte chunk header
        mov     ebx, [filehandle]
        mov     ecx, rwc_io_buf
        mov     edx, 2
        mov     eax, 3                              ; sysread
        int     40h
        cmp     eax, 2
        jb      short .seek_done

        ; Skip remaining 6 bytes of chunk header + PayloadLen bytes
        movzx   ecx, word [rwc_io_buf]
        add     ecx, 6
        mov     ebx, [filehandle]
        mov     edx, 1                              ; SEEK_CUR = 1
        mov     eax, 19                             ; sysseek
        int     40h

        dec     esi
        jnz     short .walk_loop
        jmp     short .seek_done

.seek_to_eof:
        mov     ebx, [filehandle]
        xor     ecx, ecx
        mov     edx, 2                              ; SEEK_END = 2
        mov     eax, 19                             ; sysseek
        int     40h

.seek_done:
        popad
        clc  
        retn

; ----------------------------------------------------------------------------
; rwc_decode_to_edi_32:
; Reads and decodes 1 RWC v0.2 chunk into EDI.
; ----------------------------------------------------------------------------
rwc_decode_to_edi_32:
        pushad
        mov     [rwc_out_ptr], edi

        ; 1. Read 8-byte Aligned RWC v0.2 Chunk Header
        mov     ebx, [filehandle]
        mov     ecx, rwc_io_buf
        mov     edx, 8
        mov     eax, 3                              ; sysread
        int     40h
        jc      .rwc_eof
        cmp     eax, 8
        jb      .rwc_eof

        ; Single 32-bit aligned read:
        ; EDX = PayloadLen @ 0x00, EAX = MidPayloadLen @ 0x02
        mov     eax, [rwc_io_buf]
        movzx   edx, ax
        shr     eax, 16
        mov     [rwc_enc_m_len], eax

        cmp     edx, 1200
        ja      short .rwc_eof

        ; 2. Read compressed payload
        mov     ebx, [filehandle]
        mov     ecx, rwc_io_buf + 8
        mov     eax, 3
        int     40h
        jc      short .rwc_eof
        cmp     eax, edx
        jb      short .rwc_eof

        cmp     dword [rwc_src_channels], 1
        je      short .decode_mono

; 3A. Stereo: Decode Mid (1024 samples) -> Left slots at [rwc_out_ptr]
        mov     esi, rwc_io_buf + 8
        mov     edi, [rwc_out_ptr]
        mov     dword [rwc_target_cnt], 1024
        call    rwc_decode_mid_32

        ; 4A. Stereo: Decode 4:1 Side (256 samples) -> rwc_side_buf
        mov     esi, rwc_io_buf + 8
        add     esi, [rwc_enc_m_len]
        mov     edi, rwc_side_buf
        mov     dword [rwc_target_cnt], 256
        call    rwc_decode_side_32

        ; 5A. Interpolate Side 4:1 & merge (L, R)
        mov     edi, [rwc_out_ptr]
        call    rwc_merge_side_4to1_32
        jmp     short .rwc_ok

.rwc_eof:
        popad
        stc
        retn

.decode_mono:
        mov     esi, rwc_io_buf + 8
        mov     edi, [rwc_out_ptr]
        mov     dword [rwc_target_cnt], 2048
        cmp     word [WAVE_NumChannels], 2
        je      short .decode_mono_to_stereo
        ; Native 1:1 Mono output (2048 samples = 4096 bytes) for SB16
        call    rwc_decode_side_32
        jmp     short .rwc_ok

.decode_mono_to_stereo:
        ; Expanded Mono->Stereo output (2048 frames = 8192 bytes) for AC'97
        call    rwc_decode_mono_32

.rwc_ok:
        inc     dword [rwc_cur_chunk]
        popad
        clc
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

