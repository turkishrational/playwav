; ****************************************************************************
; RWCPLAY8.PRG - RWC v0.2 DECODER/PLAYER (VESA VBE 640x480 LFB) for TRDOS 386
; ----------------------------------------------------------------------------
; Adapted from MP3PLAY8.S (Erdogan Tan, 28/02/2025) for RWC v0.2 (16/8-bit).
; Supports AC'97, Sound Blaster 16, VIA VT8237R, and Intel HDA via sysaudio.
; Features 80x16 Color Wave LEDs, 640-pt Live LFB Oscilloscope ('G'),
; Multi-file Playlist ('N'/'P'), and Seek-Table Fast F/B Seek ('F'/'B').
;
; Assembler: FASM  ->  fasm rwcplay8.s RWCPLAY8.PRG
;
; Concept & Architecture : Erdogan Tan
; Algorithm & Code       : Google Gemini (Google AI)
; Date                   : December 23, 2026
; License                : Free / Public Domain
; ****************************************************************************

; TRDOS 386 system calls (2026)
_ver 	equ 0
_exit 	equ 1
_fork 	equ 2
_read 	equ 3
_write	equ 4
_open	equ 5
_close 	equ 6
_wait 	equ 7
_creat 	equ 8
_rename equ 9
_delete equ 10
_exec	equ 11
_chdir	equ 12
_time 	equ 13
_mkdir 	equ 14
_chmod	equ 15
_rmdir	equ 16
_break	equ 17
_drive	equ 18
_seek	equ 19
_tell 	equ 20
_mem	equ 21
_prompt	equ 22
_path	equ 23
_env	equ 24
_stime	equ 25
_quit	equ 26
_intr	equ 27
_dir	equ 28
_emt 	equ 29
_ldvrt 	equ 30
_video 	equ 31
_audio	equ 32
_timer	equ 33
_sleep	equ 34
_msg    equ 35
_geterr	equ 36
_fpsave	equ 37
_pri	equ 38
_rele	equ 39
_fff	equ 40
_fnf	equ 41
_alloc	equ 42
_dalloc equ 43
_calbac equ 44
_dma	equ 45
_stdio  equ 46
_fstat  equ 47

ENDOFFILE	equ 1		; flag for knowing end of file

macro sys op1,op2,op3,op4
{
    if op4 eq
    else
        mov edx, op4
    end if
    if op3 eq
    else
        mov ecx, op3
    end if
    if op2 eq
    else
        mov ebx, op2
    end if
    mov eax, op1
    int 40h
}

		format binary
                use32

start:
		call	set_break

		sys	_msg, txt_hello, 255, 0Bh

		mov	ah, 0Eh
		mov	ebx, 7
		mov	al, 0Dh
		int	31h
		mov	al, 0Ah
		int	31h

		sys	_msg, txt_bdate, 255, 0Fh
		sys	_msg, txt_original, 255, 07h

		call	detect_enable_audio_device
		jc	ExitP@

		mov	esi, esp
		lodsd
		cmp	eax, 2
		jb	short pmsg_usage
		shl	eax, 2
		add	eax, esp
		mov	[argvl], eax
		mov	[argv], esi
		lodsd
		mov	[argvf], esi

		; Read 8x14 system fonts and convert to 8x16
		mov	esi, fontbuff1
		sys	_video, 0C03h, 256, 0

		mov	edi, fontbuff2
.fontconvert:
		push	ecx
		mov	ecx, 14
		rep	movsb
		sub	al, al
		stosb
		stosb
		pop	ecx
		loop	.fontconvert

		; Set Video Mode 101h (640x480, 256 colors)
		sys	_video, 08FFh, 101h
		or	eax, eax
		jnz	short set_vesa_mode_101h_ok

trdos386_error:
		sys	_msg, trdos386_err_msg, 255, 0Eh
		mov	ebx, -1
		jmp	ExitProcess@

pmsg_usage:
		sys	_msg, txt_help, 255, 0Fh
		jmp	ExitP@

trdos386_err_msg:
		db 13, 10
		db 'TRDOS 386 System call error !', 13, 10, 0

set_vesa_mode_101h_ok:
		sys	_video, 06FFh
		and	eax, eax
		jnz	short save_lfb_addr

		call 	set_text_mode
		jmp	short trdos386_error

save_lfb_addr:
		mov	[LFB_ADDR], eax

		; Set wave volume LED addresses (80 columns x 16 levels)
		mov	ebx, eax
		add	ebx, (14*80*8*14)
		mov	ebp, 80
		mov	edi, wleds_addr
wleds_sa_1:
		mov	ecx, 15
wleds_sa_2:
		mov	eax, 80*8*14
		mul	ecx
		add	eax, ebx
		stosd
		loop	wleds_sa_2
		mov	eax, ebx
		stosd
		add	ebx, 8
		dec	ebp
		jnz	short wleds_sa_1

		mov	eax, [LFB_ADDR]
		add	eax, 178*640
		mov	[graphstart], eax

		mov	byte [wleds], 1

check_p_command:
		mov	esi, [argv]
 		cmp	byte [command], 'P'
		je	short get_previous_file

		add	esi, 4
		cmp	esi, [argvl]
		jna	short get_next_file

		jmp	player_quit

get_previous_file:
		cmp	esi, [argvf]
		jna	short get_next_file_@
		sub	esi, 4

get_next_file:
		mov	[argv], esi
get_next_file_@:
		mov	esi, [esi]

GetFileName:
		mov	edi, rwc_file_name
		xor	ecx, ecx
ScanName:
		lodsb
		cmp	al, 0Dh
		jna	short a_4
		cmp	al, 20h
		je	short ScanName
		stosb
		mov	ah, 0FFh
a_0:
		inc	ah
a_1:
		inc	ecx
		lodsb
		stosb
		cmp	al, '.'
		je	short a_0
		cmp	al, 20h
		jna	short a_3
		and	ah, ah
		jz	short a_2
		cmp	al, '/'
		jne	short a_2
		mov	ah, 0
a_2:
		cmp	cl, 75
		jb	short a_1
		sub	ecx, ecx
		jmp	short a_4
a_3:
		dec	edi
		or	ah, ah
		jnz	short a_4
SetExt:
		mov	dword [edi], '.rwc'
		add	edi, 4
a_4:
		mov	byte [edi], 0

		cmp	byte [rwc_file_name], 20h
		ja	short rwc_filename_chk

		call 	set_text_mode

check_f_index:
		cmp	byte [file_count], 0
		jna	pmsg_usage
		jmp	ExitP@

rwc_filename_chk:
                call    open_and_mmap_the_file
		jnc	short rwc_open_read_ok

		cmp	byte [file_count], 0
		ja	check_p_command

		cmp	dword [hFile], -1
		jne	short rwc_read_error

rwc_open_err:
		mov     esi, txt_not_found
		jmp	short write_err_msg_exit

txt_not_found:	db 13, 10
		db 'Error: file not found.', 13, 10, 0

rwc_read_error:
		mov	esi, txt_read_err
		jmp	short write_err_msg_exit

txt_read_err:
		db 0Dh,	0Ah
		db 'File read error !', 0Dh, 0Ah, 0

rwc_open_read_ok:
                call    rwc_parse_header
		jnc	short rwc_file_ready

not_valid_rwc:
		cmp	byte [file_count], 0
		ja	check_p_command

		mov	esi, not_valid_rwcf

write_err_msg_exit:
		call 	set_text_mode
		sys	_msg, esi, 255, 0Ch
		jmp	ExitP@

not_valid_rwcf:
		db 13, 10
		db 'Not a valid RWC v0.2 file !', 13, 10, 0

rwc_file_ready:
.p_template:
		mov	eax, 640
		mov	ebx, turn_on_leds_stereo_16bit
		mov	ecx, UpdateWavePoints_16s
		mov	dl, 1
		cmp	byte [audio_hardware], dl
		ja	short .stolp_s16
		cmp	byte [rwc_num_channels], dl
		ja	short .stolp_s
.stolp_m:
		mov	ebx, turn_on_leds_mono_16bit
		mov	ecx, UpdateWavePoints_16m
		jmp	short .stolp_m16
.stolp_s:
.stolp_s16:
		shl	eax, 1
.stolp_m16:
		shl	eax, 1
.stolp_ok:
		mov	[turn_on_leds], ebx
		mov	[sd_count], eax
		mov	[draw_wave_points], ecx

		mov	eax, [stream_pos]
		mov	[stream_begin], eax
		mov	eax, [bytes_left]
		mov	[stream_size], eax

		mov	byte [command], 0

		mov	eax, [rwc_sample_rate]
		mov	[playback_f], eax
		mov	al, byte [rwc_num_channels]
		mov	byte [playback_c], al

		mov	byte [interpolation], 1

		mov	al, 2
		cmp	[audio_hardware], al
		jb	short .sb16
.chk_frq:
		mov	byte [playback_c], al

		cmp	dword [rwc_sample_rate], 48000
		jb	short .chk_vra
		cmp	byte [rwc_num_channels], 2
		jnb	short .ac97_48khz_s
.convert:
		jmp	short display_frame
.chk_vra:
		inc	byte [interpolation]
		cmp	byte [vra], 1
		jnb	short .ac97_vra

		mov	dword [playback_f], 48000
		jmp	short display_frame
.ac97_vra:
		dec	byte [interpolation]
		cmp	byte [rwc_num_channels], 2
		jb	short display_frame

.ac97_48khz_s:
.sb16:
		dec	byte [interpolation]

display_frame:
		mov	al, [volume_level]
		cmp	al, -1
		jne	short skip_init_volume
		mov	al, 3
skip_init_volume:
		call	SetMasterVolume

		call	drawplayingscreen
		call	SetTotalTime
		call	UpdateFileInfo
		call	UpdateProgressBar

		cmp	byte [p_mode], 0
		ja	short .skip_rwl
		call	reset_wave_leds
.skip_rwl:

replay:
		cmp	byte [interpolation], 1
		jnb	short .indirect
.direct:
		call	audio_system_init
		jc	short exit@
                call	rwc_cast_to_speaker
		jmp	short decode_done

.indirect:
		call	audio_system_init_x
		jc	short exit@
		call	rwc_cast_to_speaker_x

decode_done:
exit@:
		cmp	byte [init_level], 1
		jb	short exit@@@

		dec	byte [init_level]
		jz	short exit@@

		sys	_audio, 0900h
		dec	byte [init_level]
exit@@:
		sys	_audio, 0A00h
exit@@@:
		sys	_audio, 0C00h

		cmp	byte [command], 'Q'
		je	short player_quit

		call	detect_enable_audio_device
		jc	short player_quit

		mov	byte [stopped], 0
		call	set_break
		jmp	check_p_command

player_quit:
		jmp	ExitProcess

; ===========================================================================
; RWC v0.2 Header Parser & Pure 32-Bit Integer Decoder (16-Bit & 8-Bit)
; ===========================================================================

rwc_parse_header:
		mov	esi, [stream_start]
		mov	ecx, [rwc_file_size]
		cmp	ecx, 40
		jb	.bad

		; Magic "RWC\x02" = 0x02435752
		cmp	dword [esi], 02435752h
		jne	.bad

		movzx	eax, byte [esi+4]	; Channels (1 or 2)
		cmp	eax, 1
		jb	.bad
		cmp	eax, 2
		ja	.bad
		mov	[rwc_num_channels], eax

		movzx	edx, byte [esi+5]	; BitsPerSample (8 or 16)
		cmp	edx, 8
		je	short .bits_ok
		cmp	edx, 16
		jne	.bad
.bits_ok:
		mov	[rwc_bits_per_sample], edx

		movzx	eax, word [esi+6]	; SampleRate
		cmp	eax, 4000
		jb	.bad
		cmp	eax, 192000
		ja	.bad
		mov	[rwc_sample_rate], eax

		mov	eax, [esi+12]		; TotalChunks
		test	eax, eax
		jz	.bad
		mov	[rwc_total_chunks], eax

		mov	eax, [esi+16]		; OrigDataBytes
		test	eax, eax
		jz	.bad
		mov	[rwc_orig_bytes], eax

		movzx	eax, word [esi+20]	; SeekTableEntries
		mov	[rwc_seek_entries], eax
		movzx	edx, word [esi+22]	; SeekStepChunks
		mov	[rwc_seek_step], edx

		shl	eax, 2
		add	eax, 32
		cmp	eax, ecx
		jae	.bad
		mov	[rwc_first_chunk_off], eax

		add	eax, esi
		mov	[stream_pos], eax
		mov	eax, [rwc_file_size]
		sub	eax, [rwc_first_chunk_off]
		mov	[bytes_left], eax

		mov	dword [rwc_cur_chunk], 0

		; Output bytes per chunk = 4096 (16-bit) or 8192 (8-bit -> 16-bit)
		mov	eax, 4096
		cmp	dword [rwc_bits_per_sample], 8
		jne	short .out_sz_ok
		mov	eax, 8192
.out_sz_ok:
		mov	[rwc_samples_output_size], eax

		; Compute average bitrate (bits/sec) = (stream_size * 8) / total_sec
		mov	ecx, [rwc_num_channels]
		cmp	dword [rwc_bits_per_sample], 16
		jne	short .ba8
		shl	ecx, 1
.ba8:
		imul	ecx, [rwc_sample_rate]	; byte_rate
		mov	eax, [rwc_orig_bytes]
		xor	edx, edx
		div	ecx			; eax = total_sec
		test	eax, eax
		jnz	short .sec_ok
		inc	eax
.sec_ok:
		mov	ecx, eax
		mov	eax, [bytes_left]
		shl	eax, 3
		xor	edx, edx
		div	ecx
		test	eax, eax
		jnz	short .br_ok
		mov	eax, 192000
.br_ok:
		mov	[rwc_bit_rate], eax
		clc
		retn
.bad:
		stc
		retn

; ---------------------------------------------------------------------------
; rwc_decode_frame:
; In:  ESI = chunk_ptr, ECX = bytes_left, EDI = pcm16_out
; Out: [rwc_src_frame_size] = 8 + PayloadLen, [rwc_samples_output_size] = 4096/8192
; ---------------------------------------------------------------------------
rwc_decode_frame:
		cmp	ecx, 8
		jb	.err

		movzx	eax, word [esi]		; PayloadLen @ 0x00
		movzx	edx, word [esi+2]	; MidPayloadLen @ 0x02
		mov	[rwc_enc_m_len], edx

lea	ebx, [eax+8]
cmp	ebx, ecx
ja	.err
mov	[rwc_src_frame_size], ebx
mov	[rwc_chunk_ptr], esi
mov	[rwc_out_ptr], edi
add	esi, 8
cmp	dword [rwc_bits_per_sample], 8
je	short .dec_8bit
; --- 16-bit RWC (4096 bytes output) ---
cmp	dword [rwc_num_channels], 1
je	short .dec_16_mono
mov	dword [rwc_target_cnt], 1024
call	rwc_decode_mid_f32
mov	esi, [rwc_chunk_ptr]
add	esi, 8
add	esi, [rwc_enc_m_len]
mov	edi, rwc_side_buf
mov	dword [rwc_target_cnt], 256
call	rwc_decode_side_f32
mov	edi, [rwc_out_ptr]
mov	ecx, 256
call	rwc_merge_side_f32
mov	dword [rwc_samples_output_size], 4096
jmp	.ok
.dec_16_mono:
mov	dword [rwc_target_cnt], 2048
call	rwc_decode_side_f32
mov	dword [rwc_samples_output_size], 4096
jmp	short .ok
; --- 8-bit RWC (expanded to 16-bit signed PCM = 8192 bytes output) ---
.dec_8bit:
cmp	dword [rwc_num_channels], 1
je	short .dec_8_mono
mov	dword [rwc_target_cnt], 2048
call	rwc_decode_mid_f32
mov	esi, [rwc_chunk_ptr]
add	esi, 8
add	esi, [rwc_enc_m_len]
mov	edi, rwc_side_buf
mov	dword [rwc_target_cnt], 512
call	rwc_decode_side_f32
mov	edi, [rwc_out_ptr]
mov	ecx, 512
call	rwc_merge_side_f32
mov	dword [rwc_samples_output_size], 8192
jmp	short .ok
.dec_8_mono:
mov	dword [rwc_target_cnt], 4096
call	rwc_decode_side_f32
mov	dword [rwc_samples_output_size], 8192
.ok:
inc	dword [rwc_cur_chunk]
clc
retn
.err:
mov	dword [rwc_src_frame_size], 0
stc
retn

macro RECONSTRUCT_V2_F32
{
local .not_sm0, .sm2, .sm3, .add_p, .p_min, .pred_ok, .r_min, .r_ok
shl	edx, cl
mov	eax, [rwc_cur_sm]
test	eax, eax
jnz	short .not_sm0
mov	eax, ebx
jmp	short .pred_ok
.not_sm0:
mov	ecx, ebx
sub	ecx, ebp
cmp	eax, 2
je	short .sm2
ja	short .sm3
sar	ecx, 2
jmp	short .add_p
.sm2:
sar	ecx, 1
jmp	short .add_p
.sm3:
mov	eax, ecx
sar	eax, 2
sub	ecx, eax
.add_p:
lea	eax, [ebx + ecx]
cmp	eax, 32767
jle	short .p_min
mov	eax, 32767
.p_min:
cmp	eax, -32768
jge	short .pred_ok
mov	eax, -32768
.pred_ok:
add	eax, edx
cmp	eax, 32767
jle	short .r_min
mov	eax, 32767
.r_min:
cmp	eax, -32768
jge	short .r_ok
mov	eax, -32768
.r_ok:
mov	ebp, ebx
mov	ebx, eax
mov	ecx, [rwc_cur_sh]
}
macro DECODE_CH_F32 stride
{
local .sb_loop, .cnt_ok, .mode_1bit, .loop_1bit, .b1_ok
local .mode_2bit, .loop_2bit, .no_swap2, .mode_3bit, .grp3_loop
local .g3_ok, .s3_loop, .mode_4bit, .loop_4bit, .n4_hi, .loop_0bit, .done
lodsw
mov	[edi], ax
add	edi, stride
movsx	ebp, ax
lodsw
mov	[edi], ax
add	edi, stride
movsx	ebx, ax
movzx	eax, byte [esi]
mov	[rwc_sb_left], eax
add	esi, 2
mov	eax, [rwc_target_cnt]
sub	eax, 2
mov	[rwc_rem_samples], eax
.sb_loop:
cmp	dword [rwc_sb_left], 0
je	.done
dec	dword [rwc_sb_left]
movzx	eax, byte [esi]
inc	esi
mov	edx, eax
and	edx, 0Fh
mov	[rwc_cur_sh], edx
mov	edx, eax
shr	edx, 4
and	edx, 03h
mov	[rwc_cur_sm], edx
shr	eax, 6
mov	edx, 32
cmp	dword [rwc_rem_samples], 32
jnb	short .cnt_ok
mov	edx, [rwc_rem_samples]
.cnt_ok:
mov	[rwc_sb_cnt], edx
sub	[rwc_rem_samples], edx
mov	ecx, [rwc_cur_sh]
cmp	eax, 1
je	.mode_2bit
cmp	eax, 2
je	.mode_3bit
cmp	eax, 3
je	.mode_4bit
cmp	ecx, 15
jne	.mode_1bit
.loop_0bit:
xor	edx, edx
RECONSTRUCT_V2_F32
mov	[edi], ax
add	edi, stride
dec	dword [rwc_sb_cnt]
jnz	.loop_0bit
jmp	.sb_loop
.mode_1bit:
mov	eax, [esi]
bswap	eax
add	esi, 4
mov	[rwc_bit_buf], eax
.loop_1bit:
mov	eax, [rwc_bit_buf]
shl	eax, 1
mov	[rwc_bit_buf], eax
mov	edx, 1
jc	short .b1_ok
mov	edx, -1
.b1_ok:
RECONSTRUCT_V2_F32
mov	[edi], ax
add	edi, stride
dec	dword [rwc_sb_cnt]
jnz	.loop_1bit
jmp	.sb_loop
.mode_2bit:
mov	eax, [esi]
bswap	eax
mov	[rwc_bit_buf], eax
mov	eax, [esi + 4]
bswap	eax
mov	[rwc_bit_buf2], eax
add	esi, 8
mov	dword [rwc_bit_idx], 0
.loop_2bit:
cmp	dword [rwc_bit_idx], 16
jne	short .no_swap2
mov	eax, [rwc_bit_buf2]
mov	[rwc_bit_buf], eax
.no_swap2:
mov	edx, [rwc_bit_buf]
mov	eax, edx
shl	eax, 2
mov	[rwc_bit_buf], eax
sar	edx, 30
RECONSTRUCT_V2_F32
mov	[edi], ax
add	edi, stride
inc	dword [rwc_bit_idx]
dec	dword [rwc_sb_cnt]
jnz	.loop_2bit
jmp	.sb_loop
.mode_3bit:
mov	[rwc_tmp_ptr], esi
add	esi, 12
.grp3_loop:
mov	eax, [rwc_tmp_ptr]
movzx	edx, byte [eax]
shl	edx, 16
movzx	ecx, byte [eax + 1]
shl	ecx, 8
or	edx, ecx
movzx	ecx, byte [eax + 2]
or	edx, ecx
shl	edx, 8
add	dword [rwc_tmp_ptr], 3
mov	[rwc_bit_buf], edx
mov	ecx, [rwc_cur_sh]
mov	eax, 8
cmp	dword [rwc_sb_cnt], 8
jnb	short .g3_ok
mov	eax, [rwc_sb_cnt]
.g3_ok:
sub	[rwc_sb_cnt], eax
mov	[rwc_grp_cnt], eax
.s3_loop:
mov	edx, [rwc_bit_buf]
mov	eax, edx
shl	eax, 3
mov	[rwc_bit_buf], eax
sar	edx, 29
RECONSTRUCT_V2_F32
mov	[edi], ax
add	edi, stride
dec	dword [rwc_grp_cnt]
jnz	.s3_loop
cmp	dword [rwc_sb_cnt], 0
jnz	.grp3_loop
jmp	.sb_loop
.mode_4bit:
mov	[rwc_tmp_ptr], esi
add	esi, 16
mov	dword [rwc_bit_idx], 0
.loop_4bit:
mov	eax, [rwc_bit_idx]
mov	edx, eax
shr	eax, 1
add	eax, [rwc_tmp_ptr]
movsx	eax, byte [eax]
test	edx, 1
jz	short .n4_hi
shl	al, 4
.n4_hi:
sar	al, 4
movsx	edx, al
RECONSTRUCT_V2_F32
mov	[edi], ax
add	edi, stride
inc	dword [rwc_bit_idx]
dec	dword [rwc_sb_cnt]
jnz	.loop_4bit
jmp	.sb_loop
.done:
retn
}
rwc_decode_mid_f32:
DECODE_CH_F32 4
rwc_decode_side_f32:
DECODE_CH_F32 2
macro MERGE_ONE_F32 src
{
local .ml_min, .ml_ok, .mr_min, .mr_ok
mov	edx, src
sar	edx, 1
movsx	ecx, word [edi]
lea	eax, [ecx + edx]
cmp	eax, 32767
jle	short .ml_min
mov	eax, 32767
.ml_min:
cmp	eax, -32768
jge	short .ml_ok
mov	eax, -32768
.ml_ok:
mov	[edi], ax
mov	eax, ecx
sub	eax, edx
cmp	eax, 32767
jle	short .mr_min
mov	eax, 32767
.mr_min:
cmp	eax, -32768
jge	short .mr_ok
mov	eax, -32768
.mr_ok:
mov	[edi + 2], ax
add	edi, 4
}
rwc_merge_side_f32:
mov	esi, rwc_side_buf
mov	dword [rwc_rem_samples], ecx
.m4_loop:
movsx	ebx, word [esi]
add	esi, 2
cmp	dword [rwc_rem_samples], 1
je	short .last_s
movsx	edx, word [esi]
jmp	short .interp
.last_s:
mov	edx, ebx
.interp:
lea	eax, [ebx + edx]
sar	eax, 1
mov	[rwc_s2_tmp], eax
lea	eax, [ebx + eax]
sar	eax, 1
mov	[rwc_s1_tmp], eax
mov	eax, [rwc_s2_tmp]
lea	eax, [eax + edx]
sar	eax, 1
mov	[rwc_s3_tmp], eax
MERGE_ONE_F32 ebx
MERGE_ONE_F32 dword [rwc_s1_tmp]
MERGE_ONE_F32 dword [rwc_s2_tmp]
MERGE_ONE_F32 dword [rwc_s3_tmp]
dec	dword [rwc_rem_samples]
jnz	.m4_loop
retn

; ===========================================================================
; File Loading, Break Management & Exit
; ===========================================================================

set_break:
		sys	_break, end_of_bss
                mov	[stream_start], eax
                mov	[stream_pos], eax
		retn

open_and_mmap_the_file:
		sys	_open, rwc_file_name, 0
		jc	short .not_found

                mov     [hFile], eax
		sys	_seek, eax, 0, 2
		xor	edx, edx
		sys	_tell
		mov     [rwc_file_size], eax

		push	eax
		sys	_seek
		pop	eax

		add	eax, end_of_bss
		add	eax, 4096
		sys	_break, eax

		sys	_read, [hFile], [stream_start], [rwc_file_size]
		jc	short .read_error
		cmp	eax, edx
		jnb	short .ok
.read_error:
 		sys	_close
		stc
		retn
.ok:
                mov     [bytes_left], eax
		sys	_close
		inc	byte [file_count]
		retn
.not_found:
		mov	dword [hFile], -1
                retn

ExitProcess:
		call	set_text_mode
ExitP@:
		xor	ebx, ebx
ExitProcess@:
		sys	_exit

; ===========================================================================
; TRDOS 386 Audio System Functions & Seek-Table Fast F/B Seek
; ===========================================================================

detect_enable_audio_device:
.ac97:
        	sys	_audio, 0102h
		jc	short .sb16
		mov	byte [audio_hardware], 2

		sys	_audio, 0E00h
		mov	[dev_vendor], ebx
		mov	[bus_dev_fn], ecx
        	mov     [NAMBAR], dx
		mov	dword [NAMBAR], edx
		mov	[ac97_int_ln_reg], al

		sys	_audio, 0E01h
		and	al, 1
		mov	[vra], al
		retn
.sb16:
        	sys	_audio, 0101h
		jc	short .vt8233
		mov	byte [audio_hardware], 1

		sys	_audio, 0E00h
		mov	[audio_io_base], edx
		mov	[audio_intr], al
		retn
.vt8233:
		sys	_audio, 0103h
		jc	short .hda
		mov	byte [audio_hardware], 3
		retn
.hda:
		sys	_audio, 0104h
		jc	short .err
		mov	byte [audio_hardware], 4
		retn
.err:
		sys	_msg, txt_audio_nf_err, 255, 0Ch
		stc
		retn

txt_audio_nf_err: db 'Proper audio hardware not found!',0Dh,0Ah,0

audio_system_init:
		mov	eax, [rwc_samples_output_size]
		mov	byte [blocks], 1
		cmp	byte [audio_hardware], 1
		jne	short .bufaloc
		shl	byte [blocks], 2
		shl	eax, 2
.bufaloc:
		mov	[buffer_size], eax
		sys	_audio, 0200h, eax, sample_buffer
		jc	short .init_err

		mov	edi, sample_buffer
		shr	ecx, 2
		xor	eax, eax
		rep	stosd

		inc	byte [init_level]

		sys	_audio, 0301h, 0, audio_callback
		jc	short .init_err

		inc	byte [init_level]

		mov	al, [volume_level]
		jmp	SetMasterVolume@

.init_err:
init_error:
		call	set_text_mode
		sys	_msg, txt_audio_init_err, 255, 0Ch
                stc
		retn

txt_audio_init_err: db 'Audio hardware initialization error!',0Dh,0Ah,0

audio_callback:
		mov	byte [srb], 1
                call	try_enqueue_all_blocks
		sys	_rele
		mov	ebx, -1
		sys	_exit

audio_f_stop:
		mov	byte [stopped], 2
		sys	_audio, 0700h
		sys	_audio, 0900h
		sys	_audio, 0A00h
		retn

audio_f_pause:
		mov	byte [stopped], 1
		sys	_audio, 0500h
		retn

audio_f_play:
		mov	byte [stopped], 0
		sys	_audio, 0600h
		retn

SetMasterVolume:
		mov	[volume_level], al
SetMasterVolume@:
		mov	ah, 31
		sub	ah, al
		mov	al, ah
		sys	_audio, 0B00h, eax
		retn

rwc_cast_to_speaker:
		mov	ebx, [rwc_num_channels]
		dec	ebx
		or	bl, 2			; 16-bit PCM output
		mov	ecx, [rwc_sample_rate]
		mov	bh, 4

rwc_cast_to_speaker_@:
		push	ebx
		sys	_audio, 1001h
		sys	_audio, 1000h
		pop	ebx
		sys	_audio
		mov	byte [srb], 0

.playback_lop:
		cmp	byte [stopped], 0
		jna	short .pb_l_@

		call	checkUpdateEvents
		jc	.playback_end

		cmp	byte [command], 'N'
		je	short .playback_end
		cmp	byte [command], 'P'
		je	short .playback_end

		mov	bx, 0C30h
		call	display_indicator
		jmp	short .playback_lop
.pb_l_@:
		xor	eax, eax
		cmp	[bytes_left], eax
		jnz	short .playback_next
		cmp	byte [num_enqueued_frames], al
                jz	short .playback_end
.playback_next:
		mov	[num_enqueued_frames], al
		cmp	byte [srb], 1
		jb	short .pb_l_@@

		mov	[srb], al

		mov	bl, [counter]
		inc	byte [counter]
		and	bl, 7
		jnz	short .playback_lop

		cmp	byte [interpolation], 0
		ja	short .interpolated
		mov	bh, 0Ch
.indicator:
		mov	bl, [half_buffer]
		xor	byte [half_buffer], 1
		add	bl, '1'
		call	display_indicator
		jmp	.playback_lop

.interpolated:
		mov	bh, 01h
		jmp	short .indicator

.pb_l_@@:
		call	checkUpdateEvents
		jc	short .playback_end
		jmp	.playback_lop

.playback_end:
		mov	bx, 0C30h
		call	display_indicator
		sys	_audio, 0700h
		retn

display_indicator:
		mov	ebp, 14
		mov	edi, [LFB_ADDR]
		movzx	esi, bl
		shl	esi, 4
		add	esi, fontbuff2
.tL0_1:
		mov	edx, 8
		mov	ah, [esi]
.tL0_2:
		mov	al, bh
		shl	ah, 1
		jnc	short .tL0_3
		mov	al, 0Eh
.tL0_3:
		stosb
		dec	edx
		jnz	short .tL0_2
		dec	ebp
		jz	short .tL0_4
		add	edi, 640-8
		inc	esi
		jmp	short .tL0_1
.tL0_4:
		retn

try_enqueue_all_blocks:
		pusha
 		mov	edi, sample_buffer
		jmp	short try_enqueue_all_blocks_@
teab_next_block:
                cmp	dword [bytes_left], 0
                jle	short teab_enqueue_done
		mov	edi, [rwc_out_ptr]
		add	edi, [rwc_samples_output_size]

try_enqueue_all_blocks_@:
		mov	esi, [stream_pos]
		mov	ecx, [bytes_left]
		call	rwc_decode_frame
		jc	short teab_enqueue_done
		mov	eax, [rwc_src_frame_size]
		test	eax, eax
		jz	short teab_enqueue_done
		add	[stream_pos], eax
		sub	[bytes_left], eax

		inc	byte [num_enqueued_frames]
		mov	al, [num_enqueued_frames]
		cmp	al, [blocks]
		jb	short teab_next_block
teab_rtn:
		popa
		retn
teab_enqueue_done:
                mov	dword [bytes_left], 0
		jmp	short teab_rtn

; ---------------------------------------------------------------------------
; Non-VRA AC'97 48 kHz Conversion & Interpolation
; ---------------------------------------------------------------------------

audio_system_init_x:
		mov	ecx, [rwc_samples_output_size]
		mov	eax, ecx

		cmp	byte [interpolation], 2
		jnb	short .chk_sample_rate

		shl	eax, 1
		mov	ebx, convert_to_stereo
.set_sizes:
.set_sizes_@:
		mov	[conversion], ebx
		mov	[loadsize], ecx
		mov	[buffer_size], eax
		jmp	.asix_@

.chk_sample_rate:
		mov	eax, [rwc_sample_rate]
.chk_44khz:
		cmp	eax, 44100
		jne	short .chk_32khz
		mov	eax, 25
		mov	ebx, load_44khz_stereo_16_bit
		cmp	byte [rwc_num_channels], 1
		jne	short .chk_44khz_2
		mov	ebx, load_44khz_mono_16_bit
		jmp	short .chk_44khz_3
.chk_44khz_3:
		shl	eax, 1
.chk_44khz_2:
		mov	ebp, 23
		mul	ecx
		div	ebp
		jmp	short .set_sizes
.chk_32khz:
		cmp	eax, 32000
		jne	short .chk_24khz
		mov	eax, 3
		mov	ebx, load_32khz_stereo_16_bit
		cmp	byte [rwc_num_channels], 1
		jne	short .chk_32khz_2
		mov	ebx, load_32khz_mono_16_bit
		shl	eax, 1
.chk_32khz_2:
		mul	ecx
		shr	eax, 1
		jmp	.set_sizes
.chk_24khz:
		cmp	eax, 24000
		jne	short .chk_22khz
		mov	eax, ecx
		mov	ebx, load_24khz_stereo_16_bit
		cmp	byte [rwc_num_channels], 1
		jne	short .chk_24khz_2
		mov	ebx, load_24khz_mono_16_bit
		shl	eax, 1
.chk_24khz_2:
		shl	eax, 1
		jmp	.set_sizes_@
.chk_22khz:
		cmp	eax, 22050
		jne	short .chk_16khz
		mov	eax, 37
		mov	ebx, load_22khz_stereo_16_bit
		cmp	byte [rwc_num_channels], 1
		jne	short .chk_22khz_2
		mov	ebx, load_22khz_mono_16_bit
		shl	eax, 1
.chk_22khz_2:
		mov	ebp, 17
		mul	ecx
		div	ebp
		jmp	.set_sizes_@
.chk_16khz:
		cmp	eax, 16000
		jne	short .chk_11khz
		mov	eax, ecx
		shl	eax, 1
		add	eax, ecx
		mov	ebx, load_16khz_stereo_16_bit
		cmp	byte [rwc_num_channels], 1
		jne	short .chk_16khz_2
		mov	ebx, load_16khz_mono_16_bit
		shl	eax, 1
.chk_16khz_2:
		jmp	.set_sizes_@
.chk_11khz:
		cmp	eax, 11025
		jne	short .chk_8khz
		mov	eax, 74
		mov	ebx, load_11khz_stereo_16_bit
		cmp	byte [rwc_num_channels], 1
		jne	short .chk_11khz_2
		mov	ebx, load_11khz_mono_16_bit
		shl	eax, 1
.chk_11khz_2:
		mov	ebp, 17
		mul	ecx
		div	ebp
		jmp	.set_sizes_@
.chk_8khz:
		cmp	eax, 8000
		jne	short .chk_12khz
		mov	eax, 6
		mov	ebx, load_8khz_stereo_16_bit
		cmp	byte [rwc_num_channels], 1
		jne	short .chk_8khz_2
		mov	ebx, load_8khz_mono_16_bit
		shl	eax, 1
.chk_8khz_2:
		mul	ecx
		jmp	.set_sizes_@
.chk_12khz:
		cmp	eax, 12000
		jne	short .vra_needed
		mov	eax, ecx
		mov	ebx, load_12khz_stereo_16_bit
		cmp	byte [rwc_num_channels], 1
		jne	short .chk_12khz_2
		mov	ebx, load_12khz_mono_16_bit
		shl	eax, 1
.chk_12khz_2:
		shl	eax, 2
		jmp	.set_sizes_@

.vra_needed:
		pop	eax
.vra_err:
		sys	_msg, msg_no_vra, 255, 0Fh
		jmp	ExitProcess

.asix_@:
		sys	_audio, 0200h, [buffer_size], sample_buffer
		jc	short .init_err

		mov	edi, sample_buffer
		add	ecx, 3
		shr	ecx, 2
		xor	eax, eax
		rep	stosd

		inc	byte [init_level]

		sys	_audio, 0301h, 0, audio_callback_x
		jc	short .init_err

		inc	byte [init_level]

		mov	al, [volume_level]
		jmp	SetMasterVolume@

.init_err:
		jmp	init_error

rwc_cast_to_speaker_x:
		mov	ebx, 0403h
		mov	ecx, 48000
		cmp	byte [vra], 1
		jb	short .jmpto@
		mov	ecx, [rwc_sample_rate]
.jmpto@:
		jmp	rwc_cast_to_speaker_@

try_enqueue_all_blocks_x:
		pusha
 		mov	edi, decoding_buffer
		cmp	dword [bytes_left], 0
		jle	short .enqueue_done
		mov	esi, [stream_pos]
		mov	ecx, [bytes_left]
		call	rwc_decode_frame
		jc	short .enqueue_done
		mov	eax, [rwc_src_frame_size]
		test	eax, eax
		jz	short .enqueue_done
		add	[stream_pos], eax
		sub	[bytes_left], eax

		call	dword [conversion]
		inc	byte [num_enqueued_frames]
.rtn:
		popa
		retn
.enqueue_done:
		mov	dword [bytes_left], 0
		jmp	short .rtn

audio_callback_x:
		mov	byte [srb], 1
		call	try_enqueue_all_blocks_x
		sys	_rele
		mov	ebx, -1
		sys	_exit

convert_to_stereo:
	mov	esi, decoding_buffer
	mov	edi, sample_buffer
	mov	ecx, [loadsize]
	shr	ecx, 1
cts_1:
	lodsw
	stosw
	stosw
	loop	cts_1
cts_2:
	mov	ecx, [buffer_size]
	add	ecx, sample_buffer
	sub	ecx, edi
	jna	short cts_3
	xor	eax, eax
	rep	stosb
cts_3:
	retn

; =============== S U B R O U T I N E =======================================

; --------------------------------------------------------
; 13/01/2025
; --------------------------------------------------------

; 25/02/2025 - mp3play8.s
; 20/02/2025 - mp3play7.s
; 17/02/2025 - tmp3play.s
;	16bit stereo or 16bit mono playback	
; 13/01/2025 - mp3player modifications (mp3play3.s)
; 07/12/2024 - playwav9.s
; 01/12/2024 - ac97play.s
; 29/05/2024
; 26/11/2023
; 25/11/2023 - playwav6.s (32 bit registers, TRDOS 386 adaption)
; 15/11/2023 - PLAYWAV5.COM, ich_wav5.asm
; 14/11/2023
; 13/11/2023 - Erdogan Tan - (VRA, sample rate conversion)
; --------------------------------------------------------

;;Note:	At the end of every buffer load,
;;	during buffer switch/swap, there will be discontinuity
;;	between the last converted sample and the 1st sample
;;	of the next buffer.
;;	(like as a dot noises vaguely between normal sound samples)
;;	-To avoid this defect, the 1st sample of
;;	the next buffer may be read from the wav file but
;;	the file pointer would need to be set to 1 sample back
;;	again via seek system call. Time comsumption problem! -
;;
;;	Erdogan Tan - 15/11/2023
;;
;;	((If entire wav data would be loaded at once.. conversion
;;	defect/noise would disappear.. but for DOS, to keep
;;	64KB buffer limit is important also it is important
;;	for running under 1MB barrier without HIMEM.SYS or DPMI.
;;	I have tested this program by using 2-30MB wav files.))
;;
;;	Test Computer:	ASUS desktop/mainboard, M2N4-SLI, 2010.
;;			AMD Athlon 64 X2 2200 MHZ CPU.
;;		       	NFORCE4 (CK804) AC97 audio hardware.
;;			Realtek ALC850 codec.
;;		       	Retro DOS v4.2 (MSDOS 6.22) operating system.

; =============== S U B R O U T I N E =======================================

load_8khz_mono_16_bit:
	; 13/01/2025 (mp3play3.s)
	mov	esi, decoding_buffer ; (contains 8bit stereo samples)
	mov	edi, sample_buffer ; wav output buffer
	mov	ecx, [loadsize]
	; 13/01/2025
	shr	ecx, 1	; word count
lff8m2_1:
	lodsw
	stosw		; original sample (left channel)
	stosw		; original sample (right channel)
	add	ah, 80h	; convert sound level to 0-65535 format
	mov	[previous_val], ax
	xor	eax, eax
	dec	ecx
	jz	short lff8m2_2
	mov	ax, [esi]
lff8m2_2:
	add	ah, 80h ; convert sound level to 0-65535 format
	mov	ebp, eax	; [next_val]
	add	ax, [previous_val]
	rcr	ax, 1
	mov	edx, eax ; this is interpolated middle (3th) sample
	add	ax, [previous_val]
	rcr	ax, 1	; this is temporary interpolation value
	mov	ebx, eax 		
	add	ax, [previous_val]
	rcr	ax, 1
	sub	ah, 80h	; -32768 to +32767 format again
	stosw		; this is 1st interpolated sample (L)
	stosw		; this is 1st interpolated sample (R)
	mov	eax, ebx
	add	ax, dx
	rcr	ax, 1
	sub	ah, 80h
	stosw		; this is 2nd interpolated sample (L)
	stosw		; this is 2nd interpolated sample (R)
	mov	eax, edx
	sub	ah, 80h	; -32768 to +32767 format again
	stosw		; this is middle (3th) interpolated sample (L)
	stosw		; this is middle (3th) interpolated sample (R)
	mov	eax, ebp
	add	ax, dx
	rcr	ax, 1
	mov	ebx, eax ; this is temporary interpolation value
	add	ax, dx
	rcr	ax, 1
	sub	ah, 80h
	stosw		; this is 4th interpolated sample (L)
	stosw		; this is 4th interpolated sample (R)
	mov	eax, ebp
	add	ax, bx
	rcr	ax, 1
	sub	ah, 80h	; -32768 to +32767 format again
	stosw		; this is 5th interpolated sample (L)
	stosw		; this is 5th interpolated sample (R)
	; 8 kHZ mono to 48 kHZ stereo conversion of the sample is OK
	or	ecx, ecx
	jnz	lff8m2_1
	;jmp	lff8m2_3
	; 17/02/2025
	jmp	lff8_3

; =============== S U B R O U T I N E =======================================

load_8khz_stereo_16_bit:
	; 13/01/2025 (mp3play3.s)
	mov	esi, decoding_buffer ; (contains 8bit stereo samples)
	mov	edi, sample_buffer ; wav output buffer
	mov	ecx, [loadsize]
	; 13/01/2025
	shr	ecx, 2	; dword count
lff8s2_1:
	lodsw
	stosw		; original sample (L)
	; 15/11/2023
	add	ah, 80h	; convert sound level to 0-65535 format
	mov	[previous_val_l], ax
	lodsw
	stosw		; original sample (R)
	add	ah, 80h	; convert sound level to 0-65535 format
	mov	[previous_val_r], ax
	xor	edx, edx
	xor	eax, eax
	; 16/11/2023
	dec	ecx
	jz	short lff8s2_2
	mov	ax, [esi]
	mov	dx, [esi+2]
lff8s2_2:
	add	ah, 80h	; convert sound level to 0-65535 format
	mov	[next_val_l], ax
	add	dh, 80h	; convert sound level to 0-65535 format
	mov	[next_val_r], dx
	add	ax, [previous_val_l]
	rcr	ax, 1
	mov	edx, eax ; this is interpolated middle (3th) sample (L)
	add	ax, [previous_val_l]
	rcr	ax, 1	
	mov	ebx, eax ; this is temporary interpolation value (L)
	add	ax, [previous_val_l]
	rcr	ax, 1
	sub	ah, 80h	; -32768 to +32767 format again
	stosw		; this is 1st interpolated sample (L)
	mov	ax, [next_val_r]
	add	ax, [previous_val_r]
	rcr	ax, 1
	mov	ebp, eax ; this is interpolated middle (3th) sample (R)
	add	ax, [previous_val_r]
	rcr	ax, 1
	push	eax ; *	; this is temporary interpolation value (R)
	add	ax, [previous_val_r]
	rcr	ax, 1
	sub	ah, 80h
	stosw		; this is 1st interpolated sample (R)
	mov	eax, ebx
	add	ax, dx
	rcr	ax, 1
	sub	ah, 80h	; -32768 to +32767 format again
	stosw		; this is 2nd interpolated sample (L)
	pop	eax ; *
	add	ax, bp
	rcr	ax, 1
	sub	ah, 80h
	stosw 		; this is 2nd interpolated sample (R)
	mov	eax, edx
	sub	ah, 80h
	stosw		; this is middle (3th) interpolated sample (L)
	mov	eax, ebp
	sub	ah, 80h	; -32768 to +32767 format again
	stosw		; this is middle (3th) interpolated sample (R)
	mov	ax, [next_val_l]
	add	ax, dx
	rcr	ax, 1
	mov	ebx, eax ; this is temporary interpolation value (L)
	add	ax, dx
	rcr	ax, 1
	sub	ah, 80h
	stosw		; this is 4th interpolated sample (L)
	mov	ax, [next_val_r]
	add	ax, bp
	rcr	ax, 1
	push	eax ; ** ; this is temporary interpolation value (R)
	add	ax, bp
	rcr	ax, 1
	sub	ah, 80h
	stosw		; this is 4th interpolated sample (R)
	mov	ax, [next_val_l]
	add	ax, bx
	rcr	ax, 1
	sub	ah, 80h	; -32768 to +32767 format again
	stosw		; this is 5th interpolated sample (L)
	pop	eax ; **
	add	ax, [next_val_r]
	rcr	ax, 1
	sub	ah, 80h
	stosw		; this is 5th interpolated sample (R)
	; 8 kHZ stereo to 48 kHZ stereo conversion of the sample is OK
	jecxz	lff8_s2_9
	jmp	lff8s2_1
lff8_s2_9:
	;jmp	lff8s2_3
	; 17/02/2025
	jmp	lff8_3

; =============== S U B R O U T I N E =======================================

load_16khz_mono_16_bit:
	; 13/01/2025 (mp3play3.s)
	mov	esi, decoding_buffer ; (contains 8bit stereo samples)
	mov	edi, sample_buffer ; wav output buffer
	mov	ecx, [loadsize]
	; 13/01/2025
	shr	ecx, 1	; word count
lff16m2_1:
	lodsw
	stosw		; original sample (left channel)
	stosw		; original sample (right channel)
	add	ah, 80h ; convert sound level 0 to 65535 format
	;mov	[previous_val], ax
	mov	ebx, eax
	xor	eax, eax
	dec	ecx
	jz	short lff16m2_2
	mov	ax, [esi]
lff16m2_2:
	add	ah, 80h ; convert sound level 0 to 65535 format
	mov	ebp, eax	; [next_val]
	;add	ax, [previous_val]
	add	ax, bx
	rcr	ax, 1
	mov	edx, eax ; this is temporary interpolation value
	;add	ax, [previous_val]
	add	ax, bx
	rcr	ax, 1
	sub	ah, 80h	; -32768 to +32767 format again
	stosw		; this is 1st interpolated sample (L)
	stosw		; this is 1st interpolated sample (R)
	mov	eax, ebp
	add	ax, dx
	rcr	ax, 1
	sub	ah, 80h	; -32768 to +32767 format again
	stosw		; this is 2nd interpolated sample (L)
	stosw		; this is 2nd interpolated sample (R)
	; 16 kHZ mono to 48 kHZ stereo conversion of the sample is OK
	or	ecx, ecx
	jnz	short lff16m2_1
	;jmp	lff16m2_3
	; 17/02/2025
	jmp	lff16_3

; =============== S U B R O U T I N E =======================================

load_16khz_stereo_16_bit:
	; 13/01/2025 (mp3play3.s)
	mov	esi, decoding_buffer ; (contains 8bit stereo samples)
	mov	edi, sample_buffer ; wav output buffer
	mov	ecx, [loadsize]
	; 13/01/2025
	shr	ecx, 2	; dword count
lff16s2_1:
	lodsw
	stosw		; original sample (L)
	add	ah, 80h	; convert sound level 0 to 65535 format
	mov	[previous_val_l], ax
	lodsw
	stosw		; original sample (R)
	add	ah, 80h	; convert sound level 0 to 65535 format
	mov	[previous_val_r], ax
	xor	edx, edx
	xor	eax, eax
	; 16/11/2023
	dec	ecx
	jz	short lff16s2_2
	mov	ax, [esi]
	mov	dx, [esi+2]
lff16s2_2:
	add	ah, 80h	; convert sound level 0 to 65535 format
	;mov	[next_val_l], ax
	mov	ebp, eax
	add	dh, 80h	; convert sound level 0 to 65535 format
	mov	[next_val_r], dx
	add	ax, [previous_val_l]
	rcr	ax, 1
	mov	edx, eax ; this is temporary interpolation value (L)
	add	ax, [previous_val_l]
	rcr	ax, 1
	sub	ah, 80h ; -32768 to +32767 format again
	stosw		; this is 1st interpolated sample (L)
	mov	ax, [next_val_r]
	add	ax, [previous_val_r]
	rcr	ax, 1
	mov	ebx, eax ; this is temporary interpolation value (R)
	add	ax, [previous_val_r]
	rcr	ax, 1
	sub	ah, 80h	; -32768 to +32767 format again
	stosw		; this is 1st interpolated sample (R)
	;mov	ax, [next_val_l]
	mov	eax, ebp
	add	ax, dx
	rcr	ax, 1
	sub	ah, 80h	; -32768 to +32767 format again
	stosw		; this is 2nd interpolated sample (L)
	mov	ax, [next_val_r]
	add	ax, bx
	rcr	ax, 1
	sub	ah, 80h	; -32768 to +32767 format again
	stosw 		; this is 2nd interpolated sample (R)
	
	; 16 kHZ stereo to 48 kHZ stereo conversion of the sample is OK
	or	ecx, ecx
	jnz	lff16s2_1
	;jmp	lff16s2_3
	; 17/02/2025
	jmp	lff16_3

; =============== S U B R O U T I N E =======================================

load_24khz_mono_16_bit:
	; 30/01/2025
	; 13/01/2025 (mp3play3.s)
	mov	esi, decoding_buffer ; (contains 8bit stereo samples)
	mov	edi, sample_buffer ; wav output buffer
	mov	ecx, [loadsize]
	; 13/01/2025
	shr	ecx, 1	; word count
lff24m2_1:
	lodsw
	stosw		; original sample (left channel)
	stosw		; original sample (right channel)
	add	ah, 80h ; convert sound level 0 to 65535 format
	;mov	[previous_val], ax
	;mov	ebx, eax
	;xor	eax, eax
	xor	ebx, ebx
	dec	ecx
	jz	short lff24m2_2
	;mov	ax, [esi]
	mov	bx, [esi]
lff24m2_2:
	; 30/01/2025
	add	bh, 80h ; convert sound level 0 to 65535 format
	;add	ah, 80h
	;mov	ebp, eax	; [next_val]
	;add	ax, [previous_val]
	; ax = [previous_val]
	; bx = [next_val]
	add	ax, bx
	rcr	ax, 1
	sub	ah, 80h	; -32768 to +32767 format again
	stosw		; this is interpolated sample (L)
	stosw		; this is interpolated sample (R)
	; 24 kHZ mono to 48 kHZ stereo conversion of the sample is OK
	or	ecx, ecx
	jnz	short lff24m2_1
	jmp	lff24_3

; =============== S U B R O U T I N E =======================================

load_24khz_stereo_16_bit:
	; 13/01/2025 (mp3play3.s)
	mov	esi, decoding_buffer ; (contains 8bit stereo samples)
	mov	edi, sample_buffer ; wav output buffer
	mov	ecx, [loadsize]
	; 13/01/2025
	shr	ecx, 2	; dword count
lff24s2_1:
	lodsw
	stosw		; original sample (L)
	add	ah, 80h	; convert sound level 0 to 65535 format
	mov	[previous_val_l], ax
	lodsw
	stosw		; original sample (R)
	add	ah, 80h	; convert sound level 0 to 65535 format
	;mov	[previous_val_r], ax
	mov	ebx, eax
	xor	edx, edx
	xor	eax, eax
	; 16/11/2023
	dec	ecx
	jz	short lff24s2_2
	mov	ax, [esi]
	mov	dx, [esi+2]
lff24s2_2:
	add	ah, 80h	; convert sound level 0 to 65535 format
	;;mov	[next_val_l], ax
	;mov	ebp, eax
	add	dh, 80h	; convert sound level 0 to 65535 format
	;mov	[next_val_r], dx
	add	ax, [previous_val_l]
	rcr	ax, 1
	sub	ah, 80h ; -32768 to +32767 format again
	stosw		; this is interpolated sample (L)
	;mov	ax, [next_val_r]
	mov	eax, edx
	;add	ax, [previous_val_r]
	add	ax, bx
	rcr	ax, 1
	sub	ah, 80h	; -32768 to +32767 format again
	stosw		; this is interpolated sample (R)
	
	; 24 kHZ stereo to 48 kHZ stereo conversion of the sample is OK
	or	ecx, ecx
	jnz	short lff24s2_1
	jmp	lff24_3

; =============== S U B R O U T I N E =======================================

load_32khz_mono_16_bit:
	; 13/01/2025 (mp3play3.s)
	mov	esi, decoding_buffer ; (contains 8bit stereo samples)
	mov	edi, sample_buffer ; wav output buffer
	mov	ecx, [loadsize]
	; 13/01/2025
	shr	ecx, 1	; word count
lff32m2_1:
	lodsw
	stosw		; original sample (left channel)
	stosw		; original sample (right channel)
	add	ah, 80h ; convert sound level 0 to 65535 format
	;mov	[previous_val], ax
	;mov	ebx, eax
	;xor	eax, eax
	xor	ebx, ebx
	dec	ecx
	jz	short lff32m2_2
	;mov	ax, [esi]
	mov	bx, [esi]
lff32m2_2:
	;add	ah, 80h ; convert sound level 0 to 65535 format
	;mov	ebp, eax	; [next_val]
	;add	ax, [previous_val]
	; ax = [previous_val]
	; bx = [next_val]
	add	ax, bx
	rcr	ax, 1
	sub	ah, 80h	; -32768 to +32767 format again
	stosw		; this is interpolated sample (L)
	stosw		; this is interpolated sample (R)

	; different than 8-16-24 kHZ !
	; 'original-interpolated-original' trio samples 
	jecxz	lff32m2_3

	lodsw
	stosw		; original sample (left channel)
	stosw		; original sample (right channel)

	; 32 kHZ mono to 48 kHZ stereo conversion of the sample is OK
	dec	ecx
	jnz	short lff32m2_1
lff32m2_3:
	jmp	lff32_3

; =============== S U B R O U T I N E =======================================

load_32khz_stereo_16_bit:
	; 13/01/2025 (mp3play3.s)
	mov	esi, decoding_buffer ; (contains 8bit stereo samples)
	mov	edi, sample_buffer ; wav output buffer
	mov	ecx, [loadsize]
	; 13/01/2025
	shr	ecx, 2	; dword count
lff32s2_1:
	lodsw
	stosw		; original sample (L)
	add	ah, 80h	; convert sound level 0 to 65535 format 
	mov	[previous_val_l], ax
	lodsw
	stosw		; original sample (R)
	add	ah, 80h	; convert sound level 0 to 65535 format 
	;mov	[previous_val_r], ax
	mov	ebx, eax
	xor	edx, edx
	xor	eax, eax
	; 16/11/2023
	dec	ecx
	jz	short lff32s2_2
	mov	ax, [esi]
	mov	dx, [esi+2]
lff32s2_2:
	add	ah, 80h	; convert sound level 0 to 65535 format
	;;mov	[next_val_l], ax
	;mov	ebp, eax
	add	dh, 80h	; convert sound level 0 to 65535 format
	;mov	[next_val_r], dx
	add	ax, [previous_val_l]
	rcr	ax, 1
	sub	ah, 80h ; -32768 to +32767 format again
	stosw		; this is interpolated sample (L)
	;mov	ax, [next_val_r]
	mov	eax, edx
	;add	ax, [previous_val_r]
	add	ax, bx
	rcr	ax, 1
	sub	ah, 80h	; -32768 to +32767 format again
	stosw		; this is interpolated sample (R)

	; different than 8-16-24 kHZ !
	; 'original-interpolated-original' trio samples
	jecxz	lff32s2_3

	lodsw
	stosw	; original sample (L)
	lodsw
	stosw	; original sample (R)
	
	; 32 kHZ stereo to 48 kHZ stereo conversion of the sample is OK
	dec	ecx
	jnz	short lff32s2_1
lff32s2_3:
	jmp	lff32_3

; =============== S U B R O U T I N E =======================================

load_22khz_mono_16_bit:
	; 13/01/2025 (mp3play3.s)
	mov	esi, decoding_buffer ; (contains 8bit stereo samples)
	mov	edi, sample_buffer ; wav output buffer
	mov	ecx, [loadsize]
	; 13/01/2025
	shr	ecx, 1	; word count
lff22m2_9:
	mov	ebp, 5	; interpolation (one step) loop count
	mov	byte [faz], 3  ; 3 steps/phases
lff22m2_1:
	; 3:2:2:2:2:2::3:2:2:2:2::3:2:2:2:2:2  ; 37/17
	lodsw
	xor	edx, edx
	dec	ecx
	jz	short lff22m2_2_1
	mov	dx, [esi]
lff22m2_2_1:	
	; ax = [previous_val]
	; dx = [next_val]
	call	interpolating_3_16bit_mono ; 1 of 17
	jecxz	lff22m2_3
lff22m2_2_2:
	lodsw
	xor	edx, edx
	dec	ecx
	jz	short lff22m2_2_3
	mov	dx, [esi]
lff22m2_2_3:
 	call	interpolating_2_16bit_mono ; 2 of 17 .. 6 of 17
	jecxz	lff22m2_3
	dec	ebp
	jnz	short lff22m2_2_2

	mov	al, [faz]
	dec	al
	jz	short lff22m2_9
	dec	byte [faz]
	mov	ebp, 4
	dec	al
	jnz	short lff22m2_1 ; 3:2:2:2:2 ; 7-11 of 17
	inc	ebp ; 5
	jmp	short lff22m2_1 ; 3:2:2:2:2:2 ; 12-17 of 17

lff22m2_3:
lff22s2_3:
	jmp	lff22_3	; padfill
		; (put zeros in the remain words of the buffer)

; =============== S U B R O U T I N E =======================================

load_22khz_stereo_16_bit:
	; 13/01/2025 (mp3play3.s)
	mov	esi, decoding_buffer ; (contains 8bit stereo samples)
	mov	edi, sample_buffer ; wav output buffer
	mov	ecx, [loadsize]
	; 13/01/2025
	shr	ecx, 2	; dword count
lff22s2_9:
	mov	ebp, 5	; interpolation (one step) loop count
	mov	byte [faz], 3  ; 3 steps/phase
lff22s2_1:
	; 3:2:2:2:2:2::3:2:2:2:2::3:2:2:2:2:2  ; 37/17
	lodsw
	mov	ebx, eax
	lodsw
	mov	edx, [esi]
	mov	[next_val_l], dx
	; 26/11/2023
	shr	edx, 16
	dec	ecx
	jnz	short lff22s2_2_1
	xor	edx, edx ; 0
	mov	[next_val_l], dx
lff22s2_2_1:
	; bx = [previous_val_l]
	; ax = [previous_val_r]
	; [next_val_l]
	; dx = [next_val_r]
	call	interpolating_3_16bit_stereo ; 1 of 17 
	jecxz	lff22s2_3
lff22s2_2_2:
	lodsw
	mov	ebx, eax
	lodsw
	mov	edx, [esi]
	mov	[next_val_l], dx
	; 26/11/2023
	shr	edx, 16
	dec	ecx
	jnz	short lff22s2_2_3
	xor	edx, edx ; 0
	mov	[next_val_l], dx
lff22s2_2_3:
 	call	interpolating_2_16bit_stereo ; 2 of 17 .. 6 of 17
	jecxz	lff22s2_2_4

	dec	ebp
	jnz	short lff22s2_2_2

	mov	al, [faz]
	dec	al
	jz	short lff22s2_9
	dec	byte [faz]
	mov	ebp, 4
	dec	al
	jnz	short lff22s2_1 ; 3:2:2:2:2 ; 7-11 of 17
	inc	ebp ; 5
	jmp	short lff22s2_1 ; 3:2:2:2:2:2 ; 12-17 of 17

lff22s2_2_4:
	; 26/11/2023
	jmp	lff22_3	; padfill

; =============== S U B R O U T I N E =======================================

load_11khz_mono_16_bit:
	; 13/01/2025 (mp3play3.s)
	mov	esi, decoding_buffer ; (contains 8bit stereo samples)
	mov	edi, sample_buffer ; wav output buffer
	mov	ecx, [loadsize]
	; 13/01/2025
	shr	ecx, 1	; word count
lff11m2_9:
	mov	ebp, 6	; interpolation (one step) loop count
lff11m2_1:
	; 5:4:4::5:4:4::5:4:4::5:4:4::5:4:4::5:4  ; 74/17
	lodsw
	xor	edx, edx
	dec	ecx
	jz	short lff11m2_2_1
	mov	dx, [esi]
lff11m2_2_1:	
	; ax = [previous_val]
	; dx = [next_val]
	call	interpolating_5_16bit_mono
	jecxz	lff11m2_3
lff11m2_2_2:
	lodsw
	xor	edx, edx
	dec	ecx
	jz	short lff11m2_2_3
	mov	dx, [esi]
lff11m2_2_3:
 	call	interpolating_4_16bit_mono
	jecxz	lff11m2_3

	dec	ebp
	jz	short lff11m2_9

	lodsw
	xor	edx, edx
	dec	ecx
	jz	short lff11m2_2_4
	mov	dx, [esi]
lff11m2_2_4:
 	call	interpolating_4_16bit_mono
	jecxz	lff11m2_3
	jmp	short lff11m2_1

lff11m2_3:
	jmp	lff11_3	; padfill
		; (put zeros in the remain words of the buffer)

; =============== S U B R O U T I N E =======================================

load_11khz_stereo_16_bit:
	; 13/01/2025 (mp3play3.s)
	mov	esi, decoding_buffer ; (contains 8bit stereo samples)
	mov	edi, sample_buffer ; wav output buffer
	mov	ecx, [loadsize]
	; 13/01/2025
	shr	ecx, 2	; dword count
lff11s2_9:
	mov	ebp, 6	; interpolation (one step) loop count
lff11s2_1:
	; 5:4:4::5:4:4::5:4:4::5:4:4::5:4:4::5:4  ; 74/17
	lodsw
	mov	ebx, eax
	lodsw
	mov	edx, [esi]
	; 15/01/2025
	;mov	[next_val_l], edx
	; 26/11/2023
	;shr	edx, 16
	;mov	[next_val_r], dx
	dec	ecx
	jnz	short lff11s2_2_1
	xor	edx, edx ; 0
	;mov	[next_val_l], dx
	;mov	[next_val_r], dx
lff11s2_2_1:
	; bx = [previous_val_l]
	; ax = [previous_val_r]
	; [next_val_l]
	; dx = [next_val_r]
	;;;
	; 15/01/2025 (BugFix)
	mov	[next_val_l], edx
	;;;
	call	interpolating_5_16bit_stereo
	jecxz	lff11s2_3
lff11s2_2_2:
	lodsw
	mov	ebx, eax
	lodsw
	mov	edx, [esi]
	; 15/01/2025
	;mov	[next_val_l], dx
	; 26/11/2023
	;shr	edx, 16
	;mov	[next_val_r], dx
	dec	ecx
	jnz	short lff11s2_2_3
	xor	edx, edx ; 0
	;mov	[next_val_l], dx
	;mov	[next_val_r], dx
lff11s2_2_3:
	;;;
	; 15/01/2025 (BugFix)
	mov	[next_val_l], edx
	;;;
	call	interpolating_4_16bit_stereo
	jecxz	lff11s2_3
	
	dec	ebp
	jz	short lff11s2_9

	lodsw
	mov	ebx, eax
	lodsw
	mov	edx, [esi]
	; 15/01/2025
	;mov	[next_val_l], dx
	; 26/11/2023
	;shr	edx, 16
	;mov	[next_val_r], dx
	dec	ecx
	jnz	short lff11s2_2_4
	xor	edx, edx ; 0
	;mov	[next_val_l], dx
	;mov	[next_val_r], dx
lff11s2_2_4:
	;;;
	; 15/01/2025 (BugFix)
	mov	[next_val_l], edx
	;;;
 	call	interpolating_4_16bit_stereo
	jecxz	lff11s2_3
	jmp	short lff11s2_1

lff11s2_3:
	jmp	lff11_3	; padfill
		; (put zeros in the remain words of the buffer)

; =============== S U B R O U T I N E =======================================

load_44khz_mono_16_bit:
	; 13/01/2025 (mp3play3.s)
	mov	esi, decoding_buffer ; (contains 8bit stereo samples)
	mov	edi, sample_buffer ; wav output buffer
	mov	ecx, [loadsize]
	; 13/01/2025
	shr	ecx, 1	; word count
lff44m2_9:
	mov	ebp, 10 ; interpolation (one step) loop count
	mov	byte [faz], 2  ; 2 steps/phases
lff44m2_1:
	; 2:1:1:1:1:1:1:1:1:1:1::	; 25/23
	; 2:1:1:1:1:1:1:1:1:1:1:1
	lodsw
	xor	edx, edx
	dec	ecx
	jz	short lff44m2_2_1
	mov	dx, [esi]
lff44m2_2_1:	
	; ax = [previous_val]
	; dx = [next_val]
	call	interpolating_2_16bit_mono
	jecxz	lff44m2_3
lff44m2_2_2:
	lodsw
	stosw		; (L)eft Channel
	stosw		; (R)ight Channel

	dec	ecx
	jz	short lff44m2_3	
	dec	ebp
	jnz	short lff44m2_2_2
	
	dec	byte [faz]
	jz	short lff44m2_9 
	mov	ebp, 11
	jmp	short lff44m2_1

lff44m2_3:
lff44s2_3:
	jmp	short lff44_3 ; padfill
		; (put zeros in the remain words of the buffer)

; =============== S U B R O U T I N E =======================================

load_44khz_stereo_16_bit:
	; 13/01/2025 (mp3play3.s)
	mov	esi, decoding_buffer ; (contains 8bit stereo samples)
	mov	edi, sample_buffer ; wav output buffer
	mov	ecx, [loadsize]
	; 13/01/2025
	shr	ecx, 2	; dword count
lff44s2_9:
	mov	ebp, 10 ; interpolation (one step) loop count
	mov	byte [faz], 2  ; 2 steps/phase
lff44s2_1:
	; 2:1:1:1:1:1:1:1:1:1:1::	; 25/23
	; 2:1:1:1:1:1:1:1:1:1:1:1
	lodsw
	mov	ebx, eax
	lodsw
	;mov	dx, [esi]
	;mov	[next_val_l], dx
	;mov	dx, [esi+2]
	; 26/11/2023
	mov	edx, [esi]
	mov	[next_val_l], dx
	shr	edx, 16
	dec	ecx
	jnz	short lff44s2_2_1
	xor	edx, edx ; 0
	mov	[next_val_l], dx
lff44s2_2_1:
	; bx = [previous_val_l]
	; ax = [previous_val_r]
	; [next_val_l]
	; dx = [next_val_r]
	call	interpolating_2_16bit_stereo
	jecxz	lff44s2_3
lff44s2_2_2:
	;movsw		; (L)eft Channel
	;movsw		; (R)ight Channel
	movsd

	dec	ecx
	;jz	short lff44s2_3
	; 17/02/2025
	jz	short lff44_3
	dec	ebp
	jnz	short lff44s2_2_2
	
	dec	byte [faz]
	jz	short lff44s2_9 
	mov	ebp, 11
	jmp	short lff44s2_1


; ---------------------------------------------------------------------------

	; 17/02/2025
padfill:
	; (put zeros in the remain words of the buffer)
lff44_3:
lff32_3:
lff24_3:
lff22_3:
lff16_3:
lff12_3:
lff11_3:
lff8_3: 
	; 17/02/2025
	mov	ecx, [buffer_size] ; 16 bit (48 kHZ, stereo) samples
	add	ecx, sample_buffer
	sub	ecx, edi
	jna	short lff44_4 ; jbe
	sub	ecx, edi
	;inc	ecx
	shr	ecx, 2
	xor	eax, eax ; fill (remain part of) buffer with zeros
	rep	stosd
lff44_4:
	retn

; =============== S U B R O U T I N E =======================================

	; 01/02/2025
load_12khz_mono_16_bit:
	mov	esi, decoding_buffer ; (contains 8bit stereo samples)
	mov	edi, sample_buffer ; wav output buffer
	mov	ecx, [loadsize]
	shr	ecx, 1	; word count
lff12m2_9:
	mov	ebp, 6	; interpolation (one step) loop count
lff12m2_1:
	; original-interpolated-interpolated-interpolated
	lodsw
	xor	edx, edx
	dec	ecx
	jz	short lff12m2_2
	mov	dx, [esi]
lff12m2_2:	
	; ax = [previous_val]
	; dx = [next_val]
 	call	interpolating_4_16bit_mono
	jecxz	lff12_3	; 17/02/2025
	jmp	short lff12m2_1

; =============== S U B R O U T I N E =======================================

	; 01/02/2025
load_12khz_stereo_16_bit:
	mov	esi, decoding_buffer ; (contains 8bit stereo samples)
	mov	edi, sample_buffer ; wav output buffer
	mov	ecx, [loadsize]
	shr	ecx, 2	; dword count
lff12s2_1:
	; original-interpolated-interpolated-interpolated
	lodsw
	mov	ebx, eax
	lodsw
	mov	edx, [esi]
	dec	ecx
	jnz	short lff12s2_2
	xor	edx, edx ; 0
lff12s2_2:
	mov	[next_val_l], dx
	shr	edx, 16
	mov	[next_val_r], dx
	; bx = [previous_val_l]
	; ax = [previous_val_r]
	; [next_val_l]
	; [next_val_r]
	call	interpolating_4_16bit_stereo
	jecxz	lff12_3	; 17/02/2025
	jmp	short lff12s2_1

; ---------------------------------------------------------------------------
; RWC v0.2 Header Scan, Seek & Pure Integer Decoder (FASM 32-bit Flat)
; ---------------------------------------------------------------------------

rwc_check_header:
		mov	esi, [stream_start]
		mov	ecx, [bytes_left]
		cmp	ecx, 40
		;jb	short .bad
                jnb	short .check_sign      
.bad:
		stc
		retn

.check_sign:
		; Magic "RWC\x02" = 0x02435752
		cmp	dword [esi], 02435752h
		jne	short .bad

		movzx	eax, byte [esi + 4]		; Channels (1 or 2)
		cmp	eax, 1
		jb	short .bad
		cmp	eax, 2
		ja	short .bad
		mov	[rwc_num_channels], eax

		movzx	edx, byte [esi + 5]		; BitsPerSample (8 or 16)
		cmp	edx, 8
		je	short .bits_ok
		cmp	edx, 16
		jne	short .bad
.bits_ok:
		mov	[rwc_bits_per_sample], edx

		movzx	eax, word [esi + 6]		; SampleRate
		cmp	eax, 4000
		jb	short .bad
		cmp	eax, 192000
		ja	short .bad
		mov	[rwc_sample_rate], eax

		mov	eax, [esi + 12]			; TotalChunks
		test	eax, eax
		jz	short .bad
		mov	[rwc_total_chunks], eax

		mov	eax, [esi + 16]			; OrigDataBytes
		test	eax, eax
		jz	short .bad
		mov	[rwc_orig_bytes], eax

		movzx	eax, word [esi + 20]		; SeekTableEntries
		mov	[rwc_seek_entries], eax
		movzx	edx, word [esi + 22]		; SeekStepChunks
		mov	[rwc_seek_step], edx

		; FirstChunkOffset = 32 + SeekTableEntries * 4
		shl	eax, 2
		add	eax, 32
		cmp	eax, ecx
		jae	short .bad
		mov	[rwc_first_chunk_off], eax

		add	eax, esi
		mov	[stream_pos], eax
		mov	[stream_begin], eax
		mov	eax, ecx
		sub	eax, [rwc_first_chunk_off]
		mov	[bytes_left], eax
		mov	[stream_size], eax

		; Decoded output bytes per chunk = 4096 (16-bit) or 8192 (8-bit -> expanded to 16-bit)
		mov	eax, 4096
		cmp	dword [rwc_bits_per_sample], 8
		jne	short .out_sz_ok
		shl	eax, 1
.out_sz_ok:
		mov	[rwc_samples_output_size], eax

		; Average bitrate (bit/s) = (file_size * 8) / duration_sec
		mov	ecx, [rwc_num_channels]
		cmp	dword [rwc_bits_per_sample], 16
		jne	short .ba8
		shl	ecx, 1
.ba8:
		imul	ecx, [rwc_sample_rate]
		test	ecx, ecx
		jz	short .def_br
		mov	eax, [rwc_orig_bytes]
		xor	edx, edx
		div	ecx				; EAX = duration_sec
		test	eax, eax
		jz	short .def_br
		mov	ecx, eax
		mov	eax, [rwc_file_size]
		shl	eax, 3
		xor	edx, edx
		div	ecx
		test	eax, eax
		jnz	short .store_br
.def_br:
		mov	eax, 192000
.store_br:
		mov	[rwc_bit_rate], eax
		clc
		retn

; ---------------------------------------------------------------------------
; rwc_decode_chunk_at_esi:
; Decodes 1 RWC v0.2 chunk from [ESI] (ECX bytes left) into 16-bit PCM at [EDI].
; Sets [rwc_src_frame_size] = 8 + PayloadLen, [rwc_samples_output_size] = 4096 or 8192.
; ---------------------------------------------------------------------------
rwc_decode_chunk_at_esi:
		pushad
		mov	[rwc_out_ptr], edi
		cmp	ecx, 8
		jb	.err

		movzx	edx, word [esi]			; PayloadLen @ 0x00
		movzx	eax, word [esi + 2]		; MidPayloadLen @ 0x02
		mov	[rwc_enc_m_len], eax

		lea	eax, [edx + 8]
		cmp	eax, ecx
		ja	.err
		mov	[rwc_src_frame_size], eax

		lea	ebx, [esi + 8]			; Payload start
		mov	[rwc_payload_ptr], ebx

		cmp	dword [rwc_bits_per_sample], 8
		je	.dec_8bit

		; === 16-BIT RWC ===
		cmp	dword [rwc_num_channels], 1
		je	short .dec_16_mono

		; 16-bit Stereo (1024 Mid + 256 Side -> 4096 bytes)
		mov	esi, ebx
		mov	edi, [rwc_out_ptr]
		mov	dword [rwc_target_cnt], 1024
		call	rwc_decode_mid_32

		mov	esi, [rwc_payload_ptr]
		add	esi, [rwc_enc_m_len]
		mov	edi, rwc_side_buf
		mov	dword [rwc_target_cnt], 256
		call	rwc_decode_side_32

		mov	edi, [rwc_out_ptr]
		mov	ecx, 256
		call	rwc_merge_side_4to1_32
		mov	dword [rwc_samples_output_size], 4096
		jmp	.ok

.dec_16_mono:
		mov	esi, ebx
		mov	edi, [rwc_out_ptr]
		mov	dword [rwc_target_cnt], 2048
		call	rwc_decode_side_32
		mov	dword [rwc_samples_output_size], 4096
		jmp	short .ok

		; === 8-BIT RWC (Expanded to 16-bit PCM = 8192 bytes for audio/EQ/Scope) ===
.dec_8bit:
		cmp	dword [rwc_num_channels], 1
		je	short .dec_8_mono

		; 8-bit Stereo (2048 Mid + 512 Side -> 8192 bytes)
		mov	esi, ebx
		mov	edi, [rwc_out_ptr]
		mov	dword [rwc_target_cnt], 2048
		call	rwc_decode_mid_32

		mov	esi, [rwc_payload_ptr]
		add	esi, [rwc_enc_m_len]
		mov	edi, rwc_side_buf
		mov	dword [rwc_target_cnt], 512
		call	rwc_decode_side_32

		mov	edi, [rwc_out_ptr]
		mov	ecx, 512
		call	rwc_merge_side_4to1_32
		mov	dword [rwc_samples_output_size], 8192
		jmp	short .ok

.dec_8_mono:
		mov	esi, ebx
		mov	edi, [rwc_out_ptr]
		mov	dword [rwc_target_cnt], 4096
		call	rwc_decode_side_32
		mov	dword [rwc_samples_output_size], 8192

.ok:
		popad
		clc
		retn
.err:
		mov	dword [rwc_src_frame_size], 0
		mov	dword [rwc_samples_output_size], 0
		popad
		stc
		retn

macro RECONSTRUCT_V2_32
{
        local .not_sm0, .sm2, .sm3, .add_p, .p_min, .pred_ok, .r_min, .r_ok
        shl     edx, cl
        mov     eax, [rwc_cur_sm]
        test    eax, eax
        jnz     short .not_sm0
        mov     eax, ebx
        jmp     short .pred_ok
.not_sm0:
        mov     ecx, ebx
        sub     ecx, ebp
        cmp     eax, 2
        je      short .sm2
        ja      short .sm3
        sar     ecx, 2
        jmp     short .add_p
.sm2:
        sar     ecx, 1
        jmp     short .add_p
.sm3:
        mov     eax, ecx
        sar     eax, 2
        sub     ecx, eax
.add_p:
        lea     eax, [ebx + ecx]
        cmp     eax, 32767
        jle     short .p_min
        mov     eax, 32767
.p_min:
        cmp     eax, -32768
        jge     short .pred_ok
        mov     eax, -32768
.pred_ok:
        add     eax, edx
        cmp     eax, 32767
        jle     short .r_min
        mov     eax, 32767
.r_min:
        cmp     eax, -32768
        jge     short .r_ok
        mov     eax, -32768
.r_ok:
        mov     ebp, ebx
        mov     ebx, eax
        mov     ecx, [rwc_cur_sh]
}

macro EMIT_32 mode
{
if mode = 0
        mov     [edi], ax
        add     edi, 4
else
        mov     [edi], ax
        add     edi, 2
end if
}

macro DECODE_CHANNEL_32 mode
{
        local .sb_loop, .cnt_ok, .loop_0bit, .mode_1bit, .loop_1bit, .b1_ok
        local .mode_2bit, .loop_2bit, .no_swap2, .mode_3bit, .grp3_loop
        local .g3_ok, .s3_loop, .mode_4bit, .loop_4bit, .n4_hi, .done

        lodsw
        EMIT_32 mode
        movsx   ebp, ax
        lodsw
        EMIT_32 mode
        movsx   ebx, ax

        movzx   eax, byte [esi]
        mov     [rwc_sb_left], eax
        add     esi, 2

        mov     eax, [rwc_target_cnt]
        sub     eax, 2
        mov     [rwc_rem_samples], eax

.sb_loop:
        cmp     dword [rwc_sb_left], 0
        je      .done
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
        jnb     short .cnt_ok
        mov     edx, [rwc_rem_samples]
.cnt_ok:
        mov     [rwc_sb_cnt], edx
        sub     [rwc_rem_samples], edx

        mov     ecx, [rwc_cur_sh]

        cmp     eax, 1
        je      .mode_2bit
        cmp     eax, 2
        je      .mode_3bit
        cmp     eax, 3
        je      .mode_4bit

        cmp     ecx, 15
        jne     .mode_1bit
.loop_0bit:
        xor     edx, edx
        RECONSTRUCT_V2_32
        EMIT_32 mode
        dec     dword [rwc_sb_cnt]
        jnz     .loop_0bit
        jmp     .sb_loop

.mode_1bit:
        mov     eax, [esi]
        bswap   eax
        add     esi, 4
        mov     [rwc_bit_buf], eax
.loop_1bit:
        mov     eax, [rwc_bit_buf]
        shl     eax, 1
        mov     [rwc_bit_buf], eax
        mov     edx, 1
        jc      short .b1_ok
        mov     edx, -1
.b1_ok:
        RECONSTRUCT_V2_32
        EMIT_32 mode
        dec     dword [rwc_sb_cnt]
        jnz     .loop_1bit
        jmp     .sb_loop

.mode_2bit:
        mov     eax, [esi]
        bswap   eax
        mov     [rwc_bit_buf], eax
        mov     eax, [esi + 4]
        bswap   eax
        mov     [rwc_bit_buf2], eax
        add     esi, 8

        mov     dword [rwc_bit_idx], 0
.loop_2bit:
        cmp     dword [rwc_bit_idx], 16
        jne     short .no_swap2
        mov     eax, [rwc_bit_buf2]
        mov     [rwc_bit_buf], eax
.no_swap2:
        mov     edx, [rwc_bit_buf]
        mov     eax, edx
        shl     eax, 2
        mov     [rwc_bit_buf], eax
        sar     edx, 30
        RECONSTRUCT_V2_32
        EMIT_32 mode
        inc     dword [rwc_bit_idx]
        dec     dword [rwc_sb_cnt]
        jnz     .loop_2bit
        jmp     .sb_loop

.mode_3bit:
        mov     [rwc_tmp_ptr], esi
        add     esi, 12
.grp3_loop:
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
        jnb     short .g3_ok
        mov     eax, [rwc_sb_cnt]
.g3_ok:
        sub     [rwc_sb_cnt], eax
        mov     [rwc_grp_cnt], eax
.s3_loop:
        mov     edx, [rwc_bit_buf]
        mov     eax, edx
        shl     eax, 3
        mov     [rwc_bit_buf], eax
        sar     edx, 29
        RECONSTRUCT_V2_32
        EMIT_32 mode
        dec     dword [rwc_grp_cnt]
        jnz     .s3_loop
        cmp     dword [rwc_sb_cnt], 0
        jnz     .grp3_loop
        jmp     .sb_loop

.mode_4bit:
        mov     [rwc_tmp_ptr], esi
        add     esi, 16
        mov     dword [rwc_bit_idx], 0
.loop_4bit:
        mov     eax, [rwc_bit_idx]
        mov     edx, eax
        shr     eax, 1
        add     eax, [rwc_tmp_ptr]
        movsx   eax, byte [eax]
        test    edx, 1
        jz      short .n4_hi
        shl     al, 4
.n4_hi:
        sar     al, 4
        movsx   edx, al
        RECONSTRUCT_V2_32
        EMIT_32 mode
        inc     dword [rwc_bit_idx]
        dec     dword [rwc_sb_cnt]
        jnz     .loop_4bit
        jmp     .sb_loop

.done:
        retn
}

rwc_decode_mid_32:
        DECODE_CHANNEL_32 0

rwc_decode_side_32:
        DECODE_CHANNEL_32 1

macro MERGE_ONE_32 s_op
{
        local .ml_min, .ml_ok, .mr_min, .mr_ok
        mov     edx, s_op
        sar     edx, 1
        movsx   ecx, word [edi]
        lea     eax, [ecx + edx]
        cmp     eax, 32767
        jle     short .ml_min
        mov     eax, 32767
.ml_min:
        cmp     eax, -32768
        jge     short .ml_ok
        mov     eax, -32768
.ml_ok:
        mov     [edi], ax
        mov     eax, ecx
        sub     eax, edx
        cmp     eax, 32767
        jle     short .mr_min
        mov     eax, 32767
.mr_min:
        cmp     eax, -32768
        jge     short .mr_ok
        mov     eax, -32768
.mr_ok:
        mov     [edi + 2], ax
        add     edi, 4
}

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

; =============== S U B R O U T I N E =======================================

interpolating_3_16bit_mono:
	; 16/11/2023
	; ax = [previous_val]
	; dx = [next_val]
	; original-interpolated-interpolated

	stosw		; original sample (L)
	stosw		; original sample (R)
	add	ah, 80h ; convert sound level 0 to 65535 format
	push	eax ; *	; [previous_val]
	add	dh, 80h
	add	ax, dx
	rcr	ax, 1
	pop	ebx ; *
	xchg	ebx, eax ; bx  = interpolated middle (temporary)
	add	ax, bx	; [previous_val] + interpolated middle
	rcr	ax, 1
	sub	ah, 80h	; -32768 to +32767 format again
	stosw 		; interpolated sample 1 (L)
	stosw		; interpolated sample 1 (R)
	mov	eax, ebx
	add	ax, dx	; interpolated middle + [next_val]
	rcr	ax, 1
	sub	ah, 80h	; -32768 to +32767 format again
	stosw		; interpolated sample 2 (L)
	stosw		; interpolated sample 2 (R)
	retn

; =============== S U B R O U T I N E =======================================

interpolating_3_16bit_stereo:
	; 16/11/2023
	; bx = [previous_val_l]
	; ax = [previous_val_r]
	; [next_val_l]
	; dx = [next_val_r]
	; original-interpolated-interpolated

	xchg	eax, ebx
	stosw		; original sample (L)
	xchg	eax, ebx
	stosw		; original sample (R)
	add	ah, 80h ; convert sound level 0 to 65535 format
	push	eax ; *	; [previous_val_r]
	add	bh, 80h
	add	byte [next_val_l+1], 80h
	mov	ax, [next_val_l]
	add	ax, bx	; [previous_val_l]
	rcr	ax, 1
	xchg	eax, ebx ; ax = [previous_val_l]
	add	ax, bx	; bx = interpolated middle (L)
	rcr	ax, 1
	sub	ah, 80h	; -32768 to +32767 format again
	stosw 		; interpolated sample 1 (L)
	pop	eax  ; *
	add	dh, 80h ; convert sound level 0 to 65535 format
	push	edx  ; * ; [next_val_r]
	xchg	eax, edx
	add	ax, dx	; [next_val_r] + [previous_val_r]
	rcr	ax, 1	; / 2
	push	eax ; ** ; interpolated middle (R)
	add	ax, dx	; + [previous_val_r]
	rcr	ax, 1
	sub	ah, 80h	; -32768 to +32767 format again
	stosw 		; interpolated sample 1 (R)
	mov	ax, [next_val_l]
	add	ax, bx	; + interpolated middle (L)
	rcr	ax, 1
	sub	ah, 80h	; -32768 to +32767 format again
	stosw 		; interpolated sample 2 (L)
	pop	eax ; **
	pop	edx ; *
	add	ax, dx	; interpolated middle + [next_val_r]
	rcr	ax, 1	; / 2
	sub	ah, 80h	; -32768 to +32767 format again
	stosw 		; interpolated sample 2 (L)
	retn

; =============== S U B R O U T I N E =======================================

interpolating_2_16bit_mono:
	; 16/11/2023
	; ax = [previous_val]
	; dx = [next_val]
	; original-interpolated

	stosw		; original sample (L)
	stosw		; original sample (R)
	add	ah, 80h ; convert sound level 0 to 65535 format
	add	dh, 80h
	add	ax, dx
	rcr	ax, 1
	sub	ah, 80h	; -32768 to +32767 format again
	stosw		; interpolated sample (L)
	stosw		; interpolated sample (R)
	retn

; =============== S U B R O U T I N E =======================================

interpolating_2_16bit_stereo:
	; 16/11/2023
	; bx = [previous_val_l]
	; ax = [previous_val_r]
	; [next_val_l]
	; dx = [next_val_r]
	; original-interpolated

	xchg	eax, ebx
	stosw		; original sample (L)
	xchg	eax, ebx
	stosw		; original sample (R)
	add	ah, 80h ; convert sound level 0 to 65535 format
	add	dh, 80h
	add	ax, dx	; [previous_val_r] + [next_val_r]
	rcr	ax, 1	; / 2
	; 14/01/2025
	sub	ah, 80h	; -32768 to +32767 format again
	;push	eax ; *	; interpolated sample (R)
	; 14/01/2025
	shl	eax, 16
	mov	ax, [next_val_l]
	add	ah, 80h
	add	bh, 80h
	add	ax, bx	; [next_val_l] + [previous_val_l]
	rcr	ax, 1	; / 2
	sub	ah, 80h	; -32768 to +32767 format again
	; 14/01/2025
	;stosw 		; interpolated sample (L)
	;pop	eax ; *	
	;sub	ah, 80h	; -32768 to +32767 format again
	;stosw 		; interpolated sample (R)
	; 14/01/2025
	stosd
	retn

; =============== S U B R O U T I N E =======================================

interpolating_5_16bit_mono:
	; 18/11/2023
	; ax = [previous_val]
	; dx = [next_val]
	; original-interpltd-interpltd-interpltd-interpltd
	stosw		; original sample (L)
	stosw		; original sample (R)
	add	ah, 80h ; convert sound level 0 to 65535 format
	mov	ebx, eax ; [previous_val]
	add	dh, 80h
	add	ax, dx
	rcr	ax, 1
	push	eax ; *	; interpolated middle (temporary)
	add	ax, bx	; interpolated middle + [previous_val] 
	rcr	ax, 1
	push	eax ; **	; interpolated 1st quarter (temporary)
	add	ax, bx	; 1st quarter + [previous_val]
	rcr	ax, 1	
	sub	ah, 80h	; -32768 to +32767 format again
	stosw 		; interpolated sample 1 (L)
	stosw		; interpolated sample 1 (R)
	pop	eax ; **
	pop	ebx ; *
	add	ax, bx	; 1st quarter + middle
	rcr	ax, 1	; / 2
	sub	ah, 80h	; -32768 to +32767 format again	
	stosw		; interpolated sample 2 (L)
	stosw		; interpolated sample 2 (R)
	mov	eax, ebx
	add	ax, dx	; interpolated middle + [next_val]
	rcr	ax, 1
	push	eax ; *	; interpolated 3rd quarter (temporary)
	add	ax, bx	; + interpolated middle
	rcr	ax, 1
	sub	ah, 80h	; -32768 to +32767 format again
	stosw		; interpolated sample 3 (L)
	stosw		; interpolated sample 3 (R)
	pop	eax ; *	
	add	ax, dx	; 3rd quarter + [next_val]
	rcr	ax, 1	; / 2
	sub	ah, 80h	; -32768 to +32767 format again
	stosw		; interpolated sample 4 (L)
	stosw		; interpolated sample 4 (R)
	retn

; =============== S U B R O U T I N E =======================================

interpolating_5_16bit_stereo:
	; 18/11/2023
	; bx = [previous_val_l]
	; ax = [previous_val_r]
	; [next_val_l]
	; [next_val_r]
	; original-interpltd-interpltd-interpltd-interpltd
	push	ecx ; !
	xchg	eax, ebx
	stosw		; original sample (L)
	xchg	eax, ebx
	stosw		; original sample (R)
	add	ah, 80h ; convert sound level 0 to 65535 format
	push	eax ; *	; [previous_val_r]
	add	bh, 80h
	add	byte [next_val_l+1], 80h
	mov	ax, [next_val_l]
	add	ax, bx	; [previous_val_l]
	rcr	ax, 1
	mov	ecx, eax ; interpolated middle (L)
	add	ax, bx	
	rcr	ax, 1
	mov	edx, eax ; interpolated 1st quarter (L)
	add	ax, bx	; [previous_val_l]
	rcr	ax, 1
	sub	ah, 80h	; -32768 to +32767 format again
	stosw 		; interpolated sample 1 (L)
	mov	eax, ecx
	add	ax, dx	; middle (L) + 1st quarter (L)
	rcr	ax, 1	; / 2
	mov	ebx, eax  ; interpolated sample 2 (L)
	pop	edx ; *	; [previous_val_r]
	mov	eax, edx
	add	byte [next_val_r+1], 80h
	add	ax, [next_val_r]
	rcr	ax, 1
	push	eax ; *	; interpolated middle (R)
	add	ax, dx
	rcr	ax, 1
	push	eax ; ** ; interpolated 1st quarter (R)
	add	ax, dx	; [previous_val_r]
	rcr	ax, 1
	sub	ah, 80h	; -32768 to +32767 format again
	stosw 		; interpolated sample 1 (R)
	mov	eax, ebx
	sub	ah, 80h	; -32768 to +32767 format again
	stosw 		; interpolated sample 2 (L)
	pop	eax ; **
	pop	edx ; *
	add	ax, dx	; 1st quarter (R) + middle (R)
	rcr	ax, 1	; / 2
	sub	ah, 80h	; -32768 to +32767 format again
	stosw 		; interpolated sample 2 (R)
	mov	eax, ecx
	add	ax, [next_val_l]
	rcr	ax, 1
	push	eax ; * ; interpolated 3rd quarter (L)
	add	ax, cx	; interpolated middle (L)
	rcr	ax, 1
	sub	ah, 80h	; -32768 to +32767 format again
	stosw 		; interpolated sample 3 (L)
	mov	eax, edx
	add	ax, [next_val_r]
	rcr	ax, 1
	push	eax ; ** ; interpolated 3rd quarter (R)
	add	ax, dx	; interpolated middle (R)
	rcr	ax, 1
	sub	ah, 80h	; -32768 to +32767 format again
	stosw 		; interpolated sample 3 (R)
	pop	ebx ; **
	pop	eax ; *
	add	ax, [next_val_l]
	rcr	ax, 1
	sub	ah, 80h	; -32768 to +32767 format again
	stosw 		; interpolated sample 4 (L)
	mov	eax, ebx
	add	ax, [next_val_r]
	rcr	ax, 1
	sub	ah, 80h	; -32768 to +32767 format again
	stosw 		; interpolated sample 4 (R)
	pop	ecx ; !
	retn

; =============== S U B R O U T I N E =======================================

interpolating_4_16bit_mono:
	; 18/11/2023
	; ax = [previous_val]
	; dx = [next_val]
	; 01/02/2025
	; original-interpolated-interpolated-interpolated

	stosw		; original sample (L)
	stosw		; original sample (R)
	add	ah, 80h ; convert sound level 0 to 65535 format
	mov	ebx, eax ; [previous_val]
	add	dh, 80h
	add	ax, dx	; [previous_val] + [next_val]
	rcr	ax, 1
	xchg	eax, ebx
	add	ax, bx	; [previous_val] + interpolated middle
	rcr	ax, 1
	sub	ah, 80h	; -32768 to +32767 format again
	stosw 		; interpolated sample 1 (L)
	stosw		; interpolated sample 1 (R)
	mov	eax, ebx ; interpolated middle
	sub	ah, 80h	; -32768 to +32767 format again
	stosw 		; interpolated sample 2 (L)
	stosw		; interpolated sample 2 (R)
	mov	eax, ebx
	add	ax, dx	; interpolated middle + [next_val]
	rcr	ax, 1
	sub	ah, 80h	; -32768 to +32767 format again
	stosw		; interpolated sample 3 (L)
	stosw		; interpolated sample 3 (R)
	retn

; =============== S U B R O U T I N E =======================================

interpolating_4_16bit_stereo:
	; 18/11/2023
	; bx = [previous_val_l]
	; ax = [previous_val_r]
	; [next_val_l]
	; [next_val_r]
	; original-interpolated-interpolated-interpolated
	xchg	eax, ebx
	stosw		; original sample (L)
	xchg	eax, ebx
	stosw		; original sample (R)
	add	ah, 80h ; convert sound level 0 to 65535 format
	mov	edx, eax ; [previous_val_r]
	add	bh, 80h
	add	byte [next_val_l+1], 80h
	mov	ax, [next_val_l]
	add	ax, bx	; [previous_val_l]
	rcr	ax, 1
	xchg	eax, ebx
	add	ax, bx	; bx = interpolated middle (L)
	rcr	ax, 1
	sub	ah, 80h	; -32768 to +32767 format again
	stosw 		; interpolated sample 1 (L)
	add	byte [next_val_r+1], 80h
	mov	eax, edx ; [previous_val_r]
	add	ax, [next_val_r]
	rcr	ax, 1
	xchg	eax, edx
	add	ax, dx	; dx = interpolated middle (R)
	rcr	ax, 1
	sub	ah, 80h	; -32768 to +32767 format again
	stosw 		; interpolated sample 1 (R)
	mov	eax, ebx
	sub	ah, 80h	; -32768 to +32767 format again
	stosw 		; interpolated sample 2 (L)
	mov	eax, edx
	sub	ah, 80h	; -32768 to +32767 format again
	stosw 		; interpolated sample 2 (R)
	mov	eax, ebx
	add	ax, [next_val_l]
	rcr	ax, 1
	sub	ah, 80h	; -32768 to +32767 format again
	stosw 		; interpolated sample 3 (L)
	mov	eax, edx
	add	ax, [next_val_r]
	rcr	ax, 1
	sub	ah, 80h	; -32768 to +32767 format again
	stosw 		; interpolated sample 3 (R)
	retn

; ---------------------------------------------------------------------------

; 13/11/2023
previous_val:
previous_val_l: dw 0
previous_val_r: dw 0
next_val:
next_val_l: dw 0
next_val_r: dw 0

; 16/11/2023
faz:	db 0

; ---------------------------------------------------------------------------
; 12/01/2025 - Hardware Info display/write procedures.
; ---------------------------------------------------------------------------
; ref: playwav9.s (18/12/2024) - sb16play.s (20/12/2024)

; =============== S U B R O U T I N E =======================================

	; 26/01/2025 (mp3play5.s) - 640*480, 256 colors -
	; 12/01/2025
write_audio_dev_info:
	cmp	byte [audio_hardware], 2
	jb	short write_sb16_dev_info  ; SB16
	je	short write_ac97_pci_dev_info ; AC97
	retn

; =============== S U B R O U T I N E =======================================

	; 26/01/2025 (mp3play5.s) - 640*480, 256 colors -
	; 20/12/2024 (playwavx.s, sb16play.s)
write_sb16_dev_info:
	; 27/11/2024
	; 24/11/2024 (sb16play.asm)

	mov	eax, [audio_io_base]
	xor	ebx, ebx
	mov	bl, al
	mov	dl, bl
	and	bl, 0Fh
	mov	al, [ebx+hex_chars]
	mov	[msgBasePort+2], al
	mov	bl, dl
	shr	bl, 4
	mov	al, [ebx+hex_chars]
	mov	[msgBasePort+1], al
	mov	bl, ah
	;and	bl, 0Fh
	mov	al, [ebx+hex_chars]
	mov	[msgBasePort], al

	;xor	eax, eax
	; 27/11/2024
	mov	al, [audio_intr]
	;mov	cl, 10
	;div	cl
	;add	ah, 30h
	;mov	[msgIRQnum], ah
	; 25/11/2024
	add	al, 30h
	mov	[msgIRQnum], al	; 12/01/2025

	; 22/01/2025
	;;;;
	call 	clear_window
	;mov	dh, 12
	; 26/01/2025
	mov	dh, 15
	mov	dl, 0
	call	setCursorPosition
	;;;;

	; 12/01/2025	
	; 20/12/2024
	;sys	_msg, msgSB16Info, 255, 07h
	; 26/01/2025
	mov	ebp, msgSB16Info
	call	sys_gmsg

	; 22/01/2025
	;retn
	jmp	write_buffer_size

; =============== S U B R O U T I N E =======================================

	; 25/02/2025 (mp3play8.s)
	; 26/01/2025 (mp3play5.s) - 640*480, 256 colors -	
write_ac97_pci_dev_info:
	; 19/11/2024
	; 30/05/2024
	; 06/06/2017
	; 03/06/2017
	; BUS/DEV/FN
	;	00000000BBBBBBBBDDDDDFFF00000000
	; DEV/VENDOR
	;	DDDDDDDDDDDDDDDDVVVVVVVVVVVVVVVV

	mov	eax, [dev_vendor]
	xor	ebx, ebx
	mov	bl, al
	mov	dl, bl
	and	bl, 0Fh
	mov	al, [ebx+hex_chars]
	mov	[msgVendorId+3], al
	mov	bl, dl
	shr	bl, 4
	mov	al, [ebx+hex_chars]
	mov	[msgVendorId+2], al
	mov	bl, ah
	mov	dl, bl
	and	bl, 0Fh
	mov	al, [ebx+hex_chars]
	mov	[msgVendorId+1], al
	mov	bl, dl
	shr	bl, 4
	mov	al, [ebx+hex_chars]
	mov	[msgVendorId], al
	shr	eax, 16
	mov	bl, al
	mov	dl, bl
	and	bl, 0Fh
	mov	al, [ebx+hex_chars]
	mov	[msgDevId+3], al
	mov	bl, dl
	shr	bl, 4
	mov	al, [ebx+hex_chars]
	mov	[msgDevId+2], al
	mov	bl, ah
	mov	dl, bl
	and	bl, 0Fh
	mov	al, [ebx+hex_chars]
	mov	[msgDevId+1], al
	mov	bl, dl
	shr	bl, 4
	mov	al, [ebx+hex_chars]
	mov	[msgDevId], al

	mov	eax, [bus_dev_fn]
	shr	eax, 8
	mov	bl, al
	mov	dl, bl
	and	bl, 7 ; bit 0,1,2
	mov	al, [ebx+hex_chars]
	mov	[msgFncNo+1], al
	mov	bl, dl
	shr	bl, 3
	mov	dl, bl
	and	bl, 0Fh
	mov	al, [ebx+hex_chars]
	mov	[msgDevNo+1], al
	mov	bl, dl
	shr	bl, 4
	mov	al, [ebx+hex_chars]
	mov	[msgDevNo], al
	mov	bl, ah
	mov	dl, bl
	and	bl, 0Fh
	mov	al, [ebx+hex_chars]
	mov	[msgBusNo+1], al
	mov	bl, dl
	shr	bl, 4
	mov	al, [ebx+hex_chars]
	mov	[msgBusNo], al

	;mov	ax, [ac97_NamBar]
	mov	ax, [NAMBAR]
	mov	bl, al
	mov	dl, bl
	and	bl, 0Fh
	mov	al, [ebx+hex_chars]
	mov	[msgNamBar+3], al
	mov	bl, dl
	shr	bl, 4
	mov	al, [ebx+hex_chars]
	mov	[msgNamBar+2], al
	mov	bl, ah
	mov	dl, bl
	and	bl, 0Fh
	mov	al, [ebx+hex_chars]
	mov	[msgNamBar+1], al
	mov	bl, dl
	shr	bl, 4
	mov	al, [ebx+hex_chars]
	mov	[msgNamBar], al

	;mov	ax, [ac97_NabmBar]
	mov	ax, [NABMBAR]
	mov	bl, al
	mov	dl, bl
	and	bl, 0Fh
	mov	al, [ebx+hex_chars]
	mov	[msgNabmBar+3], al
	mov	bl, dl
	shr	bl, 4
	mov	al, [ebx+hex_chars]
	mov	[msgNabmBar+2], al
	mov	bl, ah
	mov	dl, bl
	and	bl, 0Fh
	mov	al, [ebx+hex_chars]
	mov	[msgNabmBar+1], al
	mov	bl, dl
	shr	bl, 4
	mov	al, [ebx+hex_chars]
	mov	[msgNabmBar], al

	xor	eax, eax
	mov	al, [ac97_int_ln_reg]
	mov	cl, 10
	div	cl
	; 23/11/2024
	;add	[msgIRQ], ax
	add	ax, 3030h
	mov	[msgIRQ], ax
	;and	al, al
	cmp	al, 30h
	jnz	short _w_ac97imsg_
	mov	al, byte [msgIRQ+1]
	mov	ah, ' '
	mov	[msgIRQ], ax
_w_ac97imsg_:
	; 22/01/2025
	;;;;
	call 	clear_window
	;mov	dh, 12
	; 26/01/2025
	mov	dh, 14
; 26/01/2025
;	; 23/01/2025
;	;;;
;	cmp	byte [blocks], 0
;	ja	short _w_ac97imsg_@
;	dec	dh
;_w_ac97imsg_@:
;	;;;
	mov	dl, 0
	call	setCursorPosition
	;;;;

	; 12/01/2025
	; 01/12/2024
	;sys	_msg, msgAC97Info, 255, 07h
	; 26/01/2025
	mov	ebp, msgAC97Info
	call	sys_gmsg

	; 19/11/2024
        ;retn

; ---------------------------------------------------------------------------

	; 26/01/2025
	; 30/05/2024
write_VRA_info:
	; 12/01/2025
	; 01/12/2024
	;sys	_msg, msgVRAheader, 255, 07h
	; 26/01/2025
	mov	ebp, msgVRAheader
	call	sys_gmsg

	cmp	byte [vra], 0
	jna	short _w_VRAi_no
_w_VRAi_yes:
	;sys	_msg, msgVRAyes, 255, 07h
	; 26/01/2025
	mov	ebp, msgVRAyes
	call	sys_gmsg

	; 22/01/2025
	;retn

	jmp	short write_buffer_size

_w_VRAi_no:
	;sys	_msg, msgVRAno, 255, 07h
	; 26/01/2025
	mov	ebp, msgVRAno
	call	sys_gmsg
	
	; 13/01/2025
	cmp	byte [interpolation], 0
	ja	short _w_VRAi_no_yes

	;sys	_msg, crlf, 2, 07h
	; 26/01/2025
	mov	ebp, crlf
	call	sys_gmsg

	; 22/01/2025
	;retn
	jmp	short write_buffer_size

_w_VRAi_no_yes:
	;sys	_msg, msgInterp, 255, 07h
	; 22/01/2025
	;retn
	; 27/01/2025
	mov	ebp, msgInterp
	call	sys_gmsg

; =============== S U B R O U T I N E =======================================

	; 25/02/2025 (mp3play8.s)	
	; 29/01/2025
	; 26/01/2025 (mp3play5.s) - graphics mode -
	; 22/01/2025	
	; 13/01/2025 (mp3play4.s) - text mode -
	; 12/01/2025
write_buffer_size:
	; 29/01/2025
	;;;	
	;mov	al, [blocks]	; (must be less than 10) 
	;add	al, '0'
	;mov	byte [blocks_txt], al
	;;;
	cmp	byte [interpolation], 1
	jnb	short write_buffer_size_x
	;;;

	;mov	edx, buffersize_txt
	;call	wrstr_edx
	; 26/01/2025
	mov	ebp, buffersize_txt
	call	sys_gmsg

	mov	eax, [buffer_size]
	;call	wr_decimal_eax_with_thousands_seperator
	; 26/01/2025
	call	convert_to_string
	mov	ebp, txtfilesize ; temporary string address
	call	sys_gmsg

	;mov	edx, bytes_txt
	;call	wrstr_edx
	;retn
	; 26/01/2025
	mov	ebp, bytes_txt
	jmp	short sys_gmsg

; =============== S U B R O U T I N E =======================================

	; 26/01/2025
	; 13/01/2025 (Indirect interpolation info)
write_buffer_size_x:
	;mov	edx, buffers1_txt
	;call	wrstr_edx
	; 26/01/2025
	mov	ebp, buffers1_txt
	call	sys_gmsg

	mov	eax, [loadsize] ; decoding buffer size
	; 15/01/2025
	;call	wr_decimal_eax_with_thousands_seperator
	; 26/01/2025
	call	convert_to_string
	mov	ebp, txtfilesize ; temporary string address
	call	sys_gmsg

	call	w_dbuff_bytes

	;mov	edx, buffers2_txt
	;call	wrstr_edx
	; 26/01/2025
	mov	ebp, buffers2_txt
	call	sys_gmsg

	mov	eax, [buffer_size] ; wav buffer size
	;call	wr_decimal_eax_with_thousands_seperator
	; 26/01/2025
	call	convert_to_string
	mov	ebp, txtfilesize ; temporary string address
	call	sys_gmsg
w_dbuff_bytes:
	;mov	edx, bytes2_txt
	;call	wrstr_edx
	;retn
	; 26/01/2025
	mov	ebp, bytes2_txt
	;jmp	short sys_gmsg

; =============== S U B R O U T I N E =======================================

	; 26/01/2025 (mp3play5.s)
	; 22/12/2024 (vgaplay.s)
	;;;
	; 21/12/2024
	; (write message in VGA/VESA-VBE mode)
sys_gmsg:
	mov	al, [ebp]
	and	al, al
	jz	short sys_gmsg_ok
	cmp	al, 20h
	jnb	short sys_gmsg_3
	cmp	al, 13 ; CR
	jne	short sys_gmsg_2
	; carriege return, move cursor to column 0
	mov	word [screenpos], 0
sys_gmsg_1:
	inc	ebp
	jmp	short sys_gmsg
sys_gmsg_2:
	cmp	al, 10 ; LF
	jne	short sys_gmsg_ok ; 22/12/2024
	; line feed, move cursor to next row
	add	word [screenpos+2], 16
	jmp	short sys_gmsg_1
sys_gmsg_3:
	mov	esi, [screenpos]
		; hw = (cursor) row
		; si = (cursor) column
	mov	ecx, 07h ; gray (light)
	call	write_character
	add	esi, 8
	;;;
	cmp	si, 640
	jb	short sys_gmsg_5
	shr	esi, 16
	add	si, 16
	cmp	si, 480
	jb	short sys_gmsg_4
	xor	esi, esi
sys_gmsg_4:
	shl	esi, 16
	;;;
sys_gmsg_5:
	mov	[screenpos], esi
	inc	ebp
	jmp	short sys_gmsg
sys_gmsg_ok:
	retn
	;;;

; =============== S U B R O U T I N E =======================================

	; 26/01/2025
	; convert number to string with thousand separator
convert_to_string:
cfs:
	mov	ebx, 10
	mov	ebp, esp
	xor	ecx, ecx
	mov	edi, txtfilesize
	mov	esi, edi
.cfs_lop:
	xor	edx, edx
	div	ebx
	add	dl, '0'
	push	edx
	inc	ecx
	cmp	cl, 3
	jb	short .cfs_1
	or	eax, eax
	jz	short .cfs_2
	sub	ecx, ecx
	mov	dl, ','
	push	edx
.cfs_1:
	and	eax, eax
	jnz	short .cfs_lop
.cfs_2:
	pop	eax
	stosb
	cmp	esp, ebp
	jb	short .cfs_2

	xor	eax, eax ; 0
	stosb	; asciiz string

	retn

; ---------------------------------------------------------------------------
; 22/01/2025 - Check Update Events
; ---------------------------------------------------------------------------
; ref: playwav9.s (17/01/2025)

; =============== S U B R O U T I N E =======================================

		; 25/02/2025 (mp3play8.s)
		; 22/02/2025 (mp3play7.s)
		; 26/01/2025 (mp3play5.s)
		; 24/12/2024 (vgaplay.s)
		; 23/01/2025 (mp3play4.s)
		; 07/12/2024 (playwav9.s)

checkUpdateEvents:
		call	check4keyboardstop
		jc	short .c4ue_ok

		push	eax ; *
		or	eax, eax
		jz	.c4ue_cpt

		cmp	al, 20h ; SPACE (spacebar) ; pause/play
		jne	short .c4ue_chk_s
		cmp	byte [stopped], 0
		ja	short .c4ue_chk_ps
		; pause
		call	audio_f_pause
.c4ue_0_ind:
		; stopped/paused indicator
		;mov	ax, 4E30h
		;mov	[0B8000h], ax
		; 26/01/2025
		mov	bx, 0C30h
		call	display_indicator
		jmp	.c4ue_cpt
.c4ue_chk_ps:
		cmp	byte [stopped], 1
		ja	short .c4ue_replay
		
		; continue to play (after a pause)
		call	audio_f_play
		jmp	.c4ue_cpt
.c4ue_replay:
		pop	eax ; *
		pop	eax ; return address
	
		mov	byte [stopped], 0

		; move to beginning
		;mov	eax, [stream_start]
		mov	eax, [stream_begin] ; 1st [stream_pos] value
		mov	[stream_pos], eax
		mov	eax, [stream_size]
		mov	[bytes_left], eax

		cmp	byte [interpolation], 0
		ja	short .c4ue_rp_indr
		; 22/02/2025
		jmp	replay.direct
.c4ue_rp_indr:
		jmp	replay.indirect
.c4ue_ok:
		retn
.c4ue_chk_s:
		cmp	al, 'S'	; stop
		jne	short .c4ue_chk_fb
		cmp	byte [stopped], 0
		ja	short .c4ue_cpt ; Already stopped/paused
.c4ue_stop:
		call	audio_f_stop
		jmp	short .c4ue_0_ind
.c4ue_chk_fb:
		cmp	al, 'F'
		jne	short .c4ue_chk_b
		call	move_forward
		jmp	short .c4ue_cpt
.c4ue_chk_b:
		cmp	al, 'B'
		;jne	short .c4ue_chk_h
		; 22/02/2025
		jne	short .c4ue_chk_n
		call 	move_backward
		jmp	short .c4ue_cpt

		; 25/02/2025 (mp3play8.s)
		; 22/02/2025 (mp3play7.s)
		; 05/02/2025 (ac97play.s)
		;;;
		; 25/12/2024
		; 29/11/2024
.c4ue_chk_n:
		cmp	al, 'N'
		je	short .c4ue_nps
.c4ue_chk_p:
		cmp	al, 'P'
		jne	short .c4ue_chk_h
.c4ue_nps:
		mov	byte [stopped], 3
		jmp	short .c4ue_cpt
		;;;
.c4ue_chk_h:
		cmp	al, 'H'
		;jne	short .c4ue_chk_cr
		; 26/01/2025
		jne	short .c4ue_chk_g

		mov	byte [wleds], 0
		call 	write_audio_dev_info
		
		; 26/01/2025
		;mov	dh, 24
		;mov	dl, 79
		;call	setCursorPosition
		
		jmp	short .c4ue_cpt

		; 26/01/2025
		; 24/12/2024
.c4ue_chk_g:
		cmp	al, 'G'
		je	short .c4ue_g

.c4ue_chk_cr:
		cmp	al, 0Dh ; ENTER/CR key
		jne	short .c4ue_cpt
		
		xor	ebx, ebx
		
		; 26/01/2025
		; 24/12/2024 (wave lighting points option)
		mov	[p_mode], bl ; 0
		mov	bl, [wleds]
		inc	bl
		and	bl, 0Fh
		jnz	short .c4ue_sc
		inc	ebx
.c4ue_sc:
		mov	[wleds], bl
		shr	bl, 1
		mov	al, [ebx+colors]
		; 24/12/2024
		mov	[ccolor], al
		jc	short .c4ue_g_@
		
		; 26/01/2025
		; 24/12/2024
		call	reset_wave_leds ; prepare all leds as turned off
		;;;
.c4ue_cpt:
		sys	_time, 4 ; get timer ticks (18.2 ticks/second)
		
		pop	ecx ; *
		cmp	eax, [timerticks]
		je	short .c4ue_skip_utt
.c4ue_utt:	
		mov	[timerticks], eax
		jmp	short .c4ue_cpt_@

		; 27/01/2025
		; 24/12/2024
.c4ue_g:
		cmp	byte [wleds], 0
		ja	short .c4ue_g_@
		;
		inc	byte [wleds]	; force wave lighting ('G' key)
.c4ue_g_@:
		; 26/01/2025
		;mov	byte [wleds], 1
		mov	byte [p_mode], 1 ; points option enabled
		call	clear_window
		jmp	short .c4ue_cpt
 
.c4ue_skip_utt:
		and	ecx, ecx
		jz	short .c4ue_uvb_ok
.c4ue_cpt_@:
		cmp	byte [stopped], 0
		ja	short .c4ue_uvb_ok
	
		call	CalcProgressTime

		cmp	eax, [ProgressTime]
		je	short .c4ue_uvb
				; same second, no need to update

		call	UpdateProgressBar
.c4ue_uvb:
		cmp	byte [wleds], 0
		jna	short .c4ue_uvb_ok

		; 26/01/2025
		; 24/12/2024 (wave points mode)
		cmp	byte [p_mode], 0
		ja	short .c4ue_uwp

		call	UpdateWaveLeds

.c4ue_uvb_ok:
		;clc

		retn

		; 26/01/2025
.c4ue_uwp:
		;call	UpdateWavePoints
		;retn
		jmp	UpdateWavePoints


; =============== S U B R O U T I N E =======================================

; --------------------------------------------------------
; 22/01/2025 - Check for Keyboard Stop (Request)
; --------------------------------------------------------

		; 25/02/2025
		; 23/01/2025
		; 22/01/2025
check4keyboardstop:
		mov	ah, 11h
		; (TRDOS 386 keyboard interrupt)
		int	32h
		;clc
		jz	short .cksr

		mov	ah, 10h
		int	32h

		; 23/01/2025
		;;;;
.clear_keyb_buf:
		push	eax ; *
		; clear keyboard buffer
		;mov	ah, 1
		mov	ah, 11h	; 25/02/2025
		int	32h
		jz	short .c4ks
		;mov	ah, 0
		mov	ah, 10h	; 25/02/2025
		int	32h
		pop	edx ; *
		jmp	short .clear_keyb_buf

		; TRDOS 386 system call
		; sysstdio
		; BL = 1 -> read a character on stdin (no wait)
		;sys	_stdio, 1
		;and	eax, eax
		;jz	short .cksr

		; 23/01/2025
.c4ks:
		pop	eax ; *
		;;;;

		;;;
		; (change PCM out volume)
		cmp	al, '+'
		jne	short .p_1
	
		mov	al, [volume_level]
		cmp	al, 0
		jna	short .p_3
		dec	al
		jmp	short .p_2
.p_1:
		cmp	al, '-'
		jne	short .p_4

		mov	al, [volume_level]
		cmp	al, 31
		jnb	short .p_3
		inc	al
.p_2:
		call	SetMasterVolume
		jmp	UpdateVolume

.cksr:
		xor	eax, eax
.p_3:
		retn
.p_4:
		;cmp	ah, 01 	; ESC
		cmp	ax, 011Bh ; ESC
    		je	short .p_q
		;cmp	al, 03h	; CTRL+C
		cmp	ax, 2E03h ; CTRL+C
		je	short .p_q

		cmp	al, 20h
		je	short .p_r

		cmp	al, 0Dh ; CR/ENTER
		je	short .p_r

		and	al, 0DFh

		; 25/02/2025
		mov	[command], al

		;cmp	al, 'B'
		;je	short .p_r
		;cmp	al, 'F'
		;je	short .p_r

		cmp	al, 'Q'
		;je	short .p_q
		; 25/02/2025
		je	short .p_quit

		clc
		retn

.p_q:
		; 22/02/2025
		mov	byte [command], 'Q'
.p_quit:
		stc
.p_r:
		retn


; --------------------------------------------------------
; 22/01/2025 - Goto Forward approx. 5 seconds
; --------------------------------------------------------

		; 25/02/2025
		; 23/01/2025
		; 22/01/2025
move_forward:
		;; 5 seconds forward
		;;;;
		;xor	ebp, ebp ; 0
		;;;;
		mov	al, [srb]
		push	eax ; *
		mov	eax, [fb_count]
		mov	ecx, [stream_size]
		mov	edx, ecx
		sub	edx, [bytes_left]
		add	eax, edx
		jc	short move_f@
		; 23/01/2025
		mov	edx, ecx
		sub	edx, [fb_count]
		cmp	eax, edx
		jna	short move_bw_or_fw
move_f@:
		mov	eax, edx ; offset
		jmp	short move_bw_or_fw

; --------------------------------------------------------
; 22/01/2025 - Goto Backward approx. 5 seconds
; --------------------------------------------------------

		; 25/02/2025
		; 22/01/2025
move_backward:
		;; 5 seconds backward
		; 23/01/2025
		;;;;
		;xor	ebp, 1
		;;;;
		mov	al, [srb]
		push	eax ; *
		mov	edx, [fb_count]
		mov	ecx, [stream_size]
			; the 1st/init value of [bytes_left]
		mov	eax, ecx
		sub	eax, [bytes_left]
		jna	short move_bw@
		sub	eax, edx
		jnc	short move_bw_or_fw
move_bw@:
		xor	eax, eax ; offset

; --------------------------------------------------------

		; 23/12/2026 - rwcplay8.s - Google AI
move_bw_or_fw:
		pop	ebx
		cmp	byte [srb], 0
		jna	short mfb_sp@
		cmp	bl, 0
		jna	mfb_sp@@@
mfb_sp@:
		push	ecx
		push	eax
		call	audio_f_pause
		pop	eax
		pop	ecx

		; EAX = hedef byte offset (0 .. stream_size), ECX = stream_size
		; Oransal hedef chunk: TargetChunk = (EAX * TotalChunks) / stream_size
		push	ecx
		mov	ebx, [rwc_total_chunks]
		mul	ebx
		pop	ecx
		test	ecx, ecx
		jz	short .mfb_chunk0
		div	ecx				; EAX = TargetChunk
		jmp	short .mfb_chk_max
.mfb_chunk0:
		xor	eax, eax
.mfb_chk_max:
		mov	ebx, [rwc_total_chunks]
		test	ebx, ebx
		jz	short .mfb_seek_ok
		dec	ebx
		cmp	eax, ebx
		jbe	short .mfb_seek_ok
		mov	eax, ebx
.mfb_seek_ok:
		; SeekTableEntries > 0 ise tablodan atla ve kalan chunk'lari yuru
		mov	esi, [stream_start]
		mov	ecx, [rwc_seek_entries]
		mov	ebx, [rwc_seek_step]
		test	ecx, ecx
		jz	short .mfb_walk_start
		test	ebx, ebx
		jz	short .mfb_walk_start

		xor	edx, edx
		div	ebx				; EAX = EntryIdx, EDX = RemChunks
		cmp	eax, ecx
		jb	short .mfb_idx_ok
		mov	eax, ecx
		dec	eax
		xor	edx, edx
.mfb_idx_ok:
		mov	ebx, [esi + 32 + eax*4]		; Tablodaki dosya ofseti
		add	ebx, esi			; Bellek adresi
		mov	ecx, edx			; Kalan chunk sayisi
		jmp	short .mfb_walk_lp

.mfb_walk_start:
		mov	ecx, eax
		mov	ebx, [stream_begin]

.mfb_walk_lp:
		test	ecx, ecx
		jz	short .mfb_pos_ready
		mov	eax, [stream_start]
		add	eax, [rwc_file_size]
		lea	edx, [ebx + 8]
		cmp	edx, eax
		jae	short .mfb_pos_ready
		movzx	edx, word [ebx]			; PayloadLen
		lea	ebx, [ebx + edx + 8]
		dec	ecx
		jmp	short .mfb_walk_lp

.mfb_pos_ready:
		mov	[stream_pos], ebx
		mov	eax, [stream_start]
		add	eax, [rwc_file_size]
		sub	eax, ebx
		jnc	short .mfb_rem_ok
		xor	eax, eax
.mfb_rem_ok:
		mov	[bytes_left], eax
		call	audio_f_play
mfb_sp@@@:
		; 23/01/2025
clear_keyb_buf:
		; clear keyboard buffer
		;mov	ah, 1
		mov	ah, 11h ; 25/02/2025
		int	32h
		jz	short mfb_sp_ok
		;mov	ah, 0
		mov	ah, 10h ; 25/02/2025
		int	32h
		jmp	short clear_keyb_buf

mfb_sp_ok:
		retn


; ---------------------------------------------------------------------------
; 25/01/2025 - Player Window Display Functions
; ---------------------------------------------------------------------------
; ref: vgaplay2.s (18/01/2025)

; =============== S U B R O U T I N E =======================================

		; 26/01/2025
		; 25/01/2025 (mp3play5.s)
		; 26/12/2024 (vgaplay.s)
		; 21/12/2024 (dplayvga.s)

	;;drawsplashscreen:
	;;	mov	ebp, SplashScreen
	;;	;;mov	dword [nextrow], 00100000h ; 8*16
	;;	;mov	dword [nextrow], 000E0000h ; 8*14
	;;	;mov	esi, 0 ; row 0, column 0
	;;	mov	esi, 00020000h ; row 2, column 0 ; top margin = 2
	;;	jmp	short p_d_x

drawplayingscreen:
		mov	ebp, PlayingScreen
		;mov	dword [nextrow], 000E0000h ; 8*14
		; 26/01/2025
		mov	esi, 0 ; row 0, column 0
		;mov	esi, 00070000h ; row 7, column 0 ; top margin = 7
p_d_x:
		mov	byte [columns], 80
p_d_x_n:
		xor	edx, edx
		mov	dl, [ebp]
		and	dl, dl
		jz	short p_d_x_ok

		; 28/02/2025
		;;;;
		cmp	dl, 20h
		jne	short p_d_x_@

		; 28/02/2025 ; !!!!
		; clear previous character pixels
		; (TRDOS 386 Kernel v2.0.9 has a bug: space character
		; does not clear previous character pixels at same
		; position)
		mov	edi, fillblock
		sys	_video, 020Fh, 0, 8001h
		jmp	short p_d_x_@@
p_d_x_@:
		;;;;

		shl	edx, 4 ; * 16 (for 8x16 font)

		mov	edi, fontbuff2 ; start of user font data
		add	edi, edx

		;; NOTE: Following system call writes fonts at
		;; Std VGA video memory 0A0000h, BL bit 7 selects
		;; screen width as 640 pixels (instead of 320 pixels)
		;; so 8Fh is sub function 0Fh (write char)
		;; with 640 pixels screen witdh. 
		;; (Even if VESA VBE mode -LFB- is in use, QEMU and
		;; a real computer with NVIDIA GEFORCE FX 550 uses
		;; A0000h, so.. even if fonts are written at A0000h-B0000h
		;; region, the text is appeared on screen
		;; while LFB is at C0000000h or E0000000h.)

		;sys	_video, 018Fh, [tcolor], 8001h
			;; use STD VGA video memory
			;; (0A0000h)
		;sys	_video, 020Fh, [tcolor], 8001h ; 8x16 user font
		 	; use LFB for current VBE mode
		 	; for writing fonts on screen
		; 26/12/2024
		sys	_video, 020Fh, 0Fh, 8001h ; 8x16 user font
p_d_x_@@:
		inc	ebp
		add	si, 8 ; next char pos
		dec	byte [columns]
		jnz	short p_d_x_n	; next column
		xor	si, si
		;;add	esi, 00100000h	; next row ; 8*16
		;add	esi, [nextrow]
		add	esi, 000E0000h	; next row ; 8*14
		jmp	short p_d_x
p_d_x_ok:
		retn

; =============== S U B R O U T I N E =======================================

; 25/01/2025
if 0
		; 21/12/2024
clearscreen:
		; fast clear
		; 640*480, 256 colors
		mov	edi, [LFB_ADDR]
		mov	ecx, (640*480*1)/4 ; 22/12/2024
		xor	eax, eax
		rep	stosd
		retn
end if

; =============== S U B R O U T I N E =======================================

		; 25/01/2025
		; 21/12/2024
set_text_mode:
		xor    ah, ah
		mov    al, 3
 		;int   10h ; al = 03h text mode, int 10 video
		int    31h ; TRDOS 386 - Video interrupt
		retn

; =============== S U B R O U T I N E =======================================

                ; 23/12/2026 - rwcplay8.s - Google AI 
SetTotalTime:
		mov	ebx, [rwc_bit_rate]
		test	ebx, ebx
		jnz	short .stt_br_ok
		mov	ebx, 192000
		mov	[rwc_bit_rate], ebx
.stt_br_ok:
		mov	eax, ebx
		shr	eax, 3			; byte/s
		mov	edx, 5
		mul	edx
		mov	[fb_count], eax

		mov	eax, [stream_size]
		mov	edx, 8
		mul	edx
		div	ebx
		test	eax, eax
		jnz	short .stt_tot_ok
		inc	eax			; TotalTime >= 1 sec
.stt_tot_ok:
		mov	[TotalTime], eax

		xor	edx, edx
		mov	ebx, 60
		div	ebx			; EAX = minutes, EDX = seconds
		push	edx
		push	eax

		mov	dh, 33
		mov	dl, 42
		call	setCursorPosition

		pop	eax
		mov	ebp, 2
		call	PrintNumber

		mov	dh, 33
		mov	dl, 45
		call	setCursorPosition

		pop	eax
		mov	ebp, 2
		jmp	PrintNumber

CalcProgressTime:
		mov	eax, [stream_size]
		sub	eax, [bytes_left]
		or	eax, eax
		jz	short cpt_ok
		mov	ebx, [rwc_bit_rate]
		test	ebx, ebx
		jz	short cpt_ok
		mov	edx, 8
		mul	edx
		div	ebx
cpt_ok:
		retn

; =============== S U B R O U T I N E =======================================

		; 26/01/2025
		; 25/01/2025 (mp3play5.s)
		; 22/12/2024 (vgaplay.s)
		; 21/12/2024 (write numbers in VESA VBE graphics mode)
PrintNumber:
		; eax = binary number
		; ebp = digits
		mov	esi, [screenpos]
			; hw = row, si = column
		mov	ebx, 10
		xor	ecx, ecx
printNumber_CutNumber:
		inc	ecx
		xor	edx, edx
		div	ebx
		push	edx
		cmp	ecx, ebp
		je	short printNumber_printloop
		jmp	printNumber_CutNumber

printNumber_printloop:
		pop	eax
		; 21/12/2024
		; ebp = count of digits
		; eax <= 9

		add	al, '0'

		; esi = pixel position (hw = row, si = column)
		; eax = al = character
		;call	write_character
		; 22/12/2024
		call	write_character_white

		; 26/01/2025
		add	esi, 8	; next column

		dec	ebp
 		jz	short printNumber_ok

		jmp	short printNumber_printloop
printNumber_ok:
		; 26/01/2025
		mov	[screenpos], esi

		retn

; =============== S U B R O U T I N E =======================================

		; 26/01/2025
		; 25/01/2025 (mp3play5.s)
		; 21/12/2024 (vgaplay.s)
		; 21/01/2025 (mp3play4.s)
SetProgressTime:
		;; Calculate playing/progress seconds in file
		call	CalcProgressTime

UpdateProgressTime:
		; eax = (new) progress time 

		mov	[ProgressTime], eax

		mov	bl, 60
		div	bl

		;; al = minutes, ah = seconds
		push	eax ; **
		push	eax ; *

		; 25/01/2025

		;mov	dh, 24
		; 21/12/2024 (640*480)
		;mov	dh, 32
		; 26/01/2025
		mov	dh, 33
		mov	dl, 33
		call	setCursorPosition

		pop	eax ; *
		xor	ah, ah
		mov	ebp, 2
		call	PrintNumber

		;mov	dh, 24
		; 21/12/2024 (640*480)
		;mov	dh, 32
		; 26/01/2025
		mov	dh, 33
		mov	dl, 36
		call	setCursorPosition

		pop	eax ; **
		mov	al, ah
		xor	ah, ah
		; 
		; 21/12/2024
		mov	bp, 2
		jmp	short PrintNumber


; =============== S U B R O U T I N E =======================================

		; 26/02/2025 (mp3play8.s)
		; 22/02/2025 (mp3play7.s)
		; 26/01/2025
		; 25/01/2025 (mp3play5.s)
		; 26/12/2024 (vgaplay2.s)
		; 24/01/2025 (mp3play4.s)
		; 21/01/2025
UpdateFileInfo:
		;; Print File Name
		;mov	dh, 7
		mov	dh, 8 ; 26/01/2025
		mov	dl, 22
		call	setCursorPosition

		;mov	esi, [rwc_src_fname]
		; 22/02/2025
		mov	esi, rwc_file_name

		;;;
		; skip directory separators
		; (note: asciiz string, max. 79 bytes except zero tail)
		mov	ebx, esi
chk4_nxt_sep:
		lodsb
		cmp	al, '/'
		je	short chg_fpos
		and	al, al
		jz	short chg_fpos_ok
		jmp	short chk4_nxt_sep
chg_fpos:
		mov	ebx, esi
		jmp	short chk4_nxt_sep
chg_fpos_ok:
		mov	esi, ebx ; file name (without its path/directory)
		;;;
_fnl_chk:
		; 26/12/2024 (file name length limit -display-)
		;mov	ebx, 12
		; 25/01/2025
		mov	ebx, 17 ; ????????.mp3?????
		push	esi
_fnl_chk_loop:
		lodsb
		and	al, al
		jz	short _fnl_ok
 		dec	ebx
		jnz	short _fnl_chk_loop
		mov	byte [esi], 0
_fnl_ok:
		pop	esi
		;;;

		call	PrintString

		; 24/01/2025
		;; Print File Size
		;mov	dh, 7
		mov	dh, 8 ; 26/01/2025
		mov	dl, 56
		call	setCursorPosition

		;;;; 24/01/2025 - Erdogan Tan
                mov     eax, [rwc_file_size]
; 26/01/2025
if 0
		mov	ebx, 10
		mov	ebp, esp
		xor	ecx, ecx
		mov	edi, txtfilesize
		mov	esi, edi
.cfs_lop:
		xor	edx, edx
		div	ebx
		add	dl, '0'
		push	edx
		inc	ecx
		cmp	cl, 3
		jb	short .cfs_1
		or	eax, eax
		jz	short .cfs_2
		sub	ecx, ecx
		mov	dl, ','
		push	edx
.cfs_1:
		and	eax, eax
		jnz	short .cfs_lop
.cfs_2:
		pop	eax
		stosb
		cmp	esp, ebp
		jb	short .cfs_2
else
		; 26/01/2025
		;call	cfs
		call	convert_to_string
end if
		;;; 28/01/2025
		dec	edi
		;;;
		mov	eax, ' byt'
		stosd
		mov	ax, 'es'
		stosw
		xor	eax, eax
		stosb

		;mov	esi, txtfilesize
		call	PrintString
		;;;;

		; 24/01/2025
		;; Print Input Frequency
		;mov	dh, 8
		mov	dh, 9 ; 26/01/2025
		mov	dl, 22
		call	setCursorPosition

		mov     eax, [rwc_sample_rate]
		mov	ebp, 5
		call	PrintNumber

		; 23/01/2025
		;; Print Output Frequency
		;mov	dh, 8
		mov	dh, 9 ; 26/01/2025
		mov	dl, 56
		call	setCursorPosition

		;mov	eax, [rwc_output_sample_rate]
		; 22/02/2025
		mov	eax, [playback_f]
		mov	bp, 5
		call	PrintNumber

		; 24/01/2025
		;; Print Input Channels Number
		;mov	dh, 9
		mov	dh, 10 ; 26/01/2025
		mov	dl, 22
		call	setCursorPosition

                ;mov	eax, [rwc_src_num_channels]
		; 22/02/2025
                mov	eax, [rwc_num_channels]
		mov	bp, 1
		call	PrintNumber

		; 23/01/2025
		;; Print Output Channels Number
		;mov	dh, 9
		mov	dh, 10 ; 26/01/2025
		mov	dl, 56
		call	setCursorPosition

		;mov	eax, [rwc_output_num_channels]
		; 22/02/2025
		mov	eax, [playback_c]
		mov	bp, 1
		call	PrintNumber

		; 24/01/2025
		;; Print Input BitRate
		;mov	dh, 10
		mov	dh, 11 ; 26/01/2025
		mov	dl, 22
		call	setCursorPosition

                mov     eax, [rwc_bit_rate]
                xor     edx, edx
                mov     ecx, 1000
                div     ecx
		mov	bp, 3
		call	PrintNumber

                mov     esi, txt_kbit_s ; " kbit/s"
		call	PrintString

                ; 23/12/2026 - rwcplay8.s - Google AI 
		; 23/01/2025
		;; Print Source Bit Depth (8 or 16 bits)
		;mov	dh, 10
		mov	dh, 11 ; 26/01/2025
		mov	dl, 56
		call	setCursorPosition

                mov	eax, [rwc_bits_per_sample]
		mov	bp, 2
		call	PrintNumber

		;call	UpdateVolume
		;retn

; =============== S U B R O U T I N E =======================================

		; 26/01/2025
		; 21/01/2025
UpdateVolume:
		;; Print Volume
		;mov	dh, 24
		; 26/01/2025 (640*480)
		;mov	dh, 32
		mov	dh, 33
		mov	dl, 75
		call	setCursorPosition

		mov	al, [volume_level]

		mov	bl, 100
		mul	bl

		mov	bl, 31
		div	bl

		mov	ah, 100
		sub	ah, al
		movzx	eax, ah
		mov	ebp, 3
		;call	PrintNumber
		;retn
		jmp	PrintNumber

; ---------------------------------------------------------------------------

; =============== S U B R O U T I N E =======================================

		; 25/01/2025 (mp3play5.s)
		; 21/12/2024 (vgaplay.s)
		; write text in VESA VBE graphics mode
PrintString:
		; esi = string address
printstr_loop:
		xor	eax, eax
		lodsb
		or	al, al
		jz	short printstr_ok

		push	esi

		mov	esi, [screenpos]

		; esi = pixel position (hw = row, si = column)
		; eax = al = character
		;call	write_character
		; 22/12/2024
		call	write_character_white

		add	word [screenpos], 8 ; update column (only, not row)

		pop	esi
		jmp	short printstr_loop

printstr_ok:
		retn

; =============== S U B R O U T I N E =======================================

		; 25/01/2025 (mp3play5.s)
		; 26/12/2024 (vgaplay2.s)
		; 21/12/2024
		; write character (at cursor position)
		; in graphics mode (640*480, 256 colors)
		; 22/12/2024
write_character_white:
		mov	ecx, 0Fh
		; 26/12/2024
		;movzx	ecx, byte [tcolor]
write_character:
		; esi = pixel position (hw = row, si = column)
		; eax = al = character
		; cl = color
		mov	[wcolor], ecx ; 22/12/2024

		; 22/12/2024
		push	eax
		; clear previous character pixels
		mov	edi, fillblock
		sys	_video, 020Fh, 0, 8001h
		pop	eax

		shl	eax, 4 ; 8*16 pixel user font
		mov	edi, fontbuff2 ; start of user font data
		add	edi, eax

		; 21/12/2024
		; NOTE:
		; TRDOS 386 does not use 8*14 pixel fonts in sysvideo
		; system calls -in graphics mode-
		; because 8*16 pixel operations are faster
		;			than 8*14 pixel operations.
		; ((so, 8*14 fonts can be converted to 8*16 fonts by
		; adding 2 empty lines))
		; (8*14 characters can be written via pixel operations)
  	
		; 21/12/2024 (TRDOS 386 v2.0.9, trdosk6.s, 27/09/2024)
		;;;;;;;;;;;;;;;;; ; sysvideo system call
		;sysvideo:
		;   function in BH
		;	02h: Super VGA, LINEAR FRAME BUFFER data transfers
		;   sub function in BL
		;	0Fh: WRITE CHARACTER (FONT)
		;          CL = char's color (8 bit, 256 colors)
		;	If DH bit 7 = 1
		;	   USER FONT (from user buffer)
		;	         DL = 1 -> 8x16 pixel font
 		;	   EDI = user's font buffer address
		;		(NOTE: byte order is as row0,row1,row2..)
		;	   ESI = start position (row, column)
		;		(HW = row, SI = column)
		;;;;;;;;;;;;;;;;;

		sys	_video, 020Fh, [wcolor], 8001h

		retn

; =============== S U B R O U T I N E =======================================

		; 26/01/2025
		; 25/01/2025 (mp3play5.s)
		; 22/12/2024 (vgaplay.s)
		; 22/01/2025
		; 21/01/2025 (mp3play4.s)

		;PROGRESSBAR_ROW equ 23
		; 21/12/2024 (640*480)
		;PROGRESSBAR_ROW equ 31
		; 26/01/2025
		PROGRESSBAR_ROW equ 32

UpdateProgressBar:
		call	SetProgressTime

		mov	eax, [ProgressTime]

                ; 23/12/2026 - rwcplay8.s - Google AI
UpdateProgressBar@:
		mov	ebx, [TotalTime]
		test	ebx, ebx
		jz	short UpdateProgressBar_ok
		mov	edx, 80
		mul	edx
		div	ebx

		; 25/01/2025	
		; 22/12/2024
		; check progress bar indicator position if it is same 
		cmp	al, [pbprev]
		je	short UpdateProgressBar_ok
		mov	[pbprev], al

UpdateProgressBar@@:
		;; Push for the 'Clean' part
		push	eax ; **
		push	eax ; *

		;; Set cursor position
		mov	dh, PROGRESSBAR_ROW
		mov	dl, 0
		call	setCursorPosition

		pop	eax ; *
		or	eax, eax
		jz	short UpdateProgressBar_Clean

UpdateProgressBar_DrawProgress:
		; 22/12/2024
		; 21/12/2024
		; (write progress bar chars in graphics mode)
		;;;;
		mov	ebp, eax
		push	eax ; ***
		mov	esi, [screenpos]
UpdateProgressBar_DrawProgress_@:
		mov	eax, 223
	
		; esi = pixel position (hw = row, si = column)
		; eax = al = character
		;call	write_character
		; 22/12/2024
		call	write_character_white

		dec	ebp
		jz	short UpdateProgressBar_DrawCursor

		add	esi, 8 ; next column
		jmp	short UpdateProgressBar_DrawProgress_@
		;;;

		; 25/01/2025
		; 22/12/2024
UpdateProgressBar_ok:
		retn
	
		; 25/01/2025

UpdateProgressBar_DrawCursor:
		; 22/12/2024
		pop	edx ; ***
		mov	dh, PROGRESSBAR_ROW
		call	setCursorPosition

		; 21/12/2024
		; (write progress bar character in graphics mode)
		;;;;
		;;;mov	eax, 223
		;;;shl	eax, 4 ; 8*16 pixel user font
		;;mov	eax, 223*16
		;;mov	edi, fontbuff2 ; start of user font data
		;;add	edi, eax
		;mov	edi, fontbuff2+(223*16)
		;
		;sys	_video, 020Fh, 0Ch, 8001h
		; 22/12/2024
		;mov	eax, 223
		; eax = 0
		mov	al, 223
		mov	cl, 0Ch ; red
		call	write_character
		;;;;

UpdateProgressBar_Clean:
		;pop	eax  ; **
		; 22/12/2024
		pop	edx  ; **
		; 21/12/2024
		mov	ebp, 80
		;sub	bp, ax
		sub	bp, dx ; 22/12/2024
		jz	short UpdateProgressBar_ok

		mov	dh, PROGRESSBAR_ROW
		;mov	dl, al ; 22/12/2024
		call	setCursorPosition

		; 21/12/2024
		; (write progress bar chars in graphics mode)
		;;;;
		mov	esi, [screenpos]
UpdateProgressBar_Clean_@:
		;;;mov	eax, 223
		;;;shl	eax, 4 ; 8*16 pixel user font
		;;mov	eax, 223*16
		;mov	edi, fontbuff2 ; start of user font data
		;add	edi, eax
		;mov	edi, fontbuff2+(223*16)
		;
		;sys	_video, 020Fh, 08h, 8001h
		; 22/12/2024
		;mov	eax, 223
		; eax = 0
		mov	al, 223
		mov	cl, 08h ; gray (dark)
		call	write_character
		;;;;

		dec	ebp
		jz	short UpdateProgressBar_ok

		add	esi, 8 ; next column
		jmp	short UpdateProgressBar_Clean_@
		;;;;

; =============== S U B R O U T I N E =======================================

		; 26/01/2025
		; 25/01/2025 (mp3play5.s)
		; 22/12/2024 (vgaplay.s)
		; 21/12/2024
		; simulate cursor position in VGA (VESA VBE) mode
		; ! for 640*480, 256 colors (1 byte/pixel) !
setCursorPosition:
		; dh = Row
		; dl = Column
	
		xor	eax, eax
		mov	al, 14	; row height is 14 pixels (8*14)
		mul	dh
		; 26/01/2025
		;add	ax, 7	; top margin
		shl	eax, 16
		mov	al, dl	; * 8 ; character width = 8 pixels
		shl	ax, 3
				; hw = row, ax = column
		mov	[screenpos], eax
		; 22/12/2024
		xor	eax, eax
		retn

; =============== S U B R O U T I N E =======================================

		; 25/01/2025 (mp3play5.s)
		; 22/01/2025 (mp3play4.s)
UpdateWaveLeds:
		call	get_current_sounddata

		;call	reset_wave_leds

		; (vgaplay.s)
		; --------------------------------------------
		; 22/12/2024 (faster method, 80 against 80*16)
		; turn off previously lighting wave leds at first
		;;;
		mov	esi, prev_leds
		cmp	dword [esi], 0
		jz	short UpdateWaveLeds_ok
		mov	ecx, 80
turn_off_led:
		lodsd
		mov	edi, eax
		; edi = wave led address
		mov	ebp, 14
		mov	ebx, fontbuff2+(254*16) ; char = 254
		xor	edx, edx
		mov	al, 8 ; gray (dark)
toffl_next_line:
		;;mov	edx, 8 ; 8 pixels (8*14 pixel font)
		;mov	dl, 8
		mov	dl, al ; 8
		mov	ah, [ebx]
toffl_next_pixel:
		shl	ah, 1
		jnc	short toffl_skip_this
		stosb
toffl_next_pixel_@:
		dec	edx
		jnz	short toffl_next_pixel
		dec	ebp
		jz	short toffl_next_led
		add	edi, 640-8 ; next line
		inc	ebx
		jmp	short toffl_next_line
toffl_skip_this:
		inc	edi
		jmp	short toffl_next_pixel_@
toffl_next_led:
		loop	turn_off_led
UpdateWaveLeds_ok:
		; --------------------------------------------

		jmp	dword [turn_on_leds]

; =============== S U B R O U T I N E =======================================

		; 25/01/2025 (mp3play5.s)
		; 22/12/2024 (vgaplay.s)
		; 21/12/2024
		; (simulate wave leds in graphics mode)
		; (640*480, 256 colors)
reset_wave_leds:
		; 22/12/2024
		mov	dword [prev_leds], 0
		;
		mov	ebp, 16*80 ; 80 columns with 16 levels
		mov	esi, wleds_addr
next_led:
		lodsd
		mov	edi, eax
		mov	edx, 14 ; 14 lines (8*14 pixel font)
		mov	ebx, fontbuff2+(254*16) ; char = 254
led_line:
		mov	ah, [ebx]
		mov	ecx, 8 ; 8 pixels (8*16 pixel font)
next_pixel:
		shl	ah, 1
		jnc	short skip_this
		mov	al, 8 ; gray
		stosb
		dec	ecx
		jnz	short next_pixel
		jmp	short next_line
skip_this:
		mov	al, 0 ; black
		stosb
		dec	ecx
		jnz	short next_pixel
next_line:
		dec	edx
		jnz	short next_line_@
		dec	ebp
		jnz	short next_led
		;clc	; 25/12/2024
		retn
next_line_@:
		; 22/12/2024
		add	edi, 640-8 ; next line
		inc	ebx
		jmp	short led_line

; =============== S U B R O U T I N E =======================================

		; 27/01/2025
		; 26/01/2025
		; 25/01/2025 (mp3play5.s)
		; 21/12/2025 (vgaplay.s)
		; 23/01/2025 (mp3play4.s)
		; 22/01/2025
turn_on_leds_stereo_16bit:
		;mov	esi, sample_buffer
		mov	esi, sounddata
		mov	ecx, 80
		xor	eax, eax ; 0
		mov	ebx, wleds_addr
		; 25/01/2025
		mov	edi, prev_leds
.fill_c:
		lodsw	; left
		; 23/01/2025
		add	ah, 80h
		mov	edx, eax
		lodsw	; right
		;add	ax, dx
		add	ah, 80h
		; 23/01/2025
		add	eax, edx
		; 25/01/2025
		shr	eax, 13	; (L+R/2) & 16 volume levels

		; 26/01/2025
		;add	esi, 7*4 ; skip next 7 (L+R) samples 
		; 27/01/2025
		add	esi, 3*4 ; skip next 3 (L+R) samples

		; 25/01/2025
		call	turn_on_leds_@

		loop	.fill_c
		
		retn

; ---------------------------------------------------------------------------

		; 26/01/2025
		; 25/01/2025 (mp3play5.s)
		; 21/12/2025 (vgaplay.s)
turn_on_leds_@:
		push	ebx ; *
		shl	eax, 2
		add	ebx, eax

		; 25/01/2025
		; 22/12/2024
		;mov	edi, [ebx]
		mov	eax, [ebx]
		stosd
		push	edi ; **
		mov	edi, eax
		;;;
		; 21/12/2024
		; (simulate wave leds in graphics mode)
		; (640*480, 256 colors)
.tol:
		; edi = wave led address
		mov	ebp, 14
		mov	ebx, fontbuff2+(254*16) ; char = 254
		mov	al, [ccolor]
.tol_nln:
		mov	edx, 8 ; 8 pixels (8*14 pixel font)
		mov	ah, [ebx]
.tol_np:
		shl	ah, 1
		jnc	short .skip
		stosb
.tol_np@:
		dec	edx
		jnz	short .tol_np
		dec	ebp
		jz	short .tol_nld
		; 22/12/2024
		add	edi, 640-8 ; next line
		inc	ebx
		jmp	short .tol_nln
.skip:
		inc	edi
		jmp	short .tol_np@
.tol_nld:
		; 22/12/2024
		pop	edi ; **
		;;;
		pop	ebx ; *
		add	ebx, 16*4

		; 26/01/2025
		xor	eax, eax ; 0
		
		retn

; =============== S U B R O U T I N E =======================================

		; 27/01/2025
		; 26/01/2025
		; 25/01/2025
		; 25/01/2025 (mp3play5.s)
		; 23/01/2025 (mp3play4.s)
		; 22/01/2025
turn_on_leds_mono_16bit:
		;mov	esi, sample_buffer
		mov	esi, sounddata
		mov	ecx, 80
		xor	eax, eax ; 0
		mov	ebx, wleds_addr
.fill_c:
		lodsw
		add	ah, 80h
		; 25/01/2025
		shr	eax, 12	; 16 volume levels

		; 26/01/2025
		;add	esi, 7*2 ; skip next 7 samples 
 		; 27/01/2025
		add	esi, 3*2 ; skip next 3 samples
		
		; 25/01/2025
		call	turn_on_leds_@

		loop	.fill_c

		retn

; =============== S U B R O U T I N E =======================================

		; 26/01/2025
		; 25/01/2025 (mp3play5.s)
		; 25/12/2024 (vgaplay.s)
		; 22/12/2024 (VESA VBE mode graphics) 
		; (640*480, 256 colors)
clear_window:
		mov	edi, [LFB_ADDR]
		;add	edi, (13*80*8*14)
		; 25/12/2024
		;add	edi, 164*640
		; 26/01/2025
		add	edi, 178*640
		sub	eax, eax
		;mov	ecx, (16*640*14)/4 ; 16 rows
		mov	ecx, 64*640 ; 256 volume level points
		rep	stosd
		; 24/12/2024
		mov	[prev_points], eax ; 0
		;
		retn

; =============== S U B R O U T I N E =======================================

		; 26/01/2025 (mp3play5.s)	
		; 26/12/2024 (vgaplay2.s)
		; 24/12/2024
UpdateWavePoints:
		call	get_current_sounddata

		mov	esi, prev_points
		mov	ebp, 640
		cmp	dword [esi], 0
		jz	short .lights_off_ok
		mov	ecx, ebp ; 640
.light_off:
		lodsd
		; eax = wave point (lighting point) address
		mov	byte [eax], 0 ; black point (light off)
		loop	.light_off	
.lights_off_ok:
		; 26/01/2025
		mov	esi, sounddata
		mov	edi, prev_points
		mov	ecx, ebp ; 640
		mov	ebx, [graphstart] ; start (top) line

		jmp	dword [draw_wave_points]

; =============== S U B R O U T I N E =======================================

		; 26/01/2025 (mp3play5.s)
		; 26/12/2024 (vgaplay2.s)
		; 24/12/2024
UpdateWavePoints_16s:
		; 26/01/2025
		;mov	esi, sounddata
		;mov	edi, prev_points
		;mov	ecx, 640
		;mov	ebp, ecx
		;mov	ebx, [graphstart] ; start (top) line
.lights_on:
		xor	eax, eax ; 0
		lodsw	; left
		add	ah, 80h
		mov	edx, eax
		lodsw	; right
		add	ah, 80h
		add	eax, edx
		shr	eax, 9	; (L+R/2) & 256 volume levels
		; 26/01/2025
		sub	al, 255	; max. value will be shown on top
		mul	ebp	; * 640 (row)
		add	eax, ebx ; + column
		mov	dl, [ccolor]
		mov	[eax], dl ; pixel (light on) color
		stosd		; save light on addr in prev_points
		inc	ebx
		loop	.lights_on
		retn

; =============== S U B R O U T I N E =======================================

		; 26/01/2025 (mp3play5.s)
UpdateWavePoints_16m:
		; 26/01/2025
		;mov	esi, sounddata
		;mov	edi, prev_points
		;mov	ecx, 640
		;mov	ebp, ecx
		;mov	ebx, [graphstart] ; start (top) line
.lights_on:
		lodsw
		add	ah, 80h
		shr	eax, 8	; 256 volume levels
		sub	al, 255	; max. value will be shown on top
		mul	ebp	; * 640 (row)
		add	eax, ebx ; + column
		mov	dl, [ccolor]
		mov	[eax], dl ; pixel (light on) color
		stosd		; save light on addr in prev_points
		inc	ebx
		loop	.lights_on
		retn


; =============== S U B R O U T I N E =======================================

; --------------------------------------------------------
; 22/01/2025 - Get Current Sound Data For Graphics
; --------------------------------------------------------
; ref: cgaplay2.s (08/01/2025)

		; 26/02/2025 (mp3play8.s)
		; 27/01/2025
		; 26/01/2025 (mp3play5.s)
		; 22/01/2025 (mp3play4.s)
get_current_sounddata:
		; 26/01/2025
		;;;;
		cmp	byte [p_mode], 0
		jna	short gcsd_80	

		sys	_audio,	0F00h, [sd_count], sounddata
		retn

		; 27/01/2025
gcsd_80:
		mov	eax, [sd_count]
		shr	eax, 1  ; 320 points ; 80*4
		sys	_audio,	0F00h, eax, sounddata
		retn

; ===========================================================================
; Initialized DATA (RWC v0.2 — 23/12/2026)
; ===========================================================================

align 4

num_enqueued_frames db 0
zero		dd 0

txt_hello	db 13, 10
		db 'RWC VESA PLAYER v0.2 for TRDOS 386 ', 0Dh, 0Ah, 0
txt_bdate	db 'December 2026.', 13, 10, 0
txt_help	db 0Dh, 0Ah
		db 'usage: RWCPLAY8 <FileName1> <FileName2> <...> ', 0Dh, 0Ah, 0
txt_original	db 13, 10
		db 'Concept & Architecture : Erdogan Tan', 13, 10
		db 'Algorithm & Decoder    : Google Gemini (Google AI)', 13, 10
		db 'Date: 23/12/2026 (Assembler: FASM)', 13, 10, 0

half_buffer	db 0

buffersize_txt	db 0Dh, 0Ah, ' Buffer Size: ', 0
buffers1_txt	db 0Dh, 0Ah, ' Buffer size for', 0Dh, 0Ah, '     decoding is ', 0
buffers2_txt	db '   pcm output is ', 0
bytes_txt:
bytes2_txt:	db ' bytes ', 0Dh, 0Ah, 0

hex_chars	db '0123456789ABCDEF', 0
msgAC97Info	db 0Dh, 0Ah
		db ' AC97 Audio Controller & Codec Info', 0Dh, 0Ah
		db ' Vendor ID: '
msgVendorId	db '0000h Device ID: '
msgDevId	db '0000h', 0Dh, 0Ah
		db ' Bus: '
msgBusNo	db '00h Device: '
msgDevNo	db '00h Function: '
msgFncNo	db '00h', 0Dh, 0Ah
		db ' NAMBAR: '
msgNamBar	db '0000h  NABMBAR: '
msgNabmBar	db '0000h  IRQ: '
msgIRQ		dw 3030h
		db 0Dh, 0Ah, 0
msgVRAheader	db ' VRA support: ', 0
msgVRAyes	db 'YES', 0Dh, 0Ah, 0
msgVRAno	db 'NO ', 0
msgInterp	db '(INTERPOLATION: YES)', 0Dh, 0Ah, 0

msgSB16Info	db 0Dh, 0Ah
		db ' Audio Hardware: Sound Blaster 16', 0Dh, 0Ah
		db '      Base Port: '
msgBasePort	db '000h', 0Dh, 0Ah
		db '            IRQ: '
msgIRQnum	db 30h
crlf:		db 0Dh, 0Ah, 0

msg_no_vra:	db 10, 13
		db 'No VRA support ! Only 48 kHZ sample rate supported !', 10, 13, 0

txt_kbit_s	db ' kbit/s', 0

PlayingScreen:
		db  201, 78 dup(205), 187
		db  186, 20 dup(219), " RWC VESA PLAYER v0.2 for TRDOS 386  ", 21 dup(219), 186
		db  204, 78 dup(205), 185
		db  186, 6  dup(32), "<Space>        Play/Pause     ", 4 dup(32), "<N>/<P>        Next/Previous ", 9 dup(32), 186
		db  186, 6  dup(32), "<S>            Stop           ", 4 dup(32), "<Enter>/<G>    Wave Lighting ", 9 dup(32), 186
		db  186, 6  dup(32), "<F>            Forwards       ", 4 dup(32), "<+>/<->        Inc/Dec Volume ", 8 dup(32), 186
		db  186, 6  dup(32), "<B>            Backwards      ", 4 dup(32), "<Q>            Quit Program  ", 9 dup(32), 186
		db  204, 78 dup(205), 185
                db  186, 6  dup(32), "File Name :                   ", 4 dup(32), "File Size :    0             ", 9 dup(32), 186
                db  186, 6  dup(32), "Frequency :    0     Hz       ", 4 dup(32), "Playback  :    0     Hz      ", 9 dup(32), 186
                db  186, 6  dup(32), "Channels  :    0              ", 4 dup(32), "Channels  :    0             ", 9 dup(32), 186
                db  186, 6  dup(32), "Bit Rate  :    0              ", 4 dup(32), "Source    :    0  bits       ", 9 dup(32), 186
		db  200, 78 dup(205), 188
		db  80 dup(32)
improper_samplerate_txt:
read_error_txt:
		db  80 dup(32)
		db  80 dup(32)
		db  80 dup(32)
		db  80 dup(32)
		db  80 dup(32)
		db  80 dup(32)
		db  80 dup(32)
		db  80 dup(32)
		db  80 dup(32)
		db  80 dup(32)
		db  80 dup(32)
		db  80 dup(32)
		db  80 dup(32)
		db  80 dup(32)
		db  80 dup(32)
		db  80 dup(32)
		db  80 dup(32)
		db  80 dup(205)
		db  80 dup(32)
		db  33 dup(32), "00:00 ", 174, 175, " 00:00", 24 dup(32), "VOL 000%"
		db  0

fillblock:
		times 14 db 0FFh
		dw 0FFFFh

colors:		db 0Fh, 0Bh, 0Ah, 0Ch, 0Eh, 09h, 0Dh, 0Fh
ccolor:		db 0Bh
volume_level	db -1
hFile		dd -1

; 23/12/2026
flags:          db 0 

EOF:

; ===========================================================================
; Uninitialized DATA (BSS)
; ===========================================================================

bss_start:

align 4

LFB_ADDR:	rd 1
graphstart:	rd 1
fontbuff1:	rb 256*14
fontbuff2:	rb 256*16
wleds_addr:	rd 80*16
prev_leds:	rd 80
screenpos:	rd 1
wcolor:		rd 1
columns:	rb 1
pbprev:		rb 1

align 4

count           rd 1         

stream_size	rd 1
turn_on_leds	rd 1
sd_count	rd 1
stream_begin	rd 1
fb_count	rd 1
draw_wave_points rd 1

bus_dev_fn	rd 1
dev_vendor	rd 1
NAMBAR		rw 1
NABMBAR		rw 1
audio_io_base	rd 1
ac97_int_ln_reg:
audio_intr	rb 1

argv		rd 1
argvf		rd 1
argvl		rd 1
playback_f	rd 1
playback_c	rd 1

wleds		rb 1
stopped		rb 1
p_mode		rb 1
file_count	rb 1
init_level	rb 1
command		rb 1

align 4

audio_hardware	rb 1
vra		rb 1
srb		rb 1
blocks		rb 1
buffer_size	rd 1

TotalTime	rd 1
ProgressTime	rd 1
timerticks	rd 1

conversion	rd 1
loadsize	rd 1
interpolation	rb 1
counter		rb 1

align 4

; RWC v0.2 State & Stream Variables
rwc_file_size		rd 1
rwc_sample_rate		rd 1
rwc_bit_rate		rd 1
rwc_num_channels	rd 1
rwc_bits_per_sample	rd 1
rwc_total_chunks	rd 1
rwc_orig_bytes		rd 1
rwc_seek_entries	rd 1
rwc_seek_step		rd 1
rwc_first_chunk_off	rd 1
rwc_cur_chunk           rd 1
rwc_step_chunks         rd 1
rwc_out_chunk_bytes     rd 1

rwc_src_frame_size	rd 1
rwc_samples_output_size	rd 1
rwc_enc_m_len		rd 1
rwc_out_ptr		rd 1
rwc_payload_ptr		rd 1
rwc_chunk_ptr           rd 1
rwc_dst_ptr             rd 1
rwc_target_cnt		rd 1
rwc_rem_samples		rd 1
rwc_sb_left		rd 1
rwc_sb_cnt		rd 1
rwc_cur_sh		rd 1
rwc_cur_sm		rd 1
rwc_bit_buf		rd 1
rwc_bit_buf2		rd 1
rwc_bit_idx		rd 1
rwc_tmp_ptr		rd 1
rwc_grp_cnt		rd 1
rwc_s1_tmp		rd 1
rwc_s2_tmp		rd 1
rwc_s3_tmp		rd 1
rwc_side_buf		rw 512

stream_start		rd 1
stream_pos		rd 1
bytes_left		rd 1

align 4096

sounddata		rb 640*4
prev_points		rd 640
rwc_file_name		rb 80
			rd 1
txtfilesize		rb 20

align 4096

decoding_buffer		rb 8192
sample_buffer		rb 36864

end_of_bss:




