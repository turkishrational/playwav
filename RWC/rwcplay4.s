; ****************************************************************************
; rwcplay4.s (for TRDOS 386) -> RWCPLAY4.PRG
; ----------------------------------------------------------------------------
; RWCPLAY4.PRG ! AC'97 & SB16 RWC PLAYER & VGA DEMO program by Erdogan TAN
; Modified from 'twavplay3.s' (Erdogan Tan, 20/02/2025)
;
; Concept & Architecture : Erdogan Tan
; RWC v0.2 Decoder & UI  : Google Gemini (Google AI)
; Date                   : December 26, 2026
; Assembler              : NASM 2.15
; ----------------------------------------------------------------------------
;	   nasm rwcplay4.s -l rwcplay4.txt -o RWCPLAY4.PRG
; ****************************************************************************

_ver 	equ 0
_exit 	equ 1
_fork 	equ 2
_read 	equ 3
_write	equ 4
_open	equ 5
_close 	equ 6
_wait 	equ 7
_creat 	equ 8
_link 	equ 9
_unlink	equ 10
_exec	equ 11
_chdir	equ 12
_time 	equ 13
_mkdir 	equ 14
_chmod	equ 15
_chown	equ 16
_break	equ 17
_stat	equ 18
_seek	equ 19
_tell 	equ 20
_mount	equ 21
_umount	equ 22
_setuid	equ 23
_getuid	equ 24
_stime	equ 25
_quit	equ 26
_intr	equ 27
_fstat	equ 28
_emt 	equ 29
_mdate 	equ 30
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

%macro sys 1-4
    %if %0 >= 2
        mov ebx, %2
        %if %0 >= 3
            mov ecx, %3
            %if %0 = 4
               mov edx, %4
            %endif
        %endif
    %endif
    mov eax, %1
    int 40h
%endmacro

%macro	SbOut	1
%%Wait:
	mov	ah, 0
	int	34h
	or	al, al
	js	short %%Wait
	mov	al, %1
	mov	ah, 1
	int	34h
%endmacro

ENDOFFILE equ 1

[BITS 32]
[ORG 0]

Start:
	sys	_msg, Credits, 255, 0Bh

	mov	ecx, (bss_end - bss_start) / 4
	mov	edi, bss_start
	xor	eax, eax
	rep	stosd

	call	detect_audio_device
	jnc     short GetFileName

_dev_not_ready:
	sys	_msg, noDevMsg, 255, 0Fh
        jmp     Exit

GetFileName:
	mov	esi, esp
	lodsd
	cmp	eax, 2
	jnb	short _x
	jmp	pmsg_usage

_x:
	lodsd
	mov	esi, [esi]

	mov	edi, rwc_file_name
	xor	ecx, ecx
ScanName:
	lodsb
	cmp	al, 0Dh
	jna	short a_4
_y:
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
	jmp	short a_4
a_3:
	dec	edi
	or	ah, ah
	jnz	short a_4
SetExt:
	mov	dword [edi], '.RWC'
	add	edi, 4
a_4:
	mov	byte [edi], 0
	cmp	byte [rwc_file_name], 20h
	ja	short open_rwc_file

pmsg_usage:
	sys	_msg, msg_usage, 255, 0Fh

Exit:
	xor	ebx, ebx
	sys	_exit
halt:
	jmp	short halt

open_rwc_file:
	mov	edx, rwc_file_name
        call    openFile
        jnc     short _z

	sys	_msg, noFileErrMsg, 255, 0Ch
	jmp	short Exit

not_valid_rwc:
	call	closeFile
	sys	_msg, not_valid_rwcf, 255, 0Fh
	jmp	short Exit

_z:
       	call    getRWCParameters
	jc	short not_valid_rwc

	; Fixed 16,384-byte half-buffer (4 RWC chunks) for Mode 12h stereo scope
	cmp	byte [audio_hardware], 1
	jne	short .ac97_sz

	; SB16: loadsize = 16384 bytes, buffersize = 16384 bytes
	mov	dword [loadsize], 16384
	mov	dword [buffersize], 16384
	mov	eax, 256
	mov	cl, [WAVE_BlockAlign]
	shr	cl, 1
	shl	eax, cl
	mov	[g_samples], eax
	jmp	short allocate_dma_buffer

.ac97_sz:
	; AC'97: buffersize = 8192 words (16384 bytes), loadsize = 16384 bytes
	mov	dword [loadsize], 16384
	mov	dword [buffersize], 8192

allocate_dma_buffer:
	cmp	byte [audio_hardware], 1
	jne	short allocate_ac97_buffers

	_16MB	equ 1024*1024*16
	sys	_alloc, dma_buffer, 32768, _16MB
	jc	short syscall_err
	mov	[DMA_phy_buff], eax
	jmp	short audio_hardware_init

allocate_ac97_buffers:
	; 1 page BDL (4096) + 4 pages WAV_BUFFER_1 (16384) + 4 pages WAV_BUFFER_2 (16384) = 9 pages
	sys	_alloc, BDL_BUFFER, 9*4096, 0
	jc	short syscall_err
	mov	[_bdl_buffer], eax

audio_hardware_init:
	call	audio_system_init
	jnc	short write_info
	jmp	Exit

syscall_err:
	sys	_msg, trdos386_err_msg, 255, 0Eh
	jmp	Exit

write_info:
	call	write_audio_dev_info
	call	write_rwc_file_info

	sys	_msg, msgPressAKey, 255, 07h
	xor	ah, ah
	int	32h

	cmp	al, 1Bh
	jne	short _continue
	jmp	Exit

_continue:

PlayNow:
	mov	ecx, 256
	xor	ebx, ebx
	mov	edi, RowOfs
MakeOfs:
	mov	eax, ebx
	shl	eax, 7
	mov	al, 80
	mul	ah
	stosw
	inc	ebx
	loop	MakeOfs

	sys	_video, 0500h
	cmp	eax, 0A0000h
	jne	short syscall_err

setgraphmode:
	mov	ax, 12h
	int	31h
	mov	dx, 3C0h
	xor	al, al
setgraphmodel0:
	mov	ah, 1
	int	34h
	int	34h
	inc	al
	cmp	al, 10h
	jb	short setgraphmodel0
	mov	al, 20h
	int	34h

	call	putlbm

	cmp	byte [audio_hardware], 1
	jne	short skip_sdc

	mov	ebx, sdc_16bit_stereo
	mov	al, [WAVE_BlockAlign]
	cmp	al, 4
	je	short set_sdc_p_ok
	mov	ebx, sdc_8bit_mono
	cmp	al, 1
	je	short set_sdc_p_ok
	mov	ebx, sdc_8bit_stereo
	cmp	byte [WAVE_BitsPerSample], 8
	je	short set_sdc_p_ok
	mov	ebx, sdc_16bit_mono
set_sdc_p_ok:
	mov	[sound_data_copy], ebx

skip_sdc:
	call	PlayRWC
	call	closeFile

	cmp	byte [audio_hardware], 1
	jne	short terminate

	mov	al, [audio_intr]
	xor	ah, ah
	call	set_hardware_int_vector

terminate:
	call	settextmode
	jmp	Exit

openFile:
	sys	_open, edx, 0
	jc	short _of_err
	mov	[FileHandle], eax
_of_err:
	retn

closeFile:
	sys	_close, [FileHandle]
	retn

getRWCParameters:
	sys	_read, [FileHandle], WAVFILEHEADERbuff, 32
	jc	gwavp_stc_retn
	cmp	eax, 32
	jb	gwavp_stc_retn

	cmp	dword [WAVFILEHEADERbuff], 02435752h
	jne	gwavp_stc_retn

	mov	dword [rwc_cur_chunk], 0
	mov	eax, [WAVFILEHEADERbuff + 12]
	mov	[rwc_total_chunks], eax

	movzx	ecx, word [WAVFILEHEADERbuff + 20]
	mov	[rwc_seek_entries], ecx
	movzx	eax, word [WAVFILEHEADERbuff + 22]
	mov	[rwc_seek_step], eax

	mov	eax, ecx
	shl	eax, 2
	add	eax, 32
	mov	[rwc_first_chunk], eax

	sys	_seek, [FileHandle], eax, 0

	mov	word [WAVE_AudioFormat], 1
	movzx	eax, byte [WAVFILEHEADERbuff + 4]
	mov	[rwc_src_channels], al
	movzx	edx, byte [WAVFILEHEADERbuff + 5]
	mov	[rwc_src_bits], dl
	movzx	ecx, word [WAVFILEHEADERbuff + 6]
	mov	[WAVE_SampleRate], cx

	cmp	byte [audio_hardware], 1
	jne	short .ac97_p

	; SB16 Native Mode
	mov	[WAVE_NumChannels], ax
	mov	[WAVE_BitsPerSample], dx
	cmp	edx, 16
	jne	short .sb_ba8
	shl	eax, 1
.sb_ba8:
	mov	[WAVE_BlockAlign], ax
	mov	dword [rwc_out_chunk_bytes], 4096
	mov	eax, [WAVFILEHEADERbuff + 16]
	mov	[DATA_SubchunkSize], eax
	clc
	retn

.ac97_p:
	; AC'97 Fixed 16-bit Stereo Mode
	mov	word [WAVE_NumChannels], 2
	mov	word [WAVE_BitsPerSample], 16
	mov	word [WAVE_BlockAlign], 4
	mov	ecx, 4096
	mov	eax, [WAVFILEHEADERbuff + 16]
	cmp	byte [rwc_src_channels], 1
	jne	short .ac_c8
	shl	ecx, 1
	shl	eax, 1
.ac_c8:
	cmp	byte [rwc_src_bits], 8
	jne	short .ac_st
	shl	ecx, 1
	shl	eax, 1
.ac_st:
	mov	[rwc_out_chunk_bytes], ecx
	mov	[DATA_SubchunkSize], eax
	clc
	retn

gwavp_stc_retn:
	stc
	retn

PlayRWC:
	cmp	byte [audio_hardware], 1
	ja	short playrwc_ac97

playrwc_sb16:
	cmp	byte [stopped], 1
	jb	short playrwc_sb16_@

	mov	byte [stopped], 0
	mov	byte [half_buffer], 1
	jmp	short playrwc_sb16_@@

playrwc_sb16_@:
	mov	al, [IRQnum]
	mov	ah, 1
	mov	edx, IRQnum
	call	set_hardware_int_vector

playrwc_sb16_@@:
	mov	edi, dma_buffer
	call	LoadFromRWC

	mov	eax, [count]
	add	[LoadedDataBytes], eax

	mov	edi, dma_buffer
	add	edi, [loadsize]
	call	LoadFromRWC

	mov	eax, [count]
	add	[LoadedDataBytes], eax

	call	sb16_init_play

	mov	byte [IRQnum], 0
	jmp	SB16_TuneLoop

playrwc_ac97:
	cmp	byte [stopped], 1
	jb	short playrwc_ac97_@

	mov	byte [stopped], 0
	call	ac97_RePlayRWC
	jmp	short AC97_TuneLoop

playrwc_ac97_@:
	call	ac97_init_play

AC97_TuneLoop:
tLWait:
	cmp	byte [stopped], 0
	jna	short tL1
tLWait@:
	cmp	byte [stopped], 3
	jnb	short tL0
	call	checkUpdateEvents
	jnc	short tLWait
tL0:
	jmp	_exitt_
tL1:
	call	updateLVI
	jz	short tL0
	call	checkUpdateEvents
	jc	short tL0
	cmp	byte [stopped], 0
	ja	short tLWait@

	call	getCurrentIndex
	test	al, BIT0
	jz	short tL1

	mov     edi, WAV_BUFFER_1
	mov	[audio_buffer], edi
	call	LoadFromRWC
	jnc	short tL2

_exitt_:
	call	ac97_stop
	retn
tL2:
	mov	eax, [count]
	add	[LoadedDataBytes], eax
tL3:
	call    updateLVI
	jz	short _exitt_
	call	checkUpdateEvents
	jc	short _exitt_
	cmp	byte [stopped], 0
	ja	short tLWait@

	call    getCurrentIndex
	test	al, BIT0
	jnz	short tL3

	mov     edi, WAV_BUFFER_2
	mov	[audio_buffer], edi
	call	LoadFromRWC
	jc	short _exitt_

	mov	eax, [count]
	add	[LoadedDataBytes], eax
	jmp	tLWait

SB16_TuneLoop:
.tLWait:
	cmp	byte [stopped], 0
	jna	short .tL2
.tL1:
	call	checkUpdateEvents
	jnc	short .tLWait
._exit_:
	call	sb16_stop
	retn
.tL2:
	cmp	byte [IRQnum], 0
	jna	short .tL1

	mov 	dx, [audio_io_base]
	add	dl, 0Eh
	mov	ah, 0
	int	34h
	inc	edx
	mov	ah, 0
	int	34h

	xor	byte [half_buffer], 1
	mov	byte [IRQnum], 0

	mov	edi, dma_buffer
	cmp	byte [half_buffer], 0
	jna	short .tL3
	add	edi, [loadsize]
.tL3:
	call	LoadFromRWC
	jc	short ._exit_

	mov	eax, [count]
	add	[LoadedDataBytes], eax
	jmp	short .tL1

c4ue_ok:
	retn

checkUpdateEvents:
	call	check4keyboardstop
	jc	short c4ue_ok

	push	eax
	or	eax, eax
	jz	short c4ue_cpt

	cmp	al, 20h
	jne	short c4ue_chk_s
	cmp	byte [stopped], 0
	ja	short c4ue_chk_ps
	call	audio_pause
	jmp	short c4ue_cpt

c4ue_chk_ps:
	cmp	byte [stopped], 1
	ja	short c4ue_replay
	call	audio_play
	jmp	short c4ue_cpt

c4ue_replay:
	pop	eax
	pop	eax
	call	move_to_beginning
	jmp	PlayRWC

c4ue_chk_s:
	cmp	al, 'S'
	jne	short c4ue_chk_fb
	cmp	byte [stopped], 0
	ja	c4ue_cpt
	call	audio_stop
	jmp	short c4ue_cpt

c4ue_chk_fb:
	cmp	al, 'F'
	jne	short c4ue_chk_b
	call 	move_forward
	jmp	short c4ue_cpt

c4ue_chk_b:
	cmp	al, 'B'
	jne	short c4ue_cpt
	call 	move_backward

c4ue_cpt:
	pop	ecx
	sys	_time, 4
	cmp	eax, [timerticks]
	je	short c4ue_skip_utt
c4ue_utt:
	mov	[timerticks], eax
	jmp	short c4ue_cpt_@
c4ue_skip_utt:
	and	ecx, ecx
	jz	short c4ue_cpt_@
c4ue_vb_ok:
	retn
c4ue_cpt_@:
	cmp	byte [stopped], 0
	ja	short c4ue_vb_ok
	jmp	drawscopes
check4keyboardstop:
	mov	ah, 1
	int	32h
	jz	short _cksr
	xor	ah, ah
	int	32h
clear_keyb_buf:
	push	eax
	mov	ah, 1
	int	32h
	jz	short p_0
	sub	ah, ah
	int	32h
	pop	edx
	jmp	short clear_keyb_buf
p_0:
	pop	eax
	cmp	al, '+'
	jne	short p_1
	inc	byte [volume]
	jmp	short p_2
p_1:
	cmp	al, '-'
	jne	short p_4
	dec	byte [volume]
p_2:
	call	SetPCMOutVolume
_cksr:
	xor	eax, eax
p_3:
	retn
p_4:
	cmp	ah, 01h
	je	short p_quit
	cmp	al, 03h
	je	short p_quit
	cmp	al, 20h
	je	short p_3
	cmp	al, 0Dh
	je	short p_3
	and	al, 0DFh
	cmp	al, 'Q'
	je	short p_quit
	clc
	retn
p_quit:
	stc
	retn

SetPCMOutVolume:
	cmp	byte [audio_hardware], 1
	je	short sb16_set_volume

ac97_set_volume:
	mov	al, [volume]
	mov	ah, 31
	cmp	al, ah
	jna	short _ac97sv_@
	mov	al, ah
	mov	[volume], al
_ac97sv_@:
	sub	ah, al
	mov	al, ah
	mov	dx, [NAMBAR]
	add	dx, CODEC_PCM_OUT_REG
	mov	ebx, eax
	mov	ah, 3
	int	34h
	retn

sb16_set_volume:
	mov	al, [volume]
	mov	ah, 15
	cmp	al, ah
	jna	short _sb16sv_@
	mov	al, ah
	mov	[volume], al
_sb16sv_@:
	push	eax
	mov	dx, [audio_io_base]
	add	dl, 4
	mov	al, 22h
	mov	ah, 1
	int	34h
	pop	eax
	mov	bl, 11h
	mul	bl
	inc	edx
	mov	ah, 1
	int	34h
	retn

move_backward:
move_forward:
	mov	cl, al

move_backward_or_forward:
	mov	eax, 5
	movzx	ebx, word [WAVE_BlockAlign]
	mul	ebx
	mov	bx, [WAVE_SampleRate]
	mul	ebx

	cmp	cl, 'B'
	mov	ecx, [LoadedDataBytes]
	jne	short move_fw
move_bw:
	sub	ecx, eax
	jnc	short move_file_pointer
move_to_beginning:
	xor	ecx, ecx
	jmp	short move_file_pointer
move_fw:
	add	ecx, eax
	jc	short move_to_end
	mov	ebx, [DATA_SubchunkSize]
	cmp	ecx, ebx
	jna	short move_file_pointer
move_to_end:
	mov	ecx, ebx
move_file_pointer:
	and	byte [flags], ~ENDOFFILE
	mov	eax, ecx
	xor	edx, edx
	div	dword [rwc_out_chunk_bytes]
	mov	ebx, [rwc_total_chunks]
	test	ebx, ebx
	jz	short .chk_ok
	dec	ebx
	cmp	eax, ebx
	jbe	short .chk_ok
	mov	eax, ebx
.chk_ok:
	mov	[rwc_cur_chunk], eax
	mov	edx, eax
	imul	edx, [rwc_out_chunk_bytes]
	mov	[LoadedDataBytes], edx

	mov	ecx, [rwc_seek_step]
	test	ecx, ecx
	jz	short .sk_start
	cmp	dword [rwc_seek_entries], 0
	je	short .sk_start

	xor	edx, edx
	div	ecx
	cmp	eax, [rwc_seek_entries]
	jb	short .sk_eok
	mov	eax, [rwc_seek_entries]
	dec	eax
	mov	edx, eax
	imul	edx, ecx
	mov	esi, [rwc_cur_chunk]
	sub	esi, edx
	mov	edx, esi
.sk_eok:
	mov	esi, edx
	lea	ecx, [32 + eax * 4]
	sys	_seek, [FileHandle], ecx, 0
	sys	_read, [FileHandle], rwc_io_buf, 4
	mov	ecx, [rwc_io_buf]
	sys	_seek, [FileHandle], ecx, 0
	jmp	short .sk_walk

.sk_start:
	mov	esi, [rwc_cur_chunk]
	mov	ecx, [rwc_first_chunk]
	sys	_seek, [FileHandle], ecx, 0

.sk_walk:
	test	esi, esi
	jz	short .sk_done
.sk_wlp:
	sys	_read, [FileHandle], rwc_io_buf, 8
	cmp	eax, 8
	jb	short .sk_done
	movzx	ecx, word [rwc_io_buf]
	sys	_seek, [FileHandle], ecx, 1
	dec	esi
	jnz	short .sk_wlp
.sk_done:
	retn

LoadFromRWC:
	test	byte [flags], ENDOFFILE
	jz	short .go
	stc
	retn
.go:
	mov	[rwc_dst_ptr], edi
	mov	dword [count], 0
.lp:
	call	rwc_decode_to_edi_32
	jc	short .eof
	mov	eax, [rwc_out_chunk_bytes]
	add	[count], eax
	add	edi, eax
	cmp	dword [count], 16384
	jb	short .lp
	clc
	retn
.eof:
	mov	edi, [rwc_dst_ptr]
	mov	eax, [count]
	add	edi, eax
	mov	ecx, 16384
	sub	ecx, eax
	xor	eax, eax
	cmp	byte [audio_hardware], 1
	jne	short .pad
	cmp	byte [WAVE_BitsPerSample], 8
	ja	short .pad
	mov	al, 80h
.pad:
	rep	stosb
	or	byte [flags], ENDOFFILE
	retn

rwc_decode_to_edi_32:
	pushad
	mov	[rwc_out_ptr], edi
	sys	_read, [FileHandle], rwc_io_buf, 8
	jc	.eof
	cmp	eax, 8
	jb	.eof

	mov	eax, [rwc_io_buf]
	movzx	edx, ax
	shr	eax, 16
	mov	[rwc_enc_m_len], eax
	cmp	edx, 2500
	ja	.eof

	sys	_read, [FileHandle], rwc_io_buf + 8, edx
	jc	.eof
	cmp	eax, edx
	jb	.eof

	cmp	byte [rwc_src_bits], 8
	je	.dec_8bit

	cmp	byte [rwc_src_channels], 1
	je	short .dec_16_mono

	mov	esi, rwc_io_buf + 8
	mov	edi, [rwc_out_ptr]
	mov	dword [rwc_target_cnt], 1024
	call	rwc_decode_mid_32

	mov	esi, rwc_io_buf + 8
	add	esi, [rwc_enc_m_len]
	mov	edi, rwc_side_buf
	mov	dword [rwc_target_cnt], 256
	call	rwc_decode_side_32

	mov	edi, [rwc_out_ptr]
	mov	ecx, 256
	call	rwc_merge_side_4to1_32
	jmp	.ok

.dec_16_mono:
	mov	esi, rwc_io_buf + 8
	mov	edi, [rwc_out_ptr]
	mov	dword [rwc_target_cnt], 2048
	cmp	word [WAVE_NumChannels], 2
	je	short .m16_st
	call	rwc_decode_side_32
	jmp	.ok
.m16_st:
	call	rwc_decode_mono_32
	jmp	.ok

.dec_8bit:
	cmp	word [WAVE_BitsPerSample], 16
	je	.dec_8_ac97

	cmp	byte [rwc_src_channels], 1
	je	short .sb8_mono

	mov	esi, rwc_io_buf + 8
	mov	edi, rwc_pcm16_tmp
	mov	dword [rwc_target_cnt], 2048
	call	rwc_decode_mid_32

	mov	esi, rwc_io_buf + 8
	add	esi, [rwc_enc_m_len]
	mov	edi, rwc_side_buf
	mov	dword [rwc_target_cnt], 512
	call	rwc_decode_side_32

	mov	edi, rwc_pcm16_tmp
	mov	ecx, 512
	call	rwc_merge_side_4to1_32
	jmp	short .pack8

.sb8_mono:
	mov	esi, rwc_io_buf + 8
	mov	edi, rwc_pcm16_tmp
	mov	dword [rwc_target_cnt], 4096
	call	rwc_decode_side_32

.pack8:
	mov	esi, rwc_pcm16_tmp
	mov	edi, [rwc_out_ptr]
	mov	ecx, 4096
.p8_lp:
	movsx	eax, word [esi]
	add	esi, 2
	add	eax, 128
	sar	eax, 8
	add	eax, 128
	cmp	eax, 255
	jle	short .p8_hi
	mov	eax, 255
.p8_hi:
	test	eax, eax
	jns	short .p8_lo
	xor	eax, eax
.p8_lo:
	stosb
	dec	ecx
	jnz	short .p8_lp
	jmp	short .ok

.dec_8_ac97:
	cmp	byte [rwc_src_channels], 1
	je	short .ac8_mono

	mov	esi, rwc_io_buf + 8
	mov	edi, [rwc_out_ptr]
	mov	dword [rwc_target_cnt], 2048
	call	rwc_decode_mid_32

	mov	esi, rwc_io_buf + 8
	add	esi, [rwc_enc_m_len]
	mov	edi, rwc_side_buf
	mov	dword [rwc_target_cnt], 512
	call	rwc_decode_side_32

	mov	edi, [rwc_out_ptr]
	mov	ecx, 512
	call	rwc_merge_side_4to1_32
	jmp	short .ok

.ac8_mono:
	mov	esi, rwc_io_buf + 8
	mov	edi, [rwc_out_ptr]
	mov	dword [rwc_target_cnt], 4096
	call	rwc_decode_mono_32

.ok:
	inc	dword [rwc_cur_chunk]
	popad
	clc
	retn
.eof:
	popad
	stc
	retn

%macro RECONSTRUCT_V2_32 0
	shl	edx, cl
	mov	eax, [rwc_cur_sm]
	test	eax, eax
	jnz	short %%not_sm0
	mov	eax, ebx
	jmp	short %%pred_ok
%%not_sm0:
	mov	ecx, ebx
	sub	ecx, ebp
	cmp	eax, 2
	je	short %%sm2
	ja	short %%sm3
	sar	ecx, 2
	jmp	short %%add_p
%%sm2:
	sar	ecx, 1
	jmp	short %%add_p
%%sm3:
	mov	eax, ecx
	sar	eax, 2
	sub	ecx, eax
%%add_p:
	lea	eax, [ebx + ecx]
	cmp	eax, 32767
	jle	short %%p_min
	mov	eax, 32767
%%p_min:
	cmp	eax, -32768
	jge	short %%pred_ok
	mov	eax, -32768
%%pred_ok:
	add	eax, edx
	cmp	eax, 32767
	jle	short %%r_min
	mov	eax, 32767
%%r_min:
	cmp	eax, -32768
	jge	short %%r_ok
	mov	eax, -32768
%%r_ok:
	mov	ebp, ebx
	mov	ebx, eax
	mov	ecx, [rwc_cur_sh]
%endmacro

%macro EMIT_32 1
%if %1 == 0
	mov	[edi], ax
	add	edi, 4
%elif %1 == 1
	mov	[edi], ax
	add	edi, 2
%elif %1 == 2
	mov	[edi], ax
	mov	[edi + 2], ax
	add	edi, 4
%endif
%endmacro

%macro DECODE_CHANNEL_32 1
	lodsw
	EMIT_32 %1
	movsx	ebp, ax
	lodsw
	EMIT_32 %1
	movsx	ebx, ax

	movzx	eax, byte [esi]
	mov	[rwc_sb_left], eax
	add	esi, 2

	mov	eax, [rwc_target_cnt]
	sub	eax, 2
	mov	[rwc_rem_samples], eax

%%sb_loop:
	cmp	dword [rwc_sb_left], 0
	je	%%done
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
	jnb	short %%cnt_ok
	mov	edx, [rwc_rem_samples]
%%cnt_ok:
	mov	[rwc_sb_cnt], edx
	sub	[rwc_rem_samples], edx

	mov	ecx, [rwc_cur_sh]

	cmp	eax, 1
	je	%%mode_2bit
	cmp	eax, 2
	je	%%mode_3bit
	cmp	eax, 3
	je	%%mode_4bit

	cmp	ecx, 15
	jne	%%mode_1bit
%%loop_0bit:
	xor	edx, edx
	RECONSTRUCT_V2_32
	EMIT_32 %1
	dec	dword [rwc_sb_cnt]
	jnz	%%loop_0bit
	jmp	%%sb_loop

%%mode_1bit:
	mov	eax, [esi]
	bswap	eax
	add	esi, 4
	mov	[rwc_bit_buf], eax
%%loop_1bit:
	mov	eax, [rwc_bit_buf]
	shl	eax, 1
	mov	[rwc_bit_buf], eax
	mov	edx, 1
	jc	short %%b1_ok
	mov	edx, -1
%%b1_ok:
	RECONSTRUCT_V2_32
	EMIT_32 %1
	dec	dword [rwc_sb_cnt]
	jnz	%%loop_1bit
	jmp	%%sb_loop

%%mode_2bit:
	mov	eax, [esi]
	bswap	eax
	mov	[rwc_bit_buf], eax
	mov	eax, [esi + 4]
	bswap	eax
	mov	[rwc_bit_buf2], eax
	add	esi, 8

	mov	dword [rwc_bit_idx], 0
%%loop_2bit:
	cmp	dword [rwc_bit_idx], 16
	jne	short %%no_swap2
	mov	eax, [rwc_bit_buf2]
	mov	[rwc_bit_buf], eax
%%no_swap2:
	mov	edx, [rwc_bit_buf]
	mov	eax, edx
	shl	eax, 2
	mov	[rwc_bit_buf], eax
	sar	edx, 30
	RECONSTRUCT_V2_32
	EMIT_32 %1
	inc	dword [rwc_bit_idx]
	dec	dword [rwc_sb_cnt]
	jnz	%%loop_2bit
	jmp	%%sb_loop

%%mode_3bit:
	mov	[rwc_tmp_ptr], esi
	add	esi, 12
%%grp3_loop:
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
	jnb	short %%g3_ok
	mov	eax, [rwc_sb_cnt]
%%g3_ok:
	sub	[rwc_sb_cnt], eax
	mov	[rwc_grp_cnt], eax
%%s3_loop:
	mov	edx, [rwc_bit_buf]
	mov	eax, edx
	shl	eax, 3
	mov	[rwc_bit_buf], eax
	sar	edx, 29
	RECONSTRUCT_V2_32
	EMIT_32 %1
	dec	dword [rwc_grp_cnt]
	jnz	%%s3_loop
	cmp	dword [rwc_sb_cnt], 0
	jnz	%%grp3_loop
	jmp	%%sb_loop

%%mode_4bit:
	mov	[rwc_tmp_ptr], esi
	add	esi, 16
	mov	dword [rwc_bit_idx], 0
%%loop_4bit:
	mov	eax, [rwc_bit_idx]
	mov	edx, eax
	shr	eax, 1
	add	eax, [rwc_tmp_ptr]
	movsx	eax, byte [eax]
	test	edx, 1
	jz	short %%n4_hi
	shl	al, 4
%%n4_hi:
	sar	al, 4
	movsx	edx, al
	RECONSTRUCT_V2_32
	EMIT_32 %1
	inc	dword [rwc_bit_idx]
	dec	dword [rwc_sb_cnt]
	jnz	%%loop_4bit
	jmp	%%sb_loop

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
	mov	edx, %1
	sar	edx, 1
	movsx	ecx, word [edi]
	lea	eax, [ecx + edx]
	cmp	eax, 32767
	jle	short %%ml_min
	mov	eax, 32767
%%ml_min:
	cmp	eax, -32768
	jge	short %%ml_ok
	mov	eax, -32768
%%ml_ok:
	mov	[edi], ax
	mov	eax, ecx
	sub	eax, edx
	cmp	eax, 32767
	jle	short %%mr_min
	mov	eax, 32767
%%mr_min:
	cmp	eax, -32768
	jge	short %%mr_ok
	mov	eax, -32768
%%mr_ok:
	mov	[edi + 2], ax
	add	edi, 4
%endmacro

rwc_merge_side_4to1_32:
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
	MERGE_ONE_32 ebx
	MERGE_ONE_32 dword [rwc_s1_tmp]
	MERGE_ONE_32 dword [rwc_s2_tmp]
	MERGE_ONE_32 dword [rwc_s3_tmp]

        dec	dword [rwc_rem_samples]
        jnz	.m4_loop
        retn

write_audio_dev_info:
	xor	ebx, ebx
	cmp	byte [audio_hardware], 1
	jne	short write_ac97_pci_dev_info

write_sb16_dev_info:
	mov	eax, [audio_io_base]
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
	mov	al, [ebx+hex_chars]
	mov	[msgBasePort], al

	mov	al, [audio_intr]
	add	al, 30h
	mov	[msgSB16IRQ], al

	sys	_msg, msgSB16Info, 255, 07h
	retn

write_ac97_pci_dev_info:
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
	and	bl, 7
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
	add	ax, 3030h
	mov	[msgIRQ], ax
	cmp	al, 30h
	jne	short _w_ac97imsg_
	mov	al, [msgIRQ+1]
	mov	ah, ' '
	mov	[msgIRQ], ax
_w_ac97imsg_:
	sys	_msg, msgAC97Info, 255, 07h

write_VRA_info:
	sys	_msg, msgVRAheader, 255, 07h
	cmp	byte [VRA], 0
	jna	short _w_VRAi_no
_w_VRAi_yes:
	sys	_msg, msgVRAyes, 255, 07h
	retn
_w_VRAi_no:
	sys	_msg, msgVRAno, 255, 07h
	retn

write_rwc_file_info:
	sys	_msg, msgRwcFileName, 255, 0Fh
	sys	_msg, rwc_file_name, 255, 0Fh

write_sample_rate:
	mov	ax, [WAVE_SampleRate]
	xor	edx, edx
	mov	cx, 10
	div	cx
	add	[msgHertz+4], dl
	sub	edx, edx
	div	cx
	add	[msgHertz+3], dl
	sub	edx, edx
	div	cx
	add	[msgHertz+2], dl
	sub	edx, edx
	div	cx
	add	[msgHertz+1], dl
	add	[msgHertz], al

	sys	_msg, msgSampleRate, 255, 0Fh

	mov	esi, msg16Bits
	cmp	byte [rwc_src_bits], 16
	je	short wsr_1
	mov	esi, msg8Bits
wsr_1:
	sys	_msg, esi, 255, 0Fh

	mov	esi, msgMono
	cmp	byte [rwc_src_channels], 1
	je	short wsr_2
	mov	esi, msgStereo
wsr_2:
	sys	_msg, esi, 255, 0Fh
        retn

audio_system_init:
	cmp	byte [audio_hardware], 1
	je	short sb16_init

	call	ac97_init
	jnc	short init_ok
	mov	esi, ac97_init_err_msg

init_error:
	sys	_msg, esi, 255, 0Fh
	stc
init_ok:
	retn

sb16_init:
	mov	ebx, [DMA_phy_buff]
	mov	ecx, [buffersize]
	shl	ecx, 1

	cmp	byte [WAVE_BitsPerSample], 16
	jne	short sbInit_0

	shr	ecx, 1
	dec	ecx
	shr	ebx, 1

	mov	al, 05h
	mov	dx, 0D4h
	mov	ah, 1
	int	34h

	xor	al, al
	mov	dl, 0D8h
	int	34h

	mov	al, bl
	mov	dl, 0C4h
	int	34h

	mov	al, bh
	int	34h

	shr	ebx, 15
	and	bl, 0FEh

	mov	al, bl
	mov	dl, 8Bh
	int	34h

	mov	al, cl
	mov	dl, 0C6h
	int	34h

	mov	al, ch
	int	34h

	mov	al, 59h
	mov	dl, 0D6h
	int	34h

	mov	al, 01h
	mov	dl, 0D4h
	int	34h
	jmp	short ResetDsp

sbInit_0:
	dec	ecx
	mov	al, 05h
	mov	dx, 0Ah
	mov	ah, 1
	int	34h

	xor	al, al
	mov	dl, 0Ch
	int	34h

	mov	al, bl
	mov	dl, 02h
	int	34h

	mov	al, bh
	int	34h

	shr	ebx, 16
	mov	al, bl
	mov	dl, 83h
	int	34h

	mov	al, cl
	mov	dl, 03h
	int	34h

	mov	al, ch
	int	34h

	mov	al, 59h
	mov	dl, 0Bh
	int	34h

	mov	al, 01h
	mov	dl, 0Ah
	int	34h

ResetDsp:
	mov	dx, [audio_io_base]
	add	dl, 06h
	mov	al, 1
	mov	ah, 1
	int	34h

	xor	eax, eax
	int	34h
	int	34h

	inc	ah
	int	34h

	mov	cx, 100
	sub	ah, ah
WaitId:
	mov	dx, [audio_io_base]
	add	dl, 0Eh
	int	34h
	or	al, al
	jns	short sb_next

sb_GetId:
	mov	dx, [audio_io_base]
	add	dl, 0Ah
	int	34h
	cmp	al, 0AAh
	je	short SbOk
sb_next:
	loop	WaitId

	mov	esi, sb16_init_err_msg
	jmp	init_error

SbOk:
	retn

sb16_init_play:
	mov	dx, [audio_io_base]
	add	dl, 0Ch
	SbOut	0D1h
	SbOut	41h
	mov	bx, [WAVE_SampleRate]
	SbOut	bh
	SbOut	bl

StartDMA:
	cmp	byte [WAVE_BitsPerSample], 16
	je	short sb_play_1
	mov	bx, 0C6h
	cmp	byte [WAVE_NumChannels], 2
	jb	short sb_play_2
	mov	bh, 20h
	jmp	short sb_play_2
sb_play_1:
	mov	bx, 10B6h
	cmp	byte [WAVE_NumChannels], 2
	jb	short sb_play_2
	add	bh, 20h
sb_play_2:
	SbOut   bl
	SbOut	bh

	mov	ebx, [buffersize]
	cmp	byte [WAVE_BitsPerSample], 16
	jne	short sb_play_3
	shr	ebx, 1
sb_play_3:
	dec	ebx
	SbOut   bl
	SbOut   bh

	mov	byte [volume], 13
	call	SetPCMOutVolume
	retn

sb16_stop:
	mov	dx, [audio_io_base]
	add	dl, 0Ch
	mov	bl, 0D9h
	cmp	byte [WAVE_BitsPerSample], 16
	je	short sb16_stop_1
	inc	bl
sb16_stop_1:
	SbOut	bl
	xor	al, al
	mov	ah, 1
	cmp	byte [WAVE_BitsPerSample], 16
	je	short sb16_stop_2
	mov	dx, 0Ch
	int	34h
	jmp	short sb16_stop_3
sb16_stop_2:
	mov	dx, 0D8h
	int	34h
sb16_stop_3:
	mov	byte [stopped], 2
SbDone:
	mov	dx, [audio_io_base]
	add	dl, 0Ch
	SbOut   0D0h
	SbOut   0D3h
sb16_stop_4:
	retn

sb16_pause:
	mov	byte [stopped], 1
	mov	dx, [audio_io_base]
	add	dl, 0Ch
	cmp	byte [WAVE_BitsPerSample], 16
	je	short sb_pause_1
	mov	bl, 0D0h
	jmp	short sb_pause_2
sb_pause_1:
	mov	bl, 0D5h
sb_pause_2:
	SbOut   bl
sb_pause_3:
	retn

sb16_play:
sb16_continue:
	mov	byte [stopped], 0
	mov	dx, [audio_io_base]
	add	dl, 0Ch
	cmp	byte [WAVE_BitsPerSample], 16
	je	short sb_cont_1
	mov	bl, 0D4h
	jmp	short sb_cont_2
sb_cont_1:
	mov	bl, 0D6h
sb_cont_2:
	SbOut   bl
sb_cont_3:
	retn

ac97_init:
	AC97_EA_VRA equ BIT0

init_ac97_controller:
	mov	eax, [bus_dev_fn]
	mov	al, PCI_CMD_REG
	call	pciRegRead16
	or      dl, IO_ENA+BM_ENA
	call	pciRegWrite16

init_ac97_codec:
	mov	ebp, 40
_initc_1:
	mov	dx, GLOB_STS_REG
	add	dx, [NABMBAR]
	mov	ah, 4
	int	34h
	call	delay1_4ms
	cmp	eax, 0FFFFFFFFh
	jne	short _initc_3
_initc_2:
	dec	ebp
	jz	short _ac97_codec_ready
	call	delay_100ms
	jmp	short _initc_1
_initc_3:
	test	eax, CTRL_ST_CREADY
	jnz	short _ac97_codec_ready
	cmp	byte [reset], 1
	jnb	short _initc_2
	call	reset_ac97_codec
	mov	byte [reset], 1
	jmp	short _initc_2

_ac97_codec_ready:
	mov	dx, [NAMBAR]
	mov	ebx, eax
	mov	ah, 3
	int	34h
	call	delay_100ms

	or	ebp, ebp
	jnz	short _ac97_codec_init_ok

	mov	dx, [NAMBAR]
	add	dx, CODEC_REG_POWERDOWN
	xor	ebx, ebx
	mov	ah, 3
	int	34h

	mov	ecx, 1000
_ac97_codec_rloop:
	call	delay1_4ms
	mov	dx, [NAMBAR]
	add	dx, CODEC_REG_POWERDOWN
	mov	ah, 2
	int	34h
	and	ax, 0Fh
	cmp	al, 0Fh
	je	short _ac97_codec_init_ok
	loop	_ac97_codec_rloop
	retn

_ac97_codec_init_ok:
	call 	reset_ac97_controller
	call	delay1_4ms

setup_ac97_codec:
	cmp	word [WAVE_SampleRate], 48000
	je	skip_rate

	mov	dx, [NAMBAR]
	add	dx, CODEC_EXT_AUDIO_CTRL_REG
	mov	ah, 2
	int	34h
	call	delay1_4ms

	and	al, ~(BIT1+BIT0)
	mov	ebx, eax
	mov	dx, [NAMBAR]
	add	dx, CODEC_EXT_AUDIO_CTRL_REG
	mov	ah, 3
	int	34h

	call	check_vra
	cmp	byte [VRA], 0
	jna	short skip_rate

	mov	dx, [NAMBAR]
	add	dx, CODEC_EXT_AUDIO_CTRL_REG
	mov	ah, 2
	int	34h
	or	al, AC97_EA_VRA
	mov	dx, [NAMBAR]
	add	dx, CODEC_EXT_AUDIO_CTRL_REG
	mov	ebx, eax
	mov	ah, 3
	int	34h

	mov	ecx, 10
check_vra_loop:
	call	delay1_4ms
	mov	dx, [NAMBAR]
	add	dx, CODEC_EXT_AUDIO_CTRL_REG
	mov	ah, 2
	int	34h
	test	al, AC97_EA_VRA
	jnz	short set_rate
	loop	check_vra_loop

	mov	byte [VRA], 0
	jmp	short skip_rate

set_rate:
	mov    	dx, [NAMBAR]
	add    	dx, CODEC_PCM_FRONT_DACRATE_REG
	mov	bx, [WAVE_SampleRate]
	mov	ah, 3
	int	34h
	call	delay1_4ms

skip_rate:
	mov	dx, [NAMBAR]
	add	dx, CODEC_MASTER_VOL_REG
	mov	bx, 0202h
	mov	ah, 3
	int	34h
	call	delay1_4ms

	mov	dx, [NAMBAR]
	add	dx, CODEC_PCM_OUT_REG
	mov	bx, 0202h
	mov	ah, 3
	int	34h

	mov	byte [volume], 29
	retn

reset_ac97_controller:
	xor	eax, eax
	mov	dx, PI_CR_REG
	add	dx, [NABMBAR]
	mov	ah, 1
	int	34h
	mov	dx, PO_CR_REG
	add	dx, [NABMBAR]
	int	34h
	mov	dx, MC_CR_REG
	add	dx, [NABMBAR]
	int	34h
	mov	al, RR
	mov	dx, PI_CR_REG
	add	dx, [NABMBAR]
	int	34h
	mov	dx, PO_CR_REG
	add	dx, [NABMBAR]
	int	34h
	mov	dx, MC_CR_REG
	add	dx, [NABMBAR]
	int	34h
	retn

reset_ac97_codec:
	mov	dx, GLOB_CNT_REG
	add	dx, [NABMBAR]
	mov	ah, 4
	int	34h
	test	al, 2
	jz	short _r_ac97codec_cold
	call	warm_ac97codec_reset
	jnc	short _r_ac97codec_ok
_r_ac97codec_cold:
	call	cold_ac97codec_reset
	jnc	short _r_ac97codec_ok
	retn
_r_ac97codec_ok:
	xor	eax, eax
	inc	eax
	retn

warm_ac97codec_reset:
	mov	dx, GLOB_CNT_REG
	add	dx, [NABMBAR]
	mov	ebx, 6
	mov	ah, 5
	int	34h
	mov	ecx, 10
_warm_ac97c_rst_wait:
	call	delay_100ms
	mov	dx, GLOB_STS_REG
	add	dx, [NABMBAR]
	mov	ah, 4
	int	34h
	test	eax, CTRL_ST_CREADY
	jnz	short _warm_ac97c_rst_ok
	dec	ecx
	jnz	short _warm_ac97c_rst_wait
	stc
_warm_ac97c_rst_ok:
	retn

cold_ac97codec_reset:
	mov	dx, GLOB_CNT_REG
	add	dx, [NABMBAR]
	mov	ebx, 2
	mov	ah, 5
	int	34h
	call	delay_100ms
	call	delay_100ms
	call	delay_100ms
	call	delay_100ms
	mov	ecx, 16
_cold_ac97c_rst_wait:
	mov	dx, GLOB_STS_REG
	add	dx, [NABMBAR]
	mov	ah, 4
	int	34h
	test	eax, CTRL_ST_CREADY
	jnz	short _cold_ac97c_rst_ok
	call	delay_100ms
	dec	ecx
	jnz	short _cold_ac97c_rst_wait
	stc
_cold_ac97c_rst_ok:
	retn
check_vra:
	mov	byte [VRA], 1
	mov	dx, [NAMBAR]
	add	dx, CODEC_EXT_AUDIO_REG
	mov	ah, 2
	int	34h
	test	al, BIT0
	jnz	short check_vra_ok
	mov	byte [VRA], 0
check_vra_ok:
	retn

ac97_init_play:
	mov	ebx, [_bdl_buffer]
	add	ebx, 4096
	mov	edi, BDL_BUFFER
	mov	ecx, 16
_0:
	mov	eax, ebx
	stosd
	mov	eax, [buffersize]
	or	eax, BUP
	stosd
	mov	eax, ebx
	add	eax, 16384
	stosd
	mov	eax, [buffersize]
	or	eax, BUP
	stosd
	loop	_0
ac97_RePlayRWC:
	mov     edi, WAV_BUFFER_1
	mov	[audio_buffer], edi
	call	LoadFromRWC
	mov	eax, [count]
	add	[LoadedDataBytes], eax
	mov     edi, WAV_BUFFER_2
	mov	[audio_buffer], edi
	call	LoadFromRWC
	mov	eax, [count]
	add	[LoadedDataBytes], eax
	mov	ebx, [_bdl_buffer]
	mov	dx, [NABMBAR]
	add	dx, PO_BDBAR_REG
	mov	ah, 5
	int	34h
	mov	al, 31
	call	setLastValidIndex
	call	SetPCMOutVolume
	mov	dx, [NABMBAR]
	add	dx, PO_CR_REG
	mov	al, RPBM
	mov	ah, 1
	int	34h
	retn
audio_stop:
	cmp	byte [audio_hardware], 1
	ja	short ac97_stop
	jmp	sb16_stop
ac97_stop:
	mov	byte [stopped], 2
ac97_po_cmd@:
	xor	al, al
ac97_po_cmd:
	mov     dx, [NABMBAR]
	add     dx, PO_CR_REG
	mov	ah, 1
	int	34h
	retn
audio_pause:
	cmp	byte [audio_hardware], 1
	ja	short ac97_pause
	jmp	sb16_pause
ac97_pause:
	mov	byte [stopped], 1
	jmp	short ac97_po_cmd@
audio_play:
	cmp	byte [audio_hardware], 1
	ja	short ac97_play
	jmp	sb16_play
ac97_play:
	mov	byte [stopped], 0
	mov	al, RPBM
	jmp	short ac97_po_cmd

	PORTB		EQU 061h
	REFRESH_STATUS	EQU 010h

delay_100ms:
	push	ecx
	mov	ecx, 400
_delay_x_ms:
	call	delay1_4ms
	loop	_delay_x_ms
	pop	ecx
	retn
delay1_4ms:
	push	eax
	push	ecx
	push	ebx
	push	edx
	mov	ecx, 16
	mov	dx, PORTB
	mov	ah, 0
	int	34h
	and	al, REFRESH_STATUS
	mov	bl, al
	inc	ecx
_d4ms1:
	mov	dx, PORTB
	mov	ah, 0
	int	34h
	and	al, REFRESH_STATUS
	cmp	bl, al
	je	short _d4ms1
	mov	bl, al
	dec	ecx
	jnz	short _d4ms1
	pop	edx
	pop	ebx
	pop	ecx
	pop	eax
	retn

getCurrentIndex:
	mov	dx, [NABMBAR]
	add	dx, PO_CIV_REG
	mov	ah, 0
	int	34h
uLVI2:
	retn

updateLVI:
	mov	dx, [NABMBAR]
	add	dx, PO_CIV_REG
	mov	ah, 2
	int	34h
	cmp	al, ah
	jne	short uLVI2
	call	getCurrentIndex
	test	byte [flags], ENDOFFILE
	jz	short uLVI0
	push	eax
	mov	dx, [NABMBAR]
	add	dx, PO_SR_REG
	mov	ah, 2
	int	34h
	test	al, 3
	pop	eax
	jz	short uLVI1
	xor	eax, eax
	retn

uLVI0:
	dec	al
	and	al, 1Fh
uLVI1:
setLastValidIndex:
	mov	dx, [NABMBAR]
	add	dx, PO_LVI_REG
	mov	ah, 1
	int	34h
	retn

detect_audio_device:
	call	DetectSB16
	jnc	short detected
	call	DetectAC97
	jc	short not_detected
	inc	byte [audio_hardware]
detected:
	inc	byte [audio_hardware]
not_detected:
	retn

DetectAC97:
	mov	esi, valid_ids
	mov	ecx, valid_id_count
pfd_1:
lodsd
	call	pciFindDevice
	jnc	short d_ac97_1
	loop	pfd_1
	retn
d_ac97_1:
	mov	[bus_dev_fn], eax
	mov	[dev_vendor], edx
	mov	al, NAMBAR_REG
	call	pciRegRead16
	and	dl, 0FEh
	mov	[NAMBAR], dx
	mov	al, NABMBAR_REG
	call	pciRegRead16
	and	dl, 0C0h
	mov	[NABMBAR], dx
	mov	al, AC97_INT_LINE
	call	pciRegRead8
	mov	[ac97_int_ln_reg], dl
	retn

	NOT_PCI32_PCI16	EQU 03FFFFFFFh
	NOT_BIT31	EQU 7FFFFFFFh

pciFindDevice:
	mov	ebx, eax
	mov	edi, 80000000h
nextPCIdevice:
	mov	eax, edi
	call	pciRegRead32
	cmp	edx, ebx
	je	short PCIScanExit
	cmp	edi, 80FFF800h
	jnb	short pfd_nf
	add	edi, 100h
	jmp	short nextPCIdevice
pfd_nf:
	stc
	retn

PCIScanExit:
	mov	eax, NOT_BIT31
	and	eax, edi
	retn

pciRegRead:
	push	ebx
	push	ecx
	mov	ebx, eax
	mov	cl, dh
	and	eax, NOT_PCI32_PCI16
	or	eax, BIT31
	and	al, ~3
	mov	dx, PCI_INDEX_PORT
	push	ebx
	mov	ebx, eax
	mov	ah, 5
	int	34h
	pop	ebx
	mov	dx, PCI_DATA_PORT
	mov	al, bl
	and	al, 3
	add	dl, al
	test	ebx, PCI32+PCI16
	jnz	short _pregr0
	mov	ah, 0
	int	34h
	mov	dl, al
	mov	dh, cl
	jmp	short _pregr2
_pregr0:
	test	ebx, PCI32
	jnz	short _pregr1
	mov	ah, 2
	int	34h
	mov	dx, ax
	jmp	short _pregr2
_pregr1:
	mov	ah, 4
	int	34h
	mov	edx, eax
_pregr2:
	mov	eax, ebx
	and	eax, NOT_PCI32_PCI16
	pop	ecx
	pop	ebx
	retn

pciRegRead8:
	and	eax, NOT_PCI32_PCI16
	jmp	short pciRegRead
pciRegRead16:
	and	eax, NOT_PCI32_PCI16
	or	eax, PCI16
	jmp	short pciRegRead
pciRegRead32:
	and	eax, NOT_PCI32_PCI16
	or	eax, PCI32
	jmp	pciRegRead

pciRegWrite:
	push	ebx
	push	ecx
	mov	ebx, eax
	mov	ecx, edx
	and	eax, NOT_PCI32_PCI16
	or	eax, BIT31
	and	al, ~3
	mov	dx, PCI_INDEX_PORT
	push	ebx
	mov	ebx, eax
	mov	ah, 5
	int	34h
	pop	ebx
	mov	dx, PCI_DATA_PORT
	mov	al, bl
	and	al, 3
	add	dl, al
	test	ebx, PCI32+PCI16
	jnz	short _pregw0
	mov	al, cl
	mov	ah, 1
	int	34h
	jmp	short _pregw2
_pregw0:
	test	ebx, PCI32
	jnz	short _pregw1
	mov	ax, cx
	push	ebx
	mov	ebx, eax
	mov	ah, 3
	int	34h
	pop	ebx
	jmp	short _pregw2
_pregw1:
	mov	eax, ecx
	push	ebx
	mov	ebx, eax
	mov	ah, 5
	int	34h
	pop	ebx
_pregw2:
	mov	eax, ebx
	and	eax, NOT_PCI32_PCI16
	mov	edx, ecx
	pop	ecx
	pop	ebx
	retn
pciRegWrite16:
	and	eax, NOT_PCI32_PCI16
	or	eax, PCI16
	jmp	short pciRegWrite

BIT0  EQU 1
BIT1  EQU 2
BIT2  EQU 4
BIT8  EQU 100h
BIT9  EQU 200h
BIT28 EQU 10000000h
BIT30 EQU 40000000h
BIT31 EQU 80000000h

BUP		equ BIT30
RR		equ BIT1
RPBM		equ BIT0
IO_ENA		EQU BIT0
BM_ENA		EQU BIT2
PCI_INDEX_PORT  EQU 0CF8h
PCI_DATA_PORT   EQU 0CFCh
PCI32           EQU BIT31
PCI16           EQU BIT30
AC97_INT_LINE	equ 3Ch
INTEL_VID	equ 8086h
SIS_VID		equ 1039h
NVIDIA_VID	equ 10DEh
AMD_VID		equ 1022h
ICH_DID		equ 2415h
ICH0_DID	equ 2425h
ICH2_DID	equ 2445h
ICH3_DID	equ 2485h
ICH4_DID	equ 24C5h
ICH5_DID	equ 24D5h
ICH6_DID	equ 266Eh
ESB6300_DID	equ 25A6h
ESB631X_DID	equ 2698h
ICH7_DID	equ 27DEh
MX82440_DID	equ 7195h
SI7012_DID	equ 7012h
NFORCE_DID	equ 01B1h
NFORCE2_DID	equ 006Ah
AMD8111_DID	equ 746Dh
AMD768_DID	equ 7445h
CK804_DID	equ 0059h
MCP04_DID	equ 003Ah
CK8_DID		equ 008Ah
NFORCE3_DID	equ 00DAh
CK8S_DID	equ 00EAh
NAMBAR_REG	equ 10h
NABMBAR_REG	equ 14h

CODEC_MASTER_VOL_REG	equ 02h
CODEC_PCM_OUT_REG	equ 18h
CODEC_EXT_AUDIO_REG	equ 28h
CODEC_EXT_AUDIO_CTRL_REG equ 2Ah
CODEC_PCM_FRONT_DACRATE_REG equ 2Ch

PO_BDBAR_REG	equ 10h
GLOB_CNT_REG	equ 2Ch
GLOB_STS_REG	equ 30h
PI_CR_REG	equ 0Bh
PO_CR_REG	equ 1Bh
MC_CR_REG	equ 2Bh
PCI_CMD_REG	EQU 04h
CTRL_ST_CREADY	equ BIT8+BIT9+BIT28
CODEC_REG_POWERDOWN equ 26h
PO_CIV_REG	equ 14h
PO_LVI_REG	equ 15h
PO_SR_REG	equ 16h

align 4

valid_ids:
dd (ICH_DID << 16) + INTEL_VID
dd (ICH0_DID << 16) + INTEL_VID
dd (ICH2_DID << 16) + INTEL_VID
dd (ICH3_DID << 16) + INTEL_VID
dd (ICH4_DID << 16) + INTEL_VID
dd (ICH5_DID << 16) + INTEL_VID
dd (ICH6_DID << 16) + INTEL_VID
dd (ESB6300_DID << 16) + INTEL_VID
dd (ESB631X_DID << 16) + INTEL_VID
dd (ICH7_DID << 16) + INTEL_VID
dd (MX82440_DID << 16) + INTEL_VID
dd (SI7012_DID << 16) + SIS_VID
dd (NFORCE_DID << 16) + NVIDIA_VID
dd (NFORCE2_DID << 16) + NVIDIA_VID
dd (AMD8111_DID << 16) + AMD_VID
dd (AMD768_DID << 16) + AMD_VID
dd (CK804_DID << 16) + NVIDIA_VID
dd (MCP04_DID << 16) + NVIDIA_VID
dd (CK8_DID << 16) + NVIDIA_VID
dd (NFORCE3_DID << 16) + NVIDIA_VID
dd (CK8S_DID << 16) + NVIDIA_VID
valid_id_count equ (($ - valid_ids)>>2)
dd 0

DetectSB16:
	mov	bx, 0210h
ResetDSP:
	mov	dx, bx
	add	dl, 06h
	mov	al, 1
	mov	ah, 1
	int	34h
	mov	ah, 0
	int	34h
	int	34h
	xor     al, al
	mov	ah, 1
	int	34h
	add	dl, 08h
	mov	cx, 32
	sub	ah, ah
WaitID:
	int	34h
	or      al, al
	js      short GetID
	loop    WaitID
	jmp     short NextPort
GetID:
	sub	dl, 04h
	int	34h
	cmp     al, 0AAh
	je      short Found
	add	dl, 04h
	loop    WaitID

NextPort:
	add	bl, 10h
	cmp	bl, 60h
	jbe     short ResetDSP
	stc
	retn
Found:
	mov     [audio_io_base], bx
	sub 	al, al
	mov 	[IRQnum], al
	mov	ax, 105h
	mov	edx, IRQ5_srb
	call	set_hardware_int_vector
	mov	ax, 107h
	mov	edx, IRQ7_srb
	call	set_hardware_int_vector
	mov     dx, [audio_io_base]
	add	dl, 0Ch
WaitSb:
	mov	ah, 0
	int	34h
	or      al, al
	js      short WaitSb
	mov     al, 0F2h
	mov	ah, 1
	int	34h
	xor	ecx, ecx
WaitIRQ:
	mov	al, [IRQ5_srb]
	cmp	al, 5
	je	short IrqOk
	mov	al, [IRQ7_srb]
	cmp	al, 7
	je	short IrqOk
	dec	cx
	jnz	short WaitIRQ
	jmp	short RestoreIrqs
IrqOk:
	mov	[IRQnum], al
	mov	[audio_intr], al
	mov 	dx, [audio_io_base]
	add	dl, 0Eh
	mov	ah, 0
	int	34h
RestoreIrqs:
	mov	ax, 5
	call	set_hardware_int_vector
	mov	ax, 7
	call	set_hardware_int_vector
	cmp     byte [IRQnum], 1
	retn

set_hardware_int_vector:
	or	ah, ah
	jnz	short shintv_1
	cmp	al, 5
	jne	short rhintv_2
	sys	_calbac, 5
	retn
rhintv_2:
	sys	_calbac, 7
	retn
shintv_1:
	cmp	al, 5
	jne	short shintv_2
	sys	_calbac, 105h, 5
	retn
shintv_2:
	sys	_calbac, 107h, 7
	retn

IRQ5_srb: db 0
IRQ7_srb: db 0

settextmode:
	mov	ax, 0003h
	int	31h
	retn

; ============================================================================
; drawscopes - Mode 12h (640x480x16) Left & Right Stereo Wave Scope
; ============================================================================
drawscopes:
	call	get_current_sound_data
	mov	esi, g_buffer

	xor     ecx, ecx
	xor     edx, edx
	xor	edi, edi
drawscope0:
	lodsw
	xor	ah, 80h
	movzx	ebx, ah	; Left Channel
	shl	ebx, 1
	mov	ax, [RowOfs+ebx]
	mov	[NewScope_L+edi], ax
	xor	bh, bh
	lodsw
	xor	ah, 80h
	mov	bl, ah	; Right Channel
	shl	ebx, 1
	mov	ax, [RowOfs+ebx]
	mov	[NewScope_R+edi], ax
	add	di, 2
	inc	cl
	jnz	short drawscope0

	mov	dx, 3C4h
        mov	bx, 0802h
	mov	ah, 3 ; outw
	int	34h

	mov	dl, 0CEh
	mov	al, 08h
        mov	ah, 1 ; outb
	int	34h

	inc	edx

	xor	esi, esi
	mov	ebx, 0A0645h
drawscopel4:
	mov     al, 80h
drawscopel2:
	push	eax ; **
	push	edx ; *
	mov	ah, 1 ; outb
	int	34h

	mov	cl, 32
	mov	ax, 0FF00h
drawscopel3:
        mov	di, [OldScope_L+esi]
	mov	dx, [NewScope_L+esi]
        cmp	edi, edx
        je	short drawscopef3
	mov	[ebx+edi], al ; L
	mov	[ebx+edx], ah ; L
        mov     [OldScope_L+esi], dx
drawscopef3:
	mov	di, [OldScope_R+esi]
	mov	dx, [NewScope_R+esi]
	cmp	edi, edx
	je	short drawscopef4
	mov	[ebx+edi+38], al ; R
	mov	[ebx+edx+38], ah ; R
	mov     [OldScope_R+esi], dx
drawscopef4:
	add	esi, 2*8
	inc	ebx
	loop    drawscopel3

        pop     edx ; *
        pop     eax ; **
	sub	esi, 2*256-2
	sub	ebx, 32
        shr     al, 1
        jnz	short drawscopel2
	clc
        retn

get_current_sound_data:
	mov	edi, g_buffer
	cmp	byte [audio_hardware], 1
	ja	short ac97_current_sound_data
sb16_current_sound_data:
	mov	ecx, [g_samples]
	cmp	byte [WAVE_BitsPerSample], 16
	jne	short sb16_gcd_1
	mov	dx, 0C6h
	mov	ah, 0
	int	34h
	shl	eax, 24
	int	34h
	rol	eax, 9
	jmp	short sb16_gcd_2
sb16_gcd_1:
	mov	dx, 03h
	mov	ah, 0
	int	34h
	shl	eax, 24
	int	34h
	rol	eax, 8
sb16_gcd_2:
	mov	ebx, [buffersize]
	cmp	eax, ebx
	jna	short sb16_gcd_3
	xor	ebx, ebx
sb16_gcd_3:
	lea	esi, [dma_buffer + ebx]
	jmp	dword [sound_data_copy]

ac97_current_sound_data:
	mov	ecx, 256
	mov	dx, PO_CIV_REG
	add	dx, [NABMBAR]
	mov	ah, 0
	int	34h
	mov	esi, WAV_BUFFER_1
	test	al, 1
	jz	short ac97_gcd_1
	mov	esi, WAV_BUFFER_2
ac97_gcd_1:
	rep	movsd
	retn

sdc_16bit_stereo:
	shr	ecx, 2
	rep	movsd
	retn

sdc_16bit_mono:
	shr	ecx, 1
sdc_16bm_loop:
	lodsw
	stosw
	stosw
	loop	sdc_16bm_loop
	retn

sdc_8bit_stereo:
sdc_8bs_loop:
	lodsb
	sub	al, 80h
	shl	ax, 8
	stosw
	loop	sdc_8bs_loop
	retn

sdc_8bit_mono:
sdc_8bm_loop:
	lodsb
	sub	al, 80h
	shl	ax, 8
	stosw
	stosw
	loop	sdc_8bm_loop
	retn

;=============================================================================
;	Load IFF/ILBM files for VGA 640x480x16 graphics mode
;=============================================================================

ID_FORM equ 4D524F46h
ID_ILBM equ 4D424C49h
ID_BMHD equ 44484D42h
ID_CMAP equ 50414D43h
ID_BODY equ 59444F42h

struc Form
  .ID:		resd 1
  .Length:	resd 1
  .Type:	resd 1
  .size:
endstruc

struc Chunk
  .ID:		resd 1
  .Length:	resd 1
  .size:
endstruc

struc BMHD
  .Width:	resw 1
  .Height:	resw 1
  .PosX:	resw 1
  .PosY:	resw 1
  .Planes:	resb 1
  .Masking:	resb 1
  .Compression:	resb 1
  .Pad:		resb 1
  .Transparent:	resw 1
  .AspectX	resb 1
  .AspectY:	resb 1
  .PageWidth:	resw 1
  .PageHeight:	resw 1
  .size:
endstruc

%macro	BSWAP32 1
	xchg	al, ah
	rol	eax, 16
	xchg	al, ah
%endmacro

putlbm:
	mov	esi, LOGO_ADDRESS
	mov	eax, [esi+Form.Length]
	BSWAP32	eax
	mov	ecx, eax
	sub	ecx, 4
	add	esi, Form.size

putlbml0:
	test	ecx, ecx
	jle	short putlbmd1

	mov	ebx, [esi+Chunk.ID]
	mov	eax, [esi+Chunk.Length]
	BSWAP32	eax
	xchg	ebx, eax
	add	esi, Chunk.size

	inc	ebx
	and	bl, 0FEh
	sub	ecx, Chunk.size
	sub	ecx, ebx

	cmp	eax, ID_BMHD
	je	short putlbmf0
	cmp	eax, ID_CMAP
	je	short putlbmf1
	cmp	eax, ID_BODY
	je	short putlbmf2

putlbmc0:
	add	esi, ebx
	jmp	short putlbml0

putlbmd0:
	stc
	retn

putlbmf0:
	cmp	byte [esi+BMHD.Planes], 4
	jne	short putlbmd0
	cmp	byte [esi+BMHD.Compression], 1
	jne	short putlbmd0
	cmp	byte [esi+BMHD.Pad], 0
	jne	short putlbmd0
	movzx	eax, word [esi+BMHD.Width]
	xchg	al, ah
	add	eax, 7
	shr	eax, 3
	mov	[picture.width], eax
	movzx	eax, word [esi+BMHD.Height]
	xchg	al, ah
	mov	[picture.height], eax
	jmp	short putlbmc0

putlbmd1:
	clc
	retn

putlbmf1:
	mov	dx, 3C8h
	xor	al, al
	mov	ah, 1
	int	34h
	inc	edx
putlbml1:
	mov	al, [esi]
	shr	al, 2
	int	34h
	inc	esi
	dec	ebx
	jg	short putlbml1
	jmp	putlbml0

putlbmf2:
	pushad
	mov	edi, 0A0000h
	mov	dx, 3CEh
	mov	bx, 0FF08h
	mov	ah, 3
	int	34h
	mov	dl, 0C4h
	mov	al, 02h
	mov	ah, 1
	int	34h
	inc	edx
	mov	ecx, [picture.height]
putlbml2:
	push	ecx
	mov	al, 11h
putlbml3:
	push	eax
	push	edi
	mov	ah, 1
	int	34h
	mov	ebx, [picture.width]
putlbml4:
	lodsb
	xor	ecx, ecx
	test	al, al
	jl	short putlbmf3
	mov	cl, al
	inc	ecx
	sub	ebx, ecx
	rep	movsb
	jmp	short putlbmc4
putlbmf3:
	neg	al
	mov	cl, al
	inc	ecx
	sub	ebx, ecx
	lodsb
	rep	stosb
putlbmc4:
	test	ebx, ebx
	jg	short putlbml4
	pop	edi
	pop	eax
	add	al, al
	jnc	short putlbml3
	add	edi, 80
	pop	ecx
	loop	putlbml2
	popad
	jmp	putlbmc0

align 2
LOGO_ADDRESS:
incbin "TINYPLAY.LBM"

;=============================================================================
;		preinitialized data
;=============================================================================

		db 0
FileHandle:	dd -1
		db 0

Credits:	db 'RWC Player v0.2 (Mode 12h Stereo Scope) for TRDOS 386',10,13
                db 'by Erdogan Tan & Google AI.',10,13
		db '[Modified from twavplay3.s - December 2026.]',10,13,0
reset:		db 0

msg_usage:	db 10,13
		db 'usage: rwcplay4 filename.rwc',10,13,0

noDevMsg:	db 10,13
		db 'Error: Unable to find a proper audio device !'
		db 10,13,0

noFileErrMsg:	db 10,13
		db 'Error: file not found.',10,13,0

not_valid_rwcf:	db 10,13
		db 'Not a proper/valid RWC v0.2 file !',10,13,0

sb16_init_err_msg:
		db 10,13
		db 'Sound Blaster 16 initialization error !',10,13,0
ac97_init_err_msg:
		db 10,13
		db 'AC97 hardware initialization error !',10,13,0

msg_no_vra:	db 10,13
		db "No VRA support ! Only 48 kHZ sample rate supported !"
		db 10,13,0

trdos386_err_msg:
		db 10,13
		db 'TRDOS 386 System call error !',10,13,0

hex_chars:	db "0123456789ABCDEF", 0

msgAC97Info:	db 0Dh, 0Ah
		db "AC97 Audio Controller & Codec Info", 0Dh, 0Ah
		db "Vendor ID: "
msgVendorId:	db "0000h Device ID: "
msgDevId:	db "0000h", 0Dh, 0Ah
		db "Bus: "
msgBusNo:	db "00h Device: "
msgDevNo:	db "00h Function: "
msgFncNo:	db "00h"
		db 0Dh, 0Ah
		db "NAMBAR: "
msgNamBar:	db "0000h  "
		db "NABMBAR: "
msgNabmBar:	db "0000h  IRQ: "
msgIRQ:		dw 3030h
		db 0Dh, 0Ah, 0

msgRwcFileName:	db 0Dh, 0Ah, "RWC File Name: ",0
msgSampleRate:	db 0Dh, 0Ah, "Sample Rate: "
msgHertz:	db "00000 Hz, ", 0
msg8Bits:	db "8 bits, ", 0
msgMono:	db "Mono", 0Dh, 0Ah, 0
msg16Bits:	db "16 bits, ", 0
msgStereo:	db "Stereo"
nextline:	db 0Dh, 0Ah, 0

msgVRAheader:	db "VRA support: "
		db 0
msgVRAyes:	db "YES", 0Dh, 0Ah, 0
msgVRAno:	db "NO ", 0Dh, 0Ah
		db "(Non-VRA hardware - 48 kHz only)", 0Dh, 0Ah, 0

msgSB16Info:	db 0Dh, 0Ah
		db " Audio Hardware: Sound Blaster 16", 0Dh, 0Ah
		db "      Base Port: "
msgBasePort:
		db "000h", 0Dh, 0Ah
		db "            IRQ: "
msgSB16IRQ:
		db 30h
		db 0Dh, 0Ah, 0

msgPressAKey:	db 0Dh, 0Ah
		db ' ... press a key to continue ... '
		db 0Dh, 0Ah, 0

half_buffer:	db 1

; db "[SPACE] Play/Pause   [S] Stop   [F/B] +/-5s   [+/-] Vol   [Q] Quit", 0

;=============================================================================
;		uninitialized data
;=============================================================================

bss_start:

ABSOLUTE bss_start

alignb 4

alignb 4
picture.width:	resd 1
picture.height:	resd 1

WAVFILEHEADERbuff:
RIFF_ChunkID:		resd 1
RIFF_ChunkSize:		resd 1
RIFF_Format:		resd 1
WAVE_SubchunkID:	resd 1
WAVE_SubchunkSize:	resd 1
WAVE_AudioFormat:	resw 1
WAVE_NumChannels:	resw 1
WAVE_SampleRate:	resd 1
WAVE_ByteRate:		resd 1
WAVE_BlockAlign:	resw 1
WAVE_BitsPerSample:	resw 1
DATA_SubchunkID:	resd 1
DATA_SubchunkSize:	resd 1

rwc_file_name:	resb 80
		resw 1

ac97_int_ln_reg:
audio_intr:	resb 1
VRA:		resb 1
fbs_shift:	resb 1
flags:		resb 1

dev_vendor:	resd 1
bus_dev_fn:	resd 1
audio_io_base:
NAMBAR:		resw 1
NABMBAR:	resw 1

audio_hardware:	resb 1
IRQnum:		resb 1
volume:		resb 1
stopped:	resb 1

alignb 16

RowOfs:		resw 256
NewScope_L:	resw 256
NewScope_R:	resw 256
OldScope_L:	resw 256
OldScope_R:	resw 256

loadsize:	resd 1
buffersize:	resd 1

count:		resd 1
LoadedDataBytes:
		resd 1

timerticks:	resd 1
audio_buffer:	resd 1

_bdl_buffer:	resd 1
DMA_phy_buff:	resd 1

; RWC v0.2 Decoder State
rwc_src_channels:	resb 1
rwc_src_bits:		resb 1
			resw 1
rwc_total_chunks:	resd 1
rwc_seek_entries:	resd 1
rwc_seek_step:		resd 1
rwc_first_chunk:	resd 1
rwc_cur_chunk:		resd 1
rwc_out_chunk_bytes:	resd 1
rwc_enc_m_len:		resd 1
rwc_out_ptr:		resd 1
rwc_dst_ptr:		resd 1
rwc_target_cnt:		resd 1
rwc_rem_samples:	resd 1
rwc_sb_left:		resd 1
rwc_sb_cnt:		resd 1
rwc_cur_sh:		resd 1
rwc_cur_sm:		resd 1
rwc_bit_buf:		resd 1
rwc_bit_buf2:		resd 1
rwc_bit_idx:		resd 1
rwc_tmp_ptr:		resd 1
rwc_grp_cnt:		resd 1
rwc_s1_tmp:		resd 1
rwc_s2_tmp:		resd 1
rwc_s3_tmp:		resd 1
rwc_side_buf:		resw 512
rwc_io_buf:		resb 2600
rwc_pcm16_tmp:		resb 8192

bss_end:

sound_data_copy:
		resd 1
g_samples:	resd 1

alignb 16
g_buffer:	resb 1024

alignb 4096
BDL_BUFFER:	resb 256
		resb 4096-256
WAV_BUFFER_1:	resb 16384
WAV_BUFFER_2:	resb 16384

alignb 65536
dma_buffer:	resb 32768
