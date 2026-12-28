; ****************************************************************************
; rwcplay4.asm (for Retro DOS) -> RWCPLAY4.COM
; ----------------------------------------------------------------------------
; RWCPLAY4.COM ! AC'97 & SB16 RWC v0.2 PLAYER & VGA Mode 12h Stereo Scope
; Modified from 'twavplay.asm' (Erdogan Tan, 10/02/2025)
;
; Concept & Architecture : Erdogan Tan
; RWC v0.2 Decoder & UI  : Google Gemini (Google AI)
; Date                   : December 27, 2026
; Assembler              : NASM 2.15
; ----------------------------------------------------------------------------
;   nasm rwcplay4.asm -l rwcplay4.lst -o RWCPLAY4.COM
; ****************************************************************************

%macro	sys_msg	2
	mov	si, %1
	mov	bl, %2
	xor	bh, bh
	mov	ah, 0Eh
	call	p_msg
%endmacro

%macro SbOut 1
%%wait:
	in	al, dx
	or	al, al
	js	short %%wait
	mov	al, %1
	out	dx, al
%endmacro

ENDOFFILE equ 1

[BITS 16]
[ORG 100h]

;=============================================================================
;	code
;=============================================================================

[BITS 16] ; 16-bit intructions

[ORG 100h]

	; 06/02/2025
Start:
	; Prints the Credits Text.
	sys_msg Credits, 0Bh

	; deallocate unused DOS memory
	call    setFree

	; Clear BSS (uninitialized data) area
	xor	ax, ax ; 0
	mov	cx, (bss_end - bss_start)/2
	mov	di, bss_start
	rep	stosw

	; Detect (& Enable) AC'97 or SB16 Audio Device
	call	detect_audio_device
	jnc     short GetFileName

_dev_not_ready:
	; couldn't find the audio device!
	sys_msg noDevMsg, 0Fh
        jmp     Exit

; ----------------------------------------------------------------------------

GetFileName:
	mov	si, 81h
	lodsb
	cmp	al, 0Dh	; CR : No command line parameters
	ja	short _x
	jmp	pmsg_usage

_x:
	mov	di, rwc_file_name ; 27/12/2026
	xor	cx, cx ; 0
	jmp	short _y

ScanName:       
	lodsb

	cmp	al, 0Dh	; CR
	jna	short a_4
_y:
	cmp	al, 20h
	je	short ScanName	; scan start of name.
	stosb
	mov	ah, 0FFh
a_0:	
	inc	ah
a_1:
	inc	cx
	lodsb
	stosb
	cmp	al, '.'
	je	short a_0
	cmp	al, 20h
	jna	short a_3
	and	ah, ah
	jz	short a_2

	cmp	al, '\'
	jne	short a_2
	mov	ah, 0
a_2:
	cmp	cl, 75	; 64+8+'.'+3 -> offset 75 is the last chr
	jb	short a_1
	jmp	short a_4
a_3:
	dec	di
	or	ah, ah		; if period NOT found,
	jnz	short a_4 	; then add a .WAV extension.
SetExt:
	mov	dword [di], '.RWC' ; ! 64+12 is DOS limit
				   ;   but writing +4 must not
				   ;   destroy the following data
				; so, 80 bytes path + 0 is possible here
	add	di, 4
a_4:	
	mov	byte [di], 0
	
	cmp	byte [rwc_file_name], 20h
	ja	short open_rwc_file

; ----------------------------------------------------------------------------

pmsg_usage: 
	sys_msg msg_usage, 0Fh

Exit:
	mov	ax, 4C00h	; bye !
	int	21h
halt:
	jmp	short halt

; ----------------------------------------------------------------------------

; ----------------------------------------------------------------------------

        ; 27/12/2026 - rwcplay4.asm
open_rwc_file:
        ; open existing file
	mov	dx, rwc_file_name
        call    openFile ; no error? ok.
        jnc     short _z

	; file not found!
	sys_msg	noFileErrMsg, 0Fh

	jmp	short Exit

not_valid_rwc:
	; not a proper/valid rwc file !
	sys_msg	not_valid_rwcf, 0Fh

	jmp	short Exit

        ; 27/12/2026 - Google AI - rwcplay4.asm
_z:
	call	getRWCParameters
	jc	short not_valid_rwc

	cmp	byte [audio_hardware], 1
	jne	short .ac97_sz

	; SB16: 3 RWC chunks = 12,288 bytes half-buffer
	mov	word [loadsize], 12288
	mov	dword [buffersize], 12288

	; g_samples: 8-bit Mono=256, 8-bit Stereo / 16-bit Mono=512, 16-bit Stereo=1024
	mov	ax, 256
	cmp	byte [rwc_src_bits], 16
	jne	short .gs_chk_ch
	shl	ax, 1
.gs_chk_ch:
	cmp	byte [rwc_src_channels], 2
	jne	short .gs_ok
	shl	ax, 1
.gs_ok:
	mov	[g_samples], ax
	jmp	short audio_hardware_init

.ac97_sz:
	; AC'97: 8,192 words = 16,384 bytes half-buffer (4 RWC chunks)
	mov	word [loadsize], 16384
	mov	dword [buffersize], 8192
		 
; ----------------------------------------------------------------------------

	; 08/02/2025

audio_hardware_init:

	call	audio_system_init
	jc	Exit

write_info:

	call	write_audio_dev_info

	call	write_wav_file_info

	; 07/02/2025

	sys_msg	msgPressAKey, 07h

	xor	ah, ah
	int	16h

	cmp	al, 1Bh ; ESC
	;jne	short _continue
	;jmp	short Exit
	; 08/02/2025
	;je	short Exit
	; 08/02/2025 (*)
	jne	short _continue
	jmp	Exit

_continue:
	;call	audio_system_init
	;jc	short Exit

; ----------------------------------------------------------------------------

PlayNow: 
	mov	cx, 256
	xor	bx, bx
	mov	di, RowOfs
MakeOfs:
	mov	ax, bx
	shl	ax, 7 ; * 128
	mov	al, 80
	mul	ah
	stosw
	inc	bx
	loop	MakeOfs

; ----------------------------------------------------------------------------

	;;;;
setgraphmode:
	; set VGA 640x480x16 graphics mode
        mov     ax, 12h
        int     10h
        mov     dx, 3C0h
        xor     al, al
setgraphmodel0:
        out     dx, al
        out     dx, al
        inc     al
        cmp     al, 10h
        jb	short setgraphmodel0
        mov     al, 20h
        out     dx, al
	;;;;

; ----------------------------------------------------------------------------
	
	;mov	si, LOGO_ADDRESS
	call	putlbm
;	; 07/02/2025
;	jnc	short loadlbm_ok
;
;loadlbm_err:
;	call	settextmode
;	sys_msg	LOGO_ERROR_MSG, 0Ch
;	jmp	Exit
;
;LOGO_ERROR_MSG:
;	db "Error loading the IFF/ILBM logo picture !", 0Dh, 0Ah, 0
;
;loadlbm_ok:

; ----------------------------------------------------------------------------
	
	; 08/02/2025
	cmp	byte [audio_hardware], 1
	jne	short skip_sdc
	
	; 07/02/2025
	; parepare g_buffer wave graphics parameters

	mov	bx, sdc_16bit_stereo

        ; 27/12/2026 - Google AI - rwcplay4.asm
	cmp	byte [rwc_src_bits], 8
	je	short .sdc_8
	cmp	byte [rwc_src_channels], 1
	jne	short set_sdc_p_ok
	mov	bx, sdc_16bit_mono
	jmp	short set_sdc_p_ok
.sdc_8:
	mov	bx, sdc_8bit_stereo
	cmp	byte [rwc_src_channels], 1
	jne	short set_sdc_p_ok
	mov	bx, sdc_8bit_mono
set_sdc_p_ok:
	mov	[sound_data_copy], bx

skip_sdc:

; ----------------------------------------------------------------------------

        ; 27/12/2026
	; play the .rwc file.

	call	PlayRWC

; ----------------------------------------------------------------------------

	; close the .rwc file and exit.
	call	closeFile

; ----------------------------------------------------------------------------

	; 07/02/2025
	cmp	byte [audio_hardware], 1
	jne	short terminate

	; restore old interrupt vector
	mov	al, [audio_intr] ; 5 or 7
	xor	ah, ah ; reset
	call	set_hardware_int_vector

; ----------------------------------------------------------------------------

terminate:
	call	settextmode
	
	jmp	Exit

; ----------------------------------------------------------------------------

	; 06/02/2025
	; INPUT: ds:dx = file name address
	; OUTPUT: [FileHandle]
openFile:
	mov	ax, 3D00h	; open File for read
	int	21h
	jnc	short _of1
	; cf = 1 -> not found or access error
	retn
_of1:
	mov	[FileHandle], ax
	retn

; ----------------------------------------------------------------------------

	; 06/02/2025
	; INPUT: [FileHandle]
	; OUTPUT: none
closeFile:
	mov	bx, [FileHandle]
	mov	ax, 3E00h
	int	21h	; close file
	retn

; ----------------------------------------------------------------------------

gwavp_stc_retn:
	stc
gwavp_retn:
	retn

        ; 27/12/2026 - Google AI - rwcplay4.asm
getRWCParameters:
	mov	dx, WAVFILEHEADERbuff
	mov	bx, [FileHandle]
	mov	cx, 32
	mov	ah, 3Fh
	int	21h
	jc	short gwavp_retn

	cmp	ax, 32
	jb	short gwavp_retn

	cmp	dword [WAVFILEHEADERbuff], 02435752h
	jne	short gwavp_stc_retn

	mov	word [rwc_cur_chunk], 0
	mov	ax, [WAVFILEHEADERbuff + 12]
	mov	[rwc_total_chunks], ax

	mov	ax, [WAVFILEHEADERbuff + 20]
	mov	[rwc_seek_entries], ax
	mov	dx, [WAVFILEHEADERbuff + 22]
	mov	[rwc_seek_step], dx

	xor	dx, dx
	shl	ax, 1
	rcl	dx, 1
	shl	ax, 1
	rcl	dx, 1
	add	ax, 32
	adc	dx, 0
	mov	[rwc_first_chunk_off], ax
	mov	[rwc_first_chunk_off + 2], dx

	mov	cx, dx
	mov	dx, ax
	mov	bx, [FileHandle]
	mov	ax, 4200h
	int	21h

	mov	word [WAVE_AudioFormat], 1

	xor	ax, ax
	mov	al, [WAVFILEHEADERbuff + 4]
	mov	[rwc_src_channels], al
	mov	al, [WAVFILEHEADERbuff + 5]
	mov	[rwc_src_bits], al
	mov	ax, [WAVFILEHEADERbuff + 6]
	mov	[WAVE_SampleRate], ax

	cmp	byte [audio_hardware], 1
	jne	short .ac97_p

	xor	ax, ax
	mov	al, [rwc_src_channels]
	mov	[WAVE_NumChannels], ax
	mov	al, [rwc_src_bits]
	mov	[WAVE_BitsPerSample], ax
	cmp	al, 16
	jne	short .sb_ba8
	shl	ax, 1
.sb_ba8:
	mov	[WAVE_BlockAlign], ax
	mov	word [rwc_out_chunk_bytes], 4096
	mov	ax, [WAVFILEHEADERbuff + 16]
	mov	dx, [WAVFILEHEADERbuff + 18]
	mov	[DATA_SubchunkSize], ax
	mov	[DATA_SubchunkSize + 2], dx
	clc
	retn

.ac97_p:
	mov	word [WAVE_NumChannels], 2
	mov	word [WAVE_BitsPerSample], 16
	mov	word [WAVE_BlockAlign], 4
	mov	cx, 4096
	mov	ax, [WAVFILEHEADERbuff + 16]
	mov	dx, [WAVFILEHEADERbuff + 18]
	cmp	byte [rwc_src_channels], 1
	jne	short .ac_c8
	shl	cx, 1
	shl	ax, 1
	rcl	dx, 1
.ac_c8:
	cmp	byte [rwc_src_bits], 8
	jne	short .ac_st
	shl	cx, 1
	shl	ax, 1
	rcl	dx, 1
.ac_st:
	mov	[rwc_out_chunk_bytes], cx
	mov	[DATA_SubchunkSize], ax
	mov	[DATA_SubchunkSize + 2], dx
	clc
	retn


;=============================================================================
;
;=============================================================================

	; 08/02/2025 (*) (Wave scope/graphics synchronization)
	; 06/02/2025
        ; 27/12/2026 - rwcplay4.asm
PlayRWC:
	cmp	byte [audio_hardware], 1
	ja	short playrwc_ac97

playwav_sb16:
	cmp	byte [stopped], 1
	; 07/02/2025
	jb	short playrwc_sb16_@

	; replay
	mov	byte [stopped], 0
	mov	byte [half_buffer], 1

	jmp	short playrwc_sb16_@@

playrwc_sb16_@:
	; set audio interrupt vector (to user's handler)
	mov	al, [IRQnum]
	mov	ah, 1 ; set
	mov	dx, IRQ_service
	call	set_hardware_int_vector

playrwc_sb16_@@:
	;mov	ax, wav_buffer1
	; 08/02/2025 (*)
	mov	ax, dma_buffer
	call	SB16_LoadFromRWC  ; 27/12/2026

	mov	ax, [count]
	add	[LoadedDataBytes], ax
	adc	word [LoadedDataBytes+2], 0

	;mov	ax, wav_buffer2
	; 08/02/2025 (*)
	mov	ax, dma_buffer
	add	ax, [loadsize] ; = add ax, [buffersize]
	call	SB16_LoadFromRWC ; 27/12/2026

	mov	ax, [count]
	add	[LoadedDataBytes], ax
	adc	word [LoadedDataBytes+2], 0

	call	sb16_init_play

	mov	byte [IRQnum], 0
	jmp	SB16_TuneLoop

playrwc_ac97:
	; 08/02/2025
	cmp	byte [stopped], 1
	jb	short playrwc_ac97_@

	mov	byte [stopped], 0

	call	ac97_RePlayRWC    ; 27/12/2026 

	jmp	short AC97_TuneLoop

playrwc_ac97_@:
	call	ac97_play_setup

	call	ac97_init_play

	;jmp	short AC97_TuneLoop

; ----------------------------------------------------------------------------

	; 08/02/2025
	; 06/02/2025
AC97_TuneLoop:
	; 04/02/2025 (cgaplay.asm)

;tuneLoop:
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
	call	updateLVI	; /set LVI != CIV/
	jz	short tL0

	call	checkUpdateEvents
	jc	short tL0

	cmp	byte [stopped], 0
	ja	short tLWait@

	call	getCurrentIndex
	test	al, BIT0
	jz	short tL1	; loop if buffer 2 is not playing

	; load buffer 1
	mov     ax, [WAV_BUFFER_1]
	call	AC97_LoadFromRWC  ; 27/12/2026 - rwcplay4.asm
	jnc	short tL2

	; end of file
_exitt_:
	; Stop Playing
	call	ac97_stop

	retn

tL2:
	mov	ax, [count]
	add	[LoadedDataBytes], ax
	adc	word [LoadedDataBytes+2], 0
tL3:
	call    updateLVI
	jz	short _exitt_

	call	checkUpdateEvents
	jc	short _exitt_

	cmp	byte [stopped], 0
	ja	short tLWait@

	call    getCurrentIndex
	test	al, BIT0
	;jnz	short tL2	; loop if buffer 1 is not playing
	; 08/02/2025
	jnz	short tL3

	; load buffer 2
	mov     ax, [WAV_BUFFER_2]
	call	AC97_LoadFromRWC  ; 27/12/2026 - rwcplay4.asm
	jc	short _exitt_

	mov	ax, [count]
	add	[LoadedDataBytes], ax
	adc	word [LoadedDataBytes+2], 0

	jmp	short tLWait

; ----------------------------------------------------------------------------

	; 08/02/2025 (*)
	; 06/02/2025
SB16_TuneLoop:
	; 04/02/2025 (cgaplay2.asm)
;TuneLoop:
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
	; Check SB 16 interrupt status
	cmp	byte [IRQnum], 0
	jna	short .tL1

	xor	byte [half_buffer], 1

	mov	byte [IRQnum], 0

	; load buffer 1
	mov     ax, dma_buffer  ; wav_buffer1
	cmp	byte [half_buffer], 0
	jna	short .tL3

	; load buffer 2
	;add	ax, LOADSIZE	; ax = wav_buffer2
	; 08/02/2025 (*)
	add	ax, [loadsize]
.tL3:
	call	SB16_LoadFromRWC ; 27/12/2026

	jc	short ._exit_	; end of file

	mov	ax, [count]
	add	[LoadedDataBytes], ax
	adc	word [LoadedDataBytes+2], 0

	jmp	short .tL1

;=============================================================================
;
;=============================================================================

c4ue_ok:
	retn

	; 06/02/2025
checkUpdateEvents:
	call	check4keyboardstop
	jc	short c4ue_ok

	push	ax ; *
	or	ax, ax
	jz	short c4ue_cpt

	cmp	al, 20h ; SPACE (spacebar) ; pause/play
	jne	short c4ue_chk_s
	cmp	byte [stopped], 0
	ja	short c4ue_chk_ps

	call	audio_pause

	jmp	short c4ue_cpt

c4ue_chk_ps:
	cmp	byte [stopped], 1
	ja	short c4ue_replay

	; continue to play (after a pause)
	call	audio_play

	jmp	short c4ue_cpt

c4ue_replay:
	pop	ax ; *
	pop	ax ; return address

	call	move_to_beginning

	;mov	byte [stopped], 0

	jmp	PlayRWC

c4ue_chk_s:
	cmp	al, 'S'	; stop
	jne	short c4ue_chk_fb
	cmp	byte [stopped], 0
	ja	c4ue_cpt ; Already stopped/paused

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
	push	ds
	mov	bx, 40h
	mov	ds, bx
	mov	bx, 6Ch  ; counter (INT 08h, 18.2 ticks per sec)
	;cli
	mov	ax, [bx]
	mov	dx, [bx+2]
	;sti
	pop	ds
	pop	cx ; *
	cmp	dx, [timerticks+2]
	jne	short c4ue_utt
	cmp	ax, [timerticks]
	je	short c4ue_skip_utt
c4ue_utt:
	mov	[timerticks], ax
	mov	[timerticks+2], dx
	jmp	short c4ue_cpt_@

c4ue_skip_utt:
	and	cx, cx
	jz	short c4ue_cpt_@
c4ue_vb_ok:
	retn

c4ue_cpt_@:
	cmp	byte [stopped], 0
	ja	short c4ue_vb_ok

	jmp	drawscopes

;=============================================================================
;
;=============================================================================

	; 06/02/2025
check4keyboardstop:
	mov	ah, 1
	int	16h
	;clc
	jz	short _cksr

	xor	ah, ah
	int	16h

	; (change PCM out volume)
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
	xor	ax, ax
p_3:
	retn
p_4:
	cmp	ah, 01h  ; ESC
    	je	short p_quit
	cmp	al, 03h  ; CTRL+C
	je	short p_quit

	cmp	al, 20h
	je	short p_3

	cmp	al, 0Dh ; CR/ENTER
	je	short p_3

	and	al, 0DFh

	cmp	al, 'Q'
	je	short p_quit

	clc
	retn

p_quit:
	stc
	retn

;-----------------------------------------------------------------------------
;
;-----------------------------------------------------------------------------

	; 06/02/2025
SetPCMOutVolume:
	cmp	byte [audio_hardware], 1
	je	short sb16_set_volume

;-----------------------------------------------------------------------------

ac97_set_volume:
	mov	al, [volume]
	mov	ah, 31
	cmp	al, ah ; 31
	jna	short _ac97sv_@
	mov	al, ah
	mov	[volume], al ; max = 31, min = 0
_ac97sv_@:
	; max = 0, min = 31
	sub	ah, al
	mov	al, ah
	mov	dx, [NAMBAR]
  	;add	dx, CODEC_MASTER_VOL_REG
	add	dx, CODEC_PCM_OUT_REG
	out	dx, ax
	retn

;-----------------------------------------------------------------------------

sb16_set_volume:
	mov	al, [volume]
	mov	ah, 15
	cmp	al, ah ; 15
	jna	short _sb16sv_@
	mov	al, ah
	mov	[volume], al ; max = 15, min = 0
_sb16sv_@:
	; al = sound volume (15 = max, 0 = min)
	push	ax
	; Tell the SB 16 card which register to write
	mov	dx, [audio_io_base]
	;add	dx, 4 ; Mixer chip address port
	add	dl, 4
	mov	al, 22h
	out	dx, al
	pop	ax
	;and	al, 0Fh
	; Set the volume for both L and R
	mov	bl, 11h
	mul	bl
	; Set new volume
	mov	dx, [audio_io_base]
	;add	dx, 5
	add	dl, 5
	out	dx, al
	retn

;=============================================================================
; 07/02/2025 - change song (wave file) play position
;=============================================================================

move_backward:
	; 07/02/2025
move_forward:
	;; In order to go backwards 5 seconds:
	;; Update file pointer to the beginning, skip headers
	mov	cl, al ; 'B' or 'F'

	; 27/12/2026 - Google AI - rwcplay4.asm
move_backward_or_forward:
	; 5 seconds * SampleRate * OutputBytesPerFrame (AC'97=4, SB16=1..4)
	mov	ax, 5
	mov	bx, [WAVE_SampleRate]
	mul	bx			; DX:AX = 5 * SampleRate
	cmp	byte [audio_hardware], 1
	jne	short .mbf_x4		; AC'97 is always 16-bit Stereo (4 bytes/frame)
	cmp	byte [rwc_src_bits], 16
	jne	short .mbf_sb_ch
	shl	ax, 1
	rcl	dx, 1
.mbf_sb_ch:
	cmp	byte [rwc_src_channels], 2
	jne	short .mbf_done
	shl	ax, 1
	rcl	dx, 1
	jmp	short .mbf_done
.mbf_x4:
	shl	ax, 1
	rcl	dx, 1
	shl	ax, 1
	rcl	dx, 1
.mbf_done:
	; dx:ax = transfer byte count for 5 seconds

	; 17/11/2024
	cmp	cl, 'B'
	mov	bx, [LoadedDataBytes]
	mov	cx, [LoadedDataBytes+2]
	jne	short move_fw ; cl = 'F'
move_bw:
	sub	bx, ax
	sbb	cx, dx
	jnc	short move_file_pointer
move_to_beginning:
	xor	cx, cx ; 0
	xor	bx, bx ; 0
	jmp	short move_file_pointer
move_fw: 
	add	bx, ax
	adc	cx, dx
	jc	short move_to_end
	cmp	cx, [DATA_SubchunkSize+2]
	ja	short move_to_end
	jb	short move_file_pointer
	cmp	bx, [DATA_SubchunkSize]
	jna	short move_file_pointer
move_to_end:
	mov	bx, [DATA_SubchunkSize]
	mov	cx, [DATA_SubchunkSize+2]

        ; 27/12/2026 - Google AI - rwcplay4.asm
move_file_pointer:
	and	byte [flags], ~ENDOFFILE
	mov	si, [rwc_out_chunk_bytes]
	test	si, si
	jnz	short .mfp_ok
	mov	si, 4096
.mfp_ok:
	mov	ax, bx
	mov	dx, cx
	;div	word [rwc_out_chunk_bytes]
	;;;;
        cmp	dx, si
	jb	short .mfp_div
	xor	dx, dx
.mfp_div:
	div	si
        ;;;;
	mov	bx, [rwc_total_chunks]
	test	bx, bx
	jz	short .chk_ok
	dec	bx
	cmp	ax, bx
	jbe	short .chk_ok
	mov	ax, bx
.chk_ok:
	mov	[rwc_cur_chunk], ax
	push	ax
	mul	word [rwc_out_chunk_bytes]
	mov	[LoadedDataBytes], ax
	mov	[LoadedDataBytes+2], dx
	pop	ax

	mov	cx, [rwc_seek_step]
	test	cx, cx
	jz	short .sk_start
	cmp	word [rwc_seek_entries], 0
	je	short .sk_start

	xor	dx, dx
	div	cx
	cmp	ax, [rwc_seek_entries]
	jb	short .sk_eok
	mov	ax, [rwc_seek_entries]
	dec	ax
	mov	dx, ax
	mul	cx
	mov	si, [rwc_cur_chunk]
	sub	si, ax
	mov	dx, si
.sk_eok:
	push	dx
	shl	ax, 1
	shl	ax, 1
	add	ax, 32
	mov	dx, ax
	xor	cx, cx
	mov	bx, [FileHandle]
	mov	ax, 4200h
	int	21h

	mov	dx, rwc_io_buf
	mov	cx, 4
	mov	ah, 3Fh
	int	21h

	mov	dx, [rwc_io_buf]
	mov	cx, [rwc_io_buf + 2]
	mov	ax, 4200h
	int	21h
	pop	si
	jmp	short .sk_walk

.sk_start:
	mov	si, [rwc_cur_chunk]
	mov	dx, [rwc_first_chunk_off]
	mov	cx, [rwc_first_chunk_off + 2]
	mov	bx, [FileHandle]
	mov	ax, 4200h
	int	21h

.sk_walk:
	test	si, si
	jz	short .sk_done
.sk_wlp:
	mov	bx, [FileHandle]
	mov	dx, rwc_io_buf
	mov	cx, 8
	mov	ah, 3Fh
	int	21h
	cmp	ax, 8
	jb	short .sk_done
	mov	dx, [rwc_io_buf]
	xor	cx, cx
	mov	ax, 4201h
	int	21h
	dec	si
	jnz	short .sk_wlp
.sk_done:
	retn


; ============================================================================
; RWC v0.2 Data Loaders (SB16 & AC'97) + Inline Decoder
; ============================================================================

SB16_LoadFromRWC:
	test	byte [flags], ENDOFFILE
	jz	short .sb_go
	stc
	retn
.sb_go:
	push	es
	push	ds
	pop	es
	mov	di, ax
	mov	[rwc_dst_ptr], di
	mov	word [count], 0
.sb_lp:
	call	rwc_decode_sb16_es_di
	jc	short .sb_eof
	inc	word [rwc_cur_chunk]
	add	word [count], 4096
	add	di, 4096
	cmp	word [count], 12288 ; 4096*3
	jb	short .sb_lp
	pop	es
	clc
	retn
.sb_eof:
	mov	di, [rwc_dst_ptr]
	mov	ax, [count]
	add	di, ax
	mov	cx, 12288 ; 4096 *3
	sub	cx, ax
	xor	ax, ax
	cmp	byte [WAVE_BitsPerSample], 8
	ja	short .sb_pad
	mov	al, 80h
.sb_pad:
	rep	stosb
	or	byte [flags], ENDOFFILE
	pop	es
	retn

; ----------------------------------------------------------------------------
; rwc_decode_sb16_es_di:
; Reads 1 RWC v0.2 chunk from [filehandle] and writes 4,096 bytes of PCM
; (16-bit signed or 8-bit unsigned) directly to ES:DI.
; ----------------------------------------------------------------------------
rwc_decode_sb16_es_di:
        push    bp
        push    bx
        push    cx
        push    dx
        push    si
        push    di
        mov     [rwc_out_off], di

        ; 1. Read 8-byte aligned RWC Chunk Header
        mov     bx, [FileHandle]
        mov     dx, rwc_io_buf
        mov     cx, 8
        mov     ah, 3Fh
        int     21h
        jc      .rwc_eof
        cmp     ax, 8
        jb      .rwc_eof

        mov     cx, [rwc_io_buf]                ; PayloadLen @ 0x00
        mov     ax, [rwc_io_buf + 2]            ; MidPayloadLen @ 0x02
        mov     [rwc_enc_m_len], ax
        ;mov    ax, [rwc_io_buf + 4]            ; PrevPayloadLen @ 0x04
        ;mov    [rwc_prev_plen], ax

        mov     ax, 2500                        ; Max v0.2 chunk payload < 2500 bytes (supports 8-bit)
        cmp     ax, cx
        jb      .rwc_eof

        ; 2. Read compressed payload into rwc_io_buf + 8
        mov     dx, rwc_io_buf + 8
        mov     ah, 3Fh
        int     21h
        jc      .rwc_eof
        cmp     ax, cx
        jb      .rwc_eof

        cmp     byte [rwc_src_bits], 8
        je      short .decode_8bit

        ; === 16-BIT RWC SOURCE ===
        cmp     byte [rwc_src_channels], 1
        je      short .decode_mono_16

        ; 3A. 16-bit Stereo: Decode Mid (1024) -> ES:[DI]
        mov     si, rwc_io_buf + 8
        mov     di, [rwc_out_off]
        mov     word [rwc_target_cnt], 1024
        call    rwc_decode_mid_16

        ; 4A. 16-bit Stereo: Decode Side (256) -> DS:rwc_side_buf
        mov     si, rwc_io_buf + 8
        add     si, [rwc_enc_m_len]
        call    rwc_decode_side_sub_16

        ; 5A. Interpolate 256 -> 1024 & merge (L, R) at ES:[DI]
        mov     di, [rwc_out_off]
        mov     word [rwc_rem_samples], 256
        call    rwc_merge_side_4to1_16
        jmp     short .rwc_ok

.decode_mono_16:
        mov     si, rwc_io_buf + 8
        mov     di, [rwc_out_off]
        mov     word [rwc_target_cnt], 2048
        call    rwc_decode_mono_16
        jmp     short .rwc_ok

        ; === 8-BIT RWC SOURCE (Decode in DS:rwc_pcm16_tmp, pack 4096 u8 -> ES:DI) ===
.decode_8bit:
        push    es
        push    ds
        pop     es                              ; Temporarily set ES = DS for rwc_pcm16_tmp

        cmp     byte [rwc_src_channels], 1
        je      short .decode_mono_8

        ; 8-bit Stereo: Decode Mid (2048) -> DS:rwc_pcm16_tmp
        mov     si, rwc_io_buf + 8
        mov     di, rwc_pcm16_tmp
        mov     word [rwc_target_cnt], 2048
        call    rwc_decode_mid_16

        ; Decode Side (512) -> DS:rwc_side_buf
        mov     si, rwc_io_buf + 8
        add     si, [rwc_enc_m_len]
        call    rwc_decode_side_sub_16_8b

        ; Merge 512 -> 2048 frames (4096 int16 samples) in DS:rwc_pcm16_tmp
        mov     di, rwc_pcm16_tmp
        mov     word [rwc_rem_samples], 512
        call    rwc_merge_side_4to1_16
        jmp     short .pack_8bit_out

.decode_mono_8:
        ; 8-bit Mono: Decode 4096 samples -> DS:rwc_pcm16_tmp
        mov     si, rwc_io_buf + 8
        mov     di, rwc_pcm16_tmp
        mov     word [rwc_target_cnt], 4096
        call    rwc_decode_mono_16

.pack_8bit_out:
        pop     es                              ; Restore target ES (DMA buffer segment)
        mov     si, rwc_pcm16_tmp
        mov     di, [rwc_out_off]
        mov     cx, 4096
.p8_loop:
        lodsw
        add     ax, 128
        jno     short .p8_no_ovf
        mov     ax, 7FFFh
        js      short .p8_no_ovf
        mov     ax, 8000h
.p8_no_ovf:
        mov     al, ah
        add     al, 80h
        stosb
        loop    .p8_loop

.rwc_ok:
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
; Macro: Bit-Exact Signed 16-bit 4-Mode Adaptive Slope Prediction
; ----------------------------------------------------------------------------
%macro PREDICT_V2_S16 0
        mov     al, [rwc_cur_sm]
        or      al, al
        jnz     short %%not_sm0
        mov     bp, bx
        jmp     short %%p_done
%%not_sm0:
        mov     ax, bx
        sub     ax, bp
        jno     short %%diff_no_ovf
        js      short %%ovf_pos
        stc
        jmp     short %%ovf_rcr
%%ovf_pos:
        clc
%%ovf_rcr:
        rcr     ax, 1
        cmp     byte [rwc_cur_sm], 2
        je      short %%add_slope
        ja      short %%ovf_sm3
        sar     ax, 1
        jmp     short %%add_slope
%%ovf_sm3:
        mov     cx, ax
        sar     cx, 1
        add     ax, cx
        jmp     short %%add_slope

%%diff_no_ovf:
        cmp     byte [rwc_cur_sm], 2
        je      short %%sm2
        ja      short %%sm3
        sar     ax, 1
        sar     ax, 1
        jmp     short %%add_slope
%%sm2:
        sar     ax, 1
        jmp     short %%add_slope
%%sm3:
        mov     cx, ax
        sar     cx, 1
        sar     cx, 1
        sub     ax, cx

%%add_slope:
        add     ax, bx
        jno     short %%p_set
        mov     ax, 7FFFh
        js      short %%p_set
        mov     ax, 8000h
%%p_set:
        mov     bp, ax
%%p_done:
%endmacro

%macro APPLY_ERR_V2_S16 0
        cbw
        mov     cl, [rwc_cur_sh]
        or      ax, ax
        jz      short %%ae_zero
        js      short %%ae_neg
        or      cl, cl
        jz      short %%ae_add
%%ae_pos_shl:
        shl     ax, 1
        jo      short %%ae_sat_pos
        js      short %%ae_sat_pos
        dec     cl
        jnz     short %%ae_pos_shl
        jmp     short %%ae_add
%%ae_neg:
        or      cl, cl
        jz      short %%ae_add
%%ae_neg_shl:
        shl     ax, 1
        jo      short %%ae_sat_neg
        jns     short %%ae_sat_neg
        dec     cl
        jnz     short %%ae_neg_shl
%%ae_add:
        add     ax, bp
        jno     short %%ae_done
        mov     ax, 7FFFh
        js      short %%ae_done
        mov     ax, 8000h
        jmp     short %%ae_done
%%ae_sat_pos:
        mov     ax, 7FFFh
        jmp     short %%ae_done
%%ae_sat_neg:
        mov     ax, 8000h
        jmp     short %%ae_done
%%ae_zero:
        mov     ax, bp
%%ae_done:
%endmacro

%macro EMIT_SAMPLE_16 1
        mov     bp, bx
        mov     bx, ax
%if %1 == 0
        mov     [es:di], ax
        add     di, 4
%elif %1 == 1
        mov     [di], ax
        add     di, 2
%elif %1 == 2
        mov     [es:di], ax
        add     di, 2
%endif
%endmacro

%macro DECODE_CHANNEL_BODY_16 1
        lodsw
%if %1 == 0
        mov     [es:di], ax
        add     di, 4
%elif %1 == 1
        mov     [di], ax
        add     di, 2
%elif %1 == 2
        mov     [es:di], ax
        add     di, 2
%endif
        mov     bp, ax

        lodsw
%if %1 == 0
        mov     [es:di], ax
        add     di, 4
%elif %1 == 1
        mov     [di], ax
        add     di, 2
%elif %1 == 2
        mov     [es:di], ax
        add     di, 2
%endif
        mov     bx, ax

        xor     ax, ax
        lodsb
        mov     [rwc_sb_left], al
        inc     si

        mov     ax, [rwc_target_cnt]
        sub     ax, 2
        mov     [rwc_rem_samples], ax

%%sb_loop:
        cmp     byte [rwc_sb_left], 0
        je      %%ch_done
        dec     byte [rwc_sb_left]
        lodsb
        mov     ah, al
        and     al, 0Fh
        mov     [rwc_cur_sh], al
        mov     al, ah
        shr     al, 1
        shr     al, 1
        shr     al, 1
        shr     al, 1
        and     al, 03h
        mov     [rwc_cur_sm], al
        mov     al, ah
        rol     al, 1
        rol     al, 1
        and     al, 03h
        mov     cx, 32
        cmp     word [rwc_rem_samples], 32
        jnb     short %%cnt_ok
        mov     cx, [rwc_rem_samples]
%%cnt_ok:
        mov     [rwc_sb_cnt], cl
        sub     [rwc_rem_samples], cx
        cmp     al, 1
        je      %%mode_2bit
        cmp     al, 2
        je      %%mode_3bit
        cmp     al, 3
        je      %%mode_4bit

        cmp     byte [rwc_cur_sh], 15
        jne     short %%mode_1bit
%%loop_0bit:
        PREDICT_V2_S16
        mov     ax, bp
        EMIT_SAMPLE_16 %1
        dec     byte [rwc_sb_cnt]
        jnz     %%loop_0bit
        jmp     %%sb_loop

%%mode_1bit:
        mov     word [rwc_tmp_ptr], si
        add     si, 4
        mov     byte [rwc_bit_idx], 0
%%loop_1bit:
        push    si
        mov     si, [rwc_tmp_ptr]
        mov     al, [rwc_bit_idx]
        mov     cl, al
        shr     al, 1
        shr     al, 1
        shr     al, 1
        xor     ah, ah
        add     si, ax
        mov     al, [si]
        pop     si
        and     cl, 07h
        shl     al, cl
        and     al, 80h
        mov     al, 1
        jnz     short %%b1_pos
        mov     al, -1
%%b1_pos:
        push    ax
        PREDICT_V2_S16
        pop     ax
        APPLY_ERR_V2_S16
        EMIT_SAMPLE_16 %1
        inc     byte [rwc_bit_idx]
        dec     byte [rwc_sb_cnt]
        jnz     %%loop_1bit
        jmp     %%sb_loop

%%mode_2bit:
        mov     word [rwc_tmp_ptr], si
        add     si, 8
        mov     byte [rwc_bit_idx], 0
%%loop_2bit:
        push    si
        mov     si, [rwc_tmp_ptr]
        mov     al, [rwc_bit_idx]
        mov     cl, al
        shr     al, 1
        shr     al, 1
        xor     ah, ah
        add     si, ax
        mov     al, [si]
        pop     si
        and     cl, 03h
        shl     cl, 1
        shl     al, cl
        sar     al, 1
        sar     al, 1
        sar     al, 1
        sar     al, 1
        sar     al, 1
        sar     al, 1
        push    ax
        PREDICT_V2_S16
        pop     ax
        APPLY_ERR_V2_S16
        EMIT_SAMPLE_16 %1
        inc     byte [rwc_bit_idx]
        dec     byte [rwc_sb_cnt]
        jnz     %%loop_2bit
        jmp     %%sb_loop

%%mode_3bit:
        mov     word [rwc_tmp_ptr], si
        add     si, 12
%%grp3_loop:
        push    si
        mov     si, [rwc_tmp_ptr]
        mov     dh, [si]
        mov     dl, [si + 1]
        mov     al, [si + 2]
        mov     [rwc_v24_lo], al
        add     word [rwc_tmp_ptr], 3
        pop     si
        mov     ch, 8
        cmp     byte [rwc_sb_cnt], 8
        jnb     short %%g3_cnt_ok
        mov     ch, [rwc_sb_cnt]
%%g3_cnt_ok:
        sub     [rwc_sb_cnt], ch
%%s3_loop:
        mov     al, dh
        sar     al, 1
        sar     al, 1
        sar     al, 1
        sar     al, 1
        sar     al, 1
        mov     cl, 3
%%sh24:
        shl     byte [rwc_v24_lo], 1
        rcl     dl, 1
        rcl     dh, 1
        dec     cl
        jnz     short %%sh24
        push    dx
        push    cx
        push    ax
        PREDICT_V2_S16
        pop     ax
        APPLY_ERR_V2_S16
        EMIT_SAMPLE_16 %1
        pop     cx
        pop     dx
        dec     ch
        jnz     %%s3_loop
        cmp     byte [rwc_sb_cnt], 0
        jnz     %%grp3_loop
        jmp     %%sb_loop

%%mode_4bit:
        mov     word [rwc_tmp_ptr], si
        add     si, 16
        mov     byte [rwc_bit_idx], 0
%%loop_4bit:
        push    si
        mov     si, [rwc_tmp_ptr]
        mov     al, [rwc_bit_idx]
        mov     cl, al
        shr     al, 1
        xor     ah, ah
        add     si, ax
        mov     al, [si]
        pop     si
        test    cl, 01h
        jz      short %%n4_hi
        shl     al, 1
        shl     al, 1
        shl     al, 1
        shl     al, 1
%%n4_hi:
        sar     al, 1
        sar     al, 1
        sar     al, 1
        sar     al, 1
        push    ax
        PREDICT_V2_S16
        pop     ax
        APPLY_ERR_V2_S16
        EMIT_SAMPLE_16 %1
        inc     byte [rwc_bit_idx]
        dec     byte [rwc_sb_cnt]
        jnz     %%loop_4bit
        jmp     %%sb_loop
%%ch_done:
        retn
%endmacro

rwc_decode_mid_16:
        DECODE_CHANNEL_BODY_16 0
rwc_decode_side_sub_16:
        mov     di, rwc_side_buf
        mov     word [rwc_target_cnt], 256
        DECODE_CHANNEL_BODY_16 1
rwc_decode_side_sub_16_8b:
        mov     di, rwc_side_buf
        mov     word [rwc_target_cnt], 512
        DECODE_CHANNEL_BODY_16 1
rwc_decode_mono_16:
        DECODE_CHANNEL_BODY_16 2

%macro MERGE_ONE_LR_16 1
        mov     ax, %1
        sar     ax, 1
        mov     bp, [es:di]
        push    ax
        add     ax, bp
        jno     short %%l_ok
        mov     ax, 7FFFh
        js      short %%l_ok
        mov     ax, 8000h
%%l_ok:
        mov     [es:di], ax
        pop     ax
        sub     bp, ax
        jno     short %%r_ok
        mov     bp, 7FFFh
        js      short %%r_ok
        mov     bp, 8000h
%%r_ok:
        mov     [es:di + 2], bp
        add     di, 4
%endmacro

rwc_merge_side_4to1_16:
        mov     si, rwc_side_buf
.m4_loop:
        lodsw
        mov     bx, ax
        cmp     word [rwc_rem_samples], 1
        je      short .last_s
        mov     dx, [si]
        jmp     short .interp
.last_s:
        mov     dx, bx
.interp:
        mov     cx, bx
        and     cx, dx
        mov     ax, bx
        xor     ax, dx
        sar     ax, 1
        add     cx, ax                  ; CX = s2
        mov     dx, bx
        and     dx, cx
        mov     ax, bx
        xor     ax, cx
        sar     ax, 1
        add     dx, ax                  ; DX = s1
        push    cx
        push    dx
        MERGE_ONE_LR_16 bx
        pop     dx
        MERGE_ONE_LR_16 dx
        pop     cx
        push    cx
        MERGE_ONE_LR_16 cx
        pop     cx
        mov     dx, bx
        cmp     word [rwc_rem_samples], 1
        je      short .s4_eq
        mov     dx, [si]
.s4_eq:
        mov     bx, cx
        and     bx, dx
        mov     ax, cx
        xor     ax, dx
        sar     ax, 1
        add     bx, ax                  ; BX = s3
        MERGE_ONE_LR_16 bx
        dec     word [rwc_rem_samples]
        jnz     .m4_loop
        retn

;=============================================================================

AC97_LoadFromRWC:
	test	byte [flags], ENDOFFILE
	jz	short .ac_go
	stc
	retn
.ac_go:
	push	es
	mov	es, ax
	xor	di, di
	mov	word [count], 0
.ac_lp:
	call	rwc_decode_to_es_di
	jc	short .ac_eof
	inc	word [rwc_cur_chunk]
	mov	ax, [rwc_last_pcm_bytes]
	add	[count], ax
	add	di, ax
	cmp	word [count], 16384
	jb	short .ac_lp
	pop	es
	clc
	retn
.ac_eof:
	mov	ax, [count]
	mov	di, ax
	mov	cx, 16384
	sub	cx, ax
	xor	ax, ax
	rep	stosb
	or	byte [flags], ENDOFFILE
	pop	es
	retn

rwc_decode_to_es_di:
	pushad
	mov	[rwc_out_off], di

	mov	bx, [FileHandle]
	mov	dx, rwc_io_buf
	mov	cx, 8
	mov	ah, 3Fh
	int	21h
	jc	.rwc_eof
	cmp	ax, 8
	jb	.rwc_eof

	mov	eax, [rwc_io_buf]
	mov	cx, ax
	shr	eax, 16
	mov	[rwc_enc_m_len], ax
	cmp	cx, 2500
	ja	.rwc_eof

	mov	dx, rwc_io_buf + 8
	mov	ah, 3Fh
	int	21h
	jc	.rwc_eof
	cmp	ax, cx
	jb	.rwc_eof

	cmp	byte [rwc_src_bits], 8
	je	short .decode_8bit

	; === 16-BIT RWC SOURCE ===
	cmp	byte [rwc_src_channels], 1
	je	short .decode_mono_16

	mov	si, rwc_io_buf + 8
	mov	di, [rwc_out_off]
	mov	word [rwc_target_cnt], 1024
	call	rwc_decode_mid_es32

	mov	si, rwc_io_buf + 8
	add	si, [rwc_enc_m_len]
	mov	di, rwc_side_buf
	mov	word [rwc_target_cnt], 256
	call	rwc_decode_side_ds32

	mov	di, [rwc_out_off]
	mov	word [rwc_rem_samples], 256
	call	rwc_merge_side_es32
	mov	word [rwc_last_pcm_bytes], 4096
	jmp	.rwc_ok

.decode_mono_16:
	mov	si, rwc_io_buf + 8
	mov	di, [rwc_out_off]
	mov	word [rwc_target_cnt], 2048
	cmp	word [WAVE_NumChannels], 2
	je	short .m16_to_st
	call	rwc_decode_mono_sb_es32
	mov	word [rwc_last_pcm_bytes], 4096
	jmp	.rwc_ok
.m16_to_st:
	call	rwc_decode_mono_es32
	mov	word [rwc_last_pcm_bytes], 8192
	jmp	.rwc_ok

	; === 8-BIT RWC SOURCE ===
.decode_8bit:
	cmp	word [WAVE_BitsPerSample], 16
	je	short .decode_8bit_ac97

	; SB16 Native 8-bit: decode into DS:rwc_pcm16_tmp (8192B), pack 4096 u8 -> ES:[rwc_out_off]
	push	es
	push	ds
	pop	es
	cmp	byte [rwc_src_channels], 1
	je	short .sb8_mono

	mov	si, rwc_io_buf + 8
	mov	di, rwc_pcm16_tmp
	mov	word [rwc_target_cnt], 2048
	call	rwc_decode_mid_es32

	mov	si, rwc_io_buf + 8
	add	si, [rwc_enc_m_len]
	mov	di, rwc_side_buf
	mov	word [rwc_target_cnt], 512
	call	rwc_decode_side_ds32

	mov	di, rwc_pcm16_tmp
	mov	word [rwc_rem_samples], 512
	call	rwc_merge_side_es32
	jmp	short .pack8_out

.sb8_mono:
	mov	si, rwc_io_buf + 8
	mov	di, rwc_pcm16_tmp
	mov	word [rwc_target_cnt], 4096
	call	rwc_decode_mono_sb_es32

.pack8_out:
	pop	es
	mov	si, rwc_pcm16_tmp
	mov	di, [rwc_out_off]
	mov	cx, 4096
.p8_loop:
	lodsw
	add	ax, 128
	jno	short .p8_no_ovf
	mov	ax, 7FFFh
	js	short .p8_no_ovf
	mov	ax, 8000h
.p8_no_ovf:
	mov	al, ah
	add	al, 80h
	stosb
	loop	.p8_loop
	mov	word [rwc_last_pcm_bytes], 4096
	jmp	short .rwc_ok

.decode_8bit_ac97:
	cmp	byte [rwc_src_channels], 1
	je	short .ac8_mono

	mov	si, rwc_io_buf + 8
	mov	di, [rwc_out_off]
	mov	word [rwc_target_cnt], 2048
	call	rwc_decode_mid_es32

	mov	si, rwc_io_buf + 8
	add	si, [rwc_enc_m_len]
	mov	di, rwc_side_buf
	mov	word [rwc_target_cnt], 512
	call	rwc_decode_side_ds32

	mov	di, [rwc_out_off]
	mov	word [rwc_rem_samples], 512
	call	rwc_merge_side_es32
	mov	word [rwc_last_pcm_bytes], 8192
	jmp	short .rwc_ok

.ac8_mono:
	mov	si, rwc_io_buf + 8
	mov	di, [rwc_out_off]
	mov	word [rwc_target_cnt], 4096
	call	rwc_decode_mono_es32
	mov	word [rwc_last_pcm_bytes], 16384

.rwc_ok:
	popad
	clc
	retn

.rwc_eof:
	popad
	stc
	retn

%macro RECONSTRUCT_V2_32 0
	shl	edx, cl
	movzx	eax, byte [rwc_cur_sm]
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
	;lea	eax, [ebx + ecx]
        mov     eax, ebx
        add     eax, ecx 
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
	mov	cl, [rwc_cur_sh]
%endmacro

%macro EMIT_ES32 1
%if %1 == 0
	mov	[es:di], ax
	add	di, 4
%elif %1 == 1
	mov	[di], ax
	add	di, 2
%elif %1 == 2
	mov	[es:di], ax
	mov	[es:di + 2], ax
	add	di, 4
%elif %1 == 3
	mov	[es:di], ax
	add	di, 2
%endif
%endmacro

%macro DECODE_CHANNEL_ES32 1
	lodsw
	EMIT_ES32 %1
	movsx	ebp, ax
	lodsw
	EMIT_ES32 %1
	movsx	ebx, ax

	lodsb
	mov	[rwc_sb_left], al
	inc	si

	mov	ax, [rwc_target_cnt]
	sub	ax, 2
	mov	[rwc_rem_samples], ax

%%sb_loop:
	cmp	byte [rwc_sb_left], 0
	je	%%done
	dec	byte [rwc_sb_left]

	lodsb
	mov	dl, al
	and	dl, 0Fh
	mov	[rwc_cur_sh], dl

	mov	dl, al
	shr	dl, 4
	and	dl, 03h
	mov	[rwc_cur_sm], dl

	shr	al, 6

	mov	dx, 32
	cmp	word [rwc_rem_samples], 32
	jnb	short %%cnt_ok
	mov	dx, [rwc_rem_samples]
%%cnt_ok:
	mov	[rwc_sb_cnt], dl
	sub	[rwc_rem_samples], dx

	mov	cl, [rwc_cur_sh]

	cmp	al, 1
	je	%%mode_2bit
	cmp	al, 2
	je	%%mode_3bit
	cmp	al, 3
	je	%%mode_4bit

	cmp	cl, 15
	jne	%%mode_1bit
%%loop_0bit:
	xor	edx, edx
	RECONSTRUCT_V2_32
	EMIT_ES32 %1
	dec	byte [rwc_sb_cnt]
	jnz	%%loop_0bit
	jmp	%%sb_loop

%%mode_1bit:
	mov	eax, [si]
	bswap	eax
	add	si, 4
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
	EMIT_ES32 %1
	dec	byte [rwc_sb_cnt]
	jnz	%%loop_1bit
	jmp	%%sb_loop

%%mode_2bit:
	mov	eax, [si]
	bswap	eax
	mov	[rwc_bit_buf], eax
	mov	eax, [si + 4]
	bswap	eax
	mov	[rwc_bit_buf2], eax
	add	si, 8

	mov	byte [rwc_bit_idx], 0
%%loop_2bit:
	cmp	byte [rwc_bit_idx], 16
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
	EMIT_ES32 %1
	inc	byte [rwc_bit_idx]
	dec	byte [rwc_sb_cnt]
	jnz	%%loop_2bit
	jmp	%%sb_loop

%%mode_3bit:
	mov	word [rwc_grp_left], 4
%%grp3_loop:
	movzx	edx, byte [si]
	shl	edx, 16
	movzx	ecx, byte [si + 1]
	shl	ecx, 8
	or	edx, ecx
	movzx	ecx, byte [si + 2]
	or	edx, ecx
	shl	edx, 8
	add	si, 3
	mov	[rwc_bit_buf], edx

	mov	cl, [rwc_cur_sh]
	mov	al, 8
	cmp	byte [rwc_sb_cnt], 8
	jnb	short %%g3_ok
	mov	al, [rwc_sb_cnt]
%%g3_ok:
	sub	[rwc_sb_cnt], al
	mov	[rwc_grp_cnt], al
%%s3_loop:
	mov	edx, [rwc_bit_buf]
	mov	eax, edx
	shl	eax, 3
	mov	[rwc_bit_buf], eax
	sar	edx, 29
	RECONSTRUCT_V2_32
	EMIT_ES32 %1
	dec	byte [rwc_grp_cnt]
	jnz	%%s3_loop
	dec	byte [rwc_grp_left]
	jnz	%%grp3_loop
	jmp	%%sb_loop

%%mode_4bit:
	mov	byte [rwc_bit_idx], 0
%%loop_4bit:
	test	byte [rwc_bit_idx], 1
	jnz	short %%n4_lo
	lodsb
	mov	[rwc_cur_byte], al
	sar	al, 4
	jmp	short %%n4_apply
%%n4_lo:
	mov	al, [rwc_cur_byte]
	shl	al, 4
	sar	al, 4
%%n4_apply:
	movsx	edx, al
	RECONSTRUCT_V2_32
	EMIT_ES32 %1
	inc	byte [rwc_bit_idx]
	dec	byte [rwc_sb_cnt]
	jnz	%%loop_4bit
	jmp	%%sb_loop

%%done:
	retn
%endmacro

rwc_decode_mid_es32:
	DECODE_CHANNEL_ES32 0
rwc_decode_side_ds32:
	DECODE_CHANNEL_ES32 1
rwc_decode_mono_es32:
	DECODE_CHANNEL_ES32 2
rwc_decode_mono_sb_es32:
	DECODE_CHANNEL_ES32 3

%macro MERGE_ONE_ES32 1
	mov	edx, %1
	sar	edx, 1
	movsx	ecx, word [es:di]

	;lea	eax, [ecx + edx]
        mov     eax, ecx
        add     eax, edx
	cmp	eax, 32767
	jle	short %%ml_min
	mov	eax, 32767
%%ml_min:
	cmp	eax, -32768
	jge	short %%ml_ok
	mov	eax, -32768
%%ml_ok:
	mov	[es:di], ax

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
	mov	[es:di + 2], ax
	add	di, 4
%endmacro

rwc_merge_side_es32:
	mov	si, rwc_side_buf
.m4_loop:
	movsx	ebx, word [si]
	add	si, 2
	cmp	word [rwc_rem_samples], 1
	je	short .last_s
	movsx	edx, word [si]
	jmp	short .interp
.last_s:
	mov	edx, ebx
.interp:
	;lea	eax, [ebx + edx]
	mov	eax, ebx
	add	eax, edx
	sar	eax, 1
	mov	[rwc_s2_tmp], eax
	;lea	eax, [ebx + eax]
        add     eax, ebx
	sar	eax, 1
	mov	[rwc_s1_tmp], eax
	mov	eax, [rwc_s2_tmp]
	;lea	eax, [eax + edx]
        add     eax, edx
	sar	eax, 1
	mov	[rwc_s3_tmp], eax

	MERGE_ONE_ES32 ebx
	MERGE_ONE_ES32 dword [rwc_s1_tmp]
	MERGE_ONE_ES32 dword [rwc_s2_tmp]
	MERGE_ONE_ES32 dword [rwc_s3_tmp]

	dec	word [rwc_rem_samples]
	jnz	.m4_loop
	retn

;=============================================================================
;	Write AC'97 Hadrware Information
;=============================================================================
	
	; 08/02/2025
	; 07/02/2025
	; 04/02/2025 - cgaplay.asm

write_audio_dev_info:
	; 08/02/2025
	xor	bh, bh
	cmp	byte [audio_hardware], 1
	jne	short write_ac97_pci_dev_info

;-----------------------------------------------------------------------------
	
	; 08/02/2025
	; 07/02/2025
	; 04/02/2025 - cgaplay2.asm	
write_sb16_dev_info:
	;xor	bh, bh ; 08/02/2025
	mov	ax, [audio_io_base]
	mov	bl, al
	mov	dl, bl
	and	bl, 0Fh
	mov	al, [bx+hex_chars]
	mov	[msgBasePort+2], al
	mov	bl, dl
	shr	bl, 4
	mov	al, [bx+hex_chars]
	mov	[msgBasePort+1], al
	mov	bl, ah
	; 20/12/2024
	;mov	dl, bl
	;and	bl, 0Fh
	mov	al, [bx+hex_chars]
	mov	[msgBasePort], al

	; 07/02/2025
	;xor	ax, ax
	;mov	al, [IRQnum]
	; 27/11/2024
	mov	al, [audio_intr]
	;mov	cl, 10
	;div	cl
	;add	ah, 30h
	;mov	[msgIRQ], ah
	; 25/11/2024
	add	al, 30h
	; 07/02/2025
	mov	[msgSB16IRQ], al

	sys_msg msgSB16Info, 07h

	retn

;-----------------------------------------------------------------------------

write_ac97_pci_dev_info:
	; 01/01/2025 (cgaplay.asm)
	; 19/11/2024
	; 30/05/2024
	; 06/06/2017
	; 03/06/2017
	; BUS/DEV/FN
	;	00000000BBBBBBBBDDDDDFFF00000000
	; DEV/VENDOR
	;	DDDDDDDDDDDDDDDDVVVVVVVVVVVVVVVV

	mov	eax, [dev_vendor]
	;xor	bh, bh
	mov	bl, al
	mov	dl, bl
	and	bl, 0Fh
	mov	al, [bx+hex_chars]
	mov	[msgVendorId+3], al
	mov	bl, dl
	shr	bl, 4
	mov	al, [bx+hex_chars]
	mov	[msgVendorId+2], al
	mov	bl, ah
	mov	dl, bl
	and	bl, 0Fh
	mov	al, [bx+hex_chars]
	mov	[msgVendorId+1], al
	mov	bl, dl
	shr	bl, 4
	mov	al, [bx+hex_chars]
	mov	[msgVendorId], al
	shr	eax, 16
	mov	bl, al
	mov	dl, bl
	and	bl, 0Fh
	mov	al, [bx+hex_chars]
	mov	[msgDevId+3], al
	mov	bl, dl
	shr	bl, 4
	mov	al, [bx+hex_chars]
	mov	[msgDevId+2], al
	mov	bl, ah
	mov	dl, bl
	and	bl, 0Fh
	mov	al, [bx+hex_chars]
	mov	[msgDevId+1], al
	mov	bl, dl
	shr	bl, 4
	mov	al, [bx+hex_chars]
	mov	[msgDevId], al

	mov	eax, [bus_dev_fn]
	shr	eax, 8
	mov	bl, al
	mov	dl, bl
	and	bl, 7 ; bit 0,1,2
	mov	al, [bx+hex_chars]
	mov	[msgFncNo+1], al
	mov	bl, dl
	shr	bl, 3
	mov	dl, bl
	and	bl, 0Fh
	mov	al, [bx+hex_chars]
	mov	[msgDevNo+1], al
	mov	bl, dl
	shr	bl, 4
	mov	al, [bx+hex_chars]
	mov	[msgDevNo], al
	mov	bl, ah
	mov	dl, bl
	and	bl, 0Fh
	mov	al, [bx+hex_chars]
	mov	[msgBusNo+1], al
	mov	bl, dl
	shr	bl, 4
	mov	al, [bx+hex_chars]
	mov	[msgBusNo], al

	;mov	ax, [ac97_NamBar]
	mov	ax, [NAMBAR]
	mov	bl, al
	mov	dl, bl
	and	bl, 0Fh
	mov	al, [bx+hex_chars]
	mov	[msgNamBar+3], al
	mov	bl, dl
	shr	bl, 4
	mov	al, [bx+hex_chars]
	mov	[msgNamBar+2], al
	mov	bl, ah
	mov	dl, bl
	and	bl, 0Fh
	mov	al, [bx+hex_chars]
	mov	[msgNamBar+1], al
	mov	bl, dl
	shr	bl, 4
	mov	al, [bx+hex_chars]
	mov	[msgNamBar], al

	;mov	ax, [NABMBAR]
	mov	ax, [NABMBAR]
	mov	bl, al
	mov	dl, bl
	and	bl, 0Fh
	mov	al, [bx+hex_chars]
	mov	[msgNabmBar+3], al
	mov	bl, dl
	shr	bl, 4
	mov	al, [bx+hex_chars]
	mov	[msgNabmBar+2], al
	mov	bl, ah
	mov	dl, bl
	and	bl, 0Fh
	mov	al, [bx+hex_chars]
	mov	[msgNabmBar+1], al
	mov	bl, dl
	shr	bl, 4
	mov	al, [bx+hex_chars]
	mov	[msgNabmBar], al

	xor	eax, eax
	mov	al, [ac97_int_ln_reg]
	mov	cl, 10
	div	cl
	; 23/11/2024
	;add	[msgIRQ], ax
	add	ax, 3030h
	mov	[msgIRQ], ax
	; 07/02/2025
	;and	al, al
	cmp	al, 30h
	jnz	short _w_ac97imsg_
	mov	al, [msgIRQ+1]
	mov	ah, ' '
	mov	[msgIRQ], ax
_w_ac97imsg_:
	sys_msg msgAC97Info, 07h

	; 19/11/2024
        ;retn

;-----------------------------------------------------------------------------

	; 30/05/2024
write_VRA_info:
	sys_msg	msgVRAheader, 07h
	cmp	byte [VRA], 0
	jna	short _w_VRAi_no
_w_VRAi_yes:
	sys_msg msgVRAyes, 07h
	retn
_w_VRAi_no:
	sys_msg msgVRAno, 07h
	retn

;=============================================================================
;	Write WAV File Information
;=============================================================================

	; 07/02/2025

write_wav_file_info:
	sys_msg msgRwcFileName, 0Fh
	sys_msg rwc_file_name, 0Fh

write_sample_rate:
	mov	ax, [WAVE_SampleRate]
	; ax = sample rate (hertz)
	xor	dx, dx
	mov	cx, 10
	div	cx
	add	[msgHertz+4], dl
	sub	dx, dx
	div	cx
	add	[msgHertz+3], dl
	sub	dx, dx
	div	cx
	add	[msgHertz+2], dl
	sub	dx, dx
	div	cx
	add	[msgHertz+1], dl
	add	[msgHertz], al
	
	sys_msg	msgSampleRate, 0Fh

	mov	bp, msg16Bits
	cmp	byte [WAVE_BitsPerSample], 16
	je	short wsr_1
	mov	bp, msg8Bits
wsr_1:
	sys_msg	bp, 0Fh

	mov	bp, msgMono
	cmp	byte [WAVE_NumChannels], 1
	je	short wsr_2
	mov	bp, msgStereo
wsr_2:
	sys_msg	bp, 0Fh
        retn

;=============================================================================
;	Audio System Initialization
;=============================================================================
	
	; 08/02/2025
	; 06/02/2025
audio_system_init:
	cmp	byte [audio_hardware], 1
	je	short sb16_init

	call	ac97_init
	jnc	short init_ok

	; 08/02/2025
	mov	bp, ac97_init_err_msg

init_error:
	;sys_msg init_err_msg, 0Fh
	sys_msg	bp, 0Fh

	stc
init_ok:
	retn

;=============================================================================
;	Sound Blaster 16 Initialization
;=============================================================================

	; 08/02/2025 (*) (wave graphics/scope synchronization)
	; 08/02/2025
	; 06/02/2025
sb16_init:
	; 04/02/2025 - cgaplay2.asm
	; 25/11/2024
	; 24/11/2024
	; Ref: TRDOS 386 Kernel v2.0.9, audio.s (06/06/2024)
	;      SbInit_play procedure (06/08/2022, v2.0.5)

	mov	ax, ds
	mov	dx, ax
	shr	dx, 12
	shl	ax, 4
	add	ax, dma_buffer
	adc	dx, 0
	mov	bx, ax	; linear address
	; dx = page number

	;mov	cx, dma_buffer_size ; 32768
	; 08/02/2025 (*)
	mov	cx, [buffersize] ; = [loadsize] for SB16
	shl	cx, 1	; 2*[buffersize] = dma buffer size

	cmp	byte [WAVE_BitsPerSample], 16
	jne	short sbInit_0 ; set 8 bit DMA buffer

	; 26/11/2024
	mov	ax, dx	; page number
	
	; convert byte count to word count
	; 26/11/2024
	;dec	cx
	shr	cx, 1
	dec	cx	; word count - 1

	; convert byte offset to word offset
	shr	ax, 1
	rcr	bx, 1
	; 26/11/2024
	;shr	bx, 1

	; 16 bit DMA buffer setting (DMA channel 5)
	mov	al, 05h  ; set mask bit for channel 5 (4+1)
	out	0D4h, al
	
	xor	al, al   ; stops all DMA processes on selected channel
	out	0D8h, al ; clear selected channel register

	mov	al, bl	 ; byte 0 of DMA buffer offset in words (physical)
	out	0C4h, al ; DMA channel 5 port number

	mov	al, bh   ; byte 1 of DMA buffer offset in words (physical)
	out	0C4h, al
	
	; 26/11/2024
	and	dl, 0FEh ; clear bit 0 (not necessary, it will be ignored)

	mov	al, dl   ; byte 2 of DMA buffer address (physical)
	out	8Bh, al  ; page register port addr for channel 5

	mov	al, cl   ; low byte of DMA count - 1
	out	0C6h, al ; count register port addr for channel 5

	mov	al, ch   ; high byte of DMA count - 1
	out	0C6h, al

	; channel 5, read, autoinitialized, single mode
	mov	al, 59h
	out	0D6h, al ; DMA mode register port address

	mov	al, 01h  ; clear mask bit for channel 5
	out	0D4h, al ; DMA mask register port address

	jmp	short ResetDsp

sbInit_0:
	dec	cx	; byte count - 1

	; 8 bit DMA buffer setting (DMA channel 1)
	mov	al, 05h ; set mask bit for channel 1 (4+1)
	out	0Ah, al ; DMA mask register

	xor	al, al  ; stops all DMA processes on selected channel
	out	0Ch, al ; clear selected channel register

	mov	al, bl	; byte 0 of DMA buffer address (physical)
	out	02h, al ; DMA channel 1 port number

	mov	al, bh  ; byte 1 of DMA buffer address (physical)
	out	02h, al

	mov	al, dl  ; byte 2 of DMA buffer address (physical)
	out	83h, al ; page register port addr for channel 1

	mov	al, cl  ; low byte of DMA count - 1
	out	03h, al ; count register port addr for channel 1

	mov	al, ch  ; high byte of DMA count - 1
	out	03h, al

	; channel 1, read, autoinitialized, single mode
	mov	al, 59h
	out	0Bh, al ; DMA mode register port address

	mov	al, 01h ; clear mask bit for channel 1
	out	0Ah, al ; DMA mask register port address

ResetDsp:
	mov	dx, [audio_io_base]
	;add	dx, 06h
	add	dl, 06h
	mov	al, 1
	out	dx, al

	in	al, dx
	in	al, dx
	in	al, dx
	in	al, dx

	xor	ax, ax
	out	dx, al

	mov	cx, 100
WaitId:
	mov	dx, [audio_io_base]
	add	dl, 0Eh
	in	al, dx
	or	al, al
	;js	short sb_GetId
	; 26/11/2024
	jns	short sb_next
	;loop	WaitId
	;jmp	sb_Exit

sb_GetId:
	mov	dx, [audio_io_base]
	;add	dx, 0Ah
	add	dl, 0Ah
	in	al, dx
	cmp	al, 0AAh
	je	short SbOk
sb_next:
	loop	WaitId
	;stc

	; 08/02/2025
	mov	bp, sb16_init_err_msg
	jmp	init_error

SbOk:
	retn

;-----------------------------------------------------------------------------
;-----------------------------------------------------------------------------

	; 08/02/2025 (*) (Wave scope/graphics synchronization)
	; 07/02/2025
	; 06/02/2025

sb16_init_play:
	mov	dx, [audio_io_base]
	;add	dx, 0Ch
	add	dl, 0Ch
	SbOut	0D1h	; Turn on speaker
	SbOut	41h	; 8 bit or 16 bit transfer
	mov	bx, [WAVE_SampleRate] ; sampling rate (Hz)
	SbOut	bh	; sampling rate high byte
	SbOut	bl	; sampling rate low byte

	; 25/11/2024
StartDMA:
	; autoinitialized mode
	cmp	byte [WAVE_BitsPerSample], 16 ; 16 bit samples
	je	short sb_play_1
	; 8 bit samples
	mov	bx, 0C6h ; 8 bit output (0C6h)
	cmp	byte [WAVE_NumChannels], 2 ; 1 = mono, 2 = stereo
	jb	short sb_play_2
	mov	bh, 20h	; 8 bit stereo (20h)
	jmp	short sb_play_2
sb_play_1:
	; 16 bit samples
	mov	bx, 10B6h ; 16 bit output (0B6h)
	cmp	byte [WAVE_NumChannels], 2 ; 1 = mono, 2 = stereo
	jb	short sb_play_2
	add	bh, 20h	; 16 bit stereo (30h)
sb_play_2:
	; PCM output (8/16 bit mono autoinitialized transfer)
	SbOut   bl	; bCommand
	SbOut	bh	; bMode
	; 25/11/2024
	;mov	bx, dma_buffer_size/2
	; 08/02/2025 (*)
	mov	bx, [buffersize] ; = [loadsize] for SB16
			; half buffer size
	cmp	byte [WAVE_BitsPerSample], 16 ; 16 bit DMA
	jne	short sb_play_3
	shr	bx, 1	; byte count to word count (samples)
sb_play_3:
	dec	bx ; wBlkSize is one less than the actual size
	SbOut   bl
	SbOut   bh

	; 24/11/2024
	;mov	byte [stopped], 0 ; playing !

	; 06/02/2025
	mov	byte [volume], 13 ; max = 15, min = 0

	; 07/02/2025
	call	SetPCMOutVolume

	retn

;-----------------------------------------------------------------------------

	; 09/02/2025
	; 06/02/2025
	; 02/01/2025
	; 24/11/2024
	; Ref: TRDOS 386 Kernel v2.0.9 audio.s (06/06/2024)
	;      sb16_stop procedure (06/08/2022, v2.0.5)	
sb16_stop:
	; 09/02/2025
	; 02/01/2025
	;mov	byte [stopped], 2
	;
	mov	dx, [audio_io_base]
	;add	dx, 0Ch
	add	dl, 0Ch

	mov	bl, 0D9h ; exit auto-initialize 16 bit transfer
	; stop  autoinitialized DMA transfer mode 
	cmp	byte [WAVE_BitsPerSample], 16 ; 16 bit samples
	je	short sb16_stop_1
	;mov	bl, 0DAh ; exit auto-initialize 8 bit transfer
	inc	bl
sb16_stop_1:
	SbOut	bl ; exit auto-initialize transfer command

	xor     al, al ; stops all DMA processes on selected channel

	cmp	byte [WAVE_BitsPerSample], 16 ; 16 bit samples
	je	short sb16_stop_2
	out	0Ch, al ; clear selected channel register
	jmp	short sb16_stop_3

sb16_stop_2:
	out	0D8h, al ; clear selected channel register

sb16_stop_3:
	; 24/11/2024
	mov	byte [stopped], 2 ; stop !
SbDone:
	;mov	dx, [audio_io_base]
	;add	dx, 0Ch
	SbOut   0D0h
	SbOut   0D3h
sb16_stop_4:
	retn

;-----------------------------------------------------------------------------

	; 06/02/2025
	; 02/01/2025
	; 24/11/2024
	; Ref: TRDOS 386 Kernel v2.0.9 audio.s (06/06/2024)
	;      sb16_pause procedure (06/08/2022, v2.0.5)	
sb16_pause:
	; 02/01/2025
	mov	byte [stopped], 1 ; paused
	;
	mov	dx, [audio_io_base]
	;add	dx, 0Ch ; Command & Data Port
	add	dl, 0Ch
	cmp	byte [WAVE_BitsPerSample], 16 ; 16 bit samples
	je	short sb_pause_1
	; 8 bit samples
	mov	bl, 0D0h ; 8 bit DMA mode
	jmp	short sb_pause_2
sb_pause_1:
	; 16 bit samples
	mov	bl, 0D5h ; 16 bit DMA mode
sb_pause_2:
	SbOut   bl ; bCommand
sb_pause_3:
	retn

;-----------------------------------------------------------------------------

	; 06/02/2025
	; 02/01/2025
	; 24/11/2024
	; Ref: TRDOS 386 Kernel v2.0.9 audio.s (06/06/2024)
	;      sb16_continue procedure (06/08/2022, v2.0.5)
sb16_play:
sb16_continue:
	; 02/01/2025
	; continue to play (after pause)
	mov	byte [stopped], 0
	;
	mov	dx, [audio_io_base]
	;add	dx, 0Ch ; Command & Data Port
	add	dl, 0Ch
	cmp	byte [WAVE_BitsPerSample], 16 ; 16 bit samples
	je	short sb_cont_1
	; 8 bit samples
	mov	bl, 0D4h ; 8 bit DMA mode
	jmp	short sb_cont_2
sb_cont_1:
	; 16 bit samples
	mov	bl, 0D6h ; 16 bit DMA mode
sb_cont_2:     
	SbOut   bl ; bCommand
sb_cont_3:
	retn

;=============================================================================
;	AC'97 Audio System Initialization
;============================================================================

	; 06/02/2025
ac97_init:
	; 04/02/2025 - cgaplay.asm
codecConfig:
	; 30/05/2024
	; 19/05/2024
	; 19/11/2023
	; 15/11/2023
	; 04/11/2023
	; 17/02/2017 
	; 07/11/2016 (Erdogan Tan)

	;AC97_EA_VRA equ 1
	AC97_EA_VRA equ BIT0

	; 04/11/2023
init_ac97_controller:
	mov	eax, [bus_dev_fn]
	mov	al, PCI_CMD_REG
	call	pciRegRead16		; read PCI command register
	or      dl, IO_ENA+BM_ENA	; enable IO and bus master
	call	pciRegWrite16

	;call	delay_100ms

	; 19/05/2024
	; ('PLAYMOD3.ASM', Erdogan Tan, 18/05/2024)

init_ac97_codec:
	; 18/11/2023
	mov	bp, 40
	; 29/05/2024
	;mov	bp, 1000
_initc_1:
	; 30/05/2024
	mov	dx, GLOB_STS_REG ; 30h
	add	dx, [NABMBAR]
	in	eax, dx

	; 19/05/2024
	call	delay1_4ms

	cmp	eax, 0FFFFFFFFh ; -1
	jne	short _initc_3
_initc_2:
	dec	bp
	jz	short _ac97_codec_ready

	call	delay_100ms
	jmp	short _initc_1
_initc_3:
	test	eax, CTRL_ST_CREADY
	jnz	short _ac97_codec_ready

	; 30/05/2024
	cmp	byte [reset], 1
	jnb	short _initc_2

	call	reset_ac97_codec
	; 30/05/2024
	mov	byte [reset], 1
	; 19/05/2024
	jmp	short _initc_2

_ac97_codec_ready:
	mov	dx, [NAMBAR]
	;add	dx, 0 ; ac_reg_0 ; reset register
	out	dx, ax
	
	call	delay_100ms

	; 19/11/2023
	or	bp, bp
	jnz	short _ac97_codec_init_ok

	xor	ax, ax ; 0
	mov	dx, [NAMBAR]
	add	dx, CODEC_REG_POWERDOWN
	out	dx, ax

	; 30/05/2024
	call	delay1_4ms

	; 19/11/2023
	; wait for 1 second
	; 19/05/2024
	mov	cx, 1000 ; 1000*4*0.25ms = 1s
	;;mov	cx, 10
	; 30/05/2024
	;mov	cx, 40
_ac97_codec_rloop:
	;call	delay_100ms

	; 30/05/2024
	mov	dx, [NAMBAR]
	add	dx, CODEC_REG_POWERDOWN
	in	ax, dx

	call	delay1_4ms
	
	and	ax, 0Fh
	cmp	al, 0Fh
	je	short _ac97_codec_init_ok
	loop	_ac97_codec_rloop 

init_ac97_codec_err1:
	;stc	; cf = 1 ; 19/05/2024
init_ac97_codec_err2:
	retn

_ac97_codec_init_ok:
	call 	reset_ac97_controller

	; 30/05/2024
	; 19/05/2024
	;call	delay_100ms

	; 30/05/2024
	call	delay1_4ms
	call	delay1_4ms
	call	delay1_4ms
	call	delay1_4ms

setup_ac97_codec:
	; 12/11/2023
	cmp	word [WAVE_SampleRate], 48000
	je	short skip_rate
	
	; 30/05/2024
	; 19/05/2024
	;call	delay1_4ms

	; 30/05/2024
	;cmp	byte [VRA], 0
	;jna	short skip_rate

	; 11/11/2023
	mov	dx, [NAMBAR]
	add	dx, CODEC_EXT_AUDIO_CTRL_REG  	; 2Ah
	in	ax, dx

	; 30/05/2024
	; 19/05/2024
	call	delay1_4ms
	
	; 13/11/2024
	;and	al, NOT BIT1 ; Clear DRA
	;;;
	; 30/05/2024
	;and	al, NOT (BIT1+BIT0) ; Clear DRA+VRA
	; 01/01/2025 (NASM)
	and	al, ~(BIT1+BIT0)
	out	dx, ax

	call	check_vra

	cmp	byte [VRA], 0
	jna	short skip_rate

	mov	dx, [NAMBAR]
	add	dx, CODEC_EXT_AUDIO_CTRL_REG  	; 2Ah
	in	ax, dx
	;and	al, ~BIT1 ; Clear DRA
	;;;

	or	al, AC97_EA_VRA ; 1 ; 04/11/2023
	; 30/05/2024
	mov	dx, [NAMBAR]
	add	dx, CODEC_EXT_AUDIO_CTRL_REG  	; 2Ah

	out	dx, ax			; Enable variable rate audio

	mov	cx, 10
check_vra_loop:
	call	delay_100ms
	; 30/05/2024
	;call	delay1_4ms

	; 30/05/2024
	mov	dx, [NAMBAR]
	add	dx, CODEC_EXT_AUDIO_CTRL_REG  	; 2Ah
	; 11/11/2023
	in	ax, dx
	
	test	al, AC97_EA_VRA ; 1
	jnz	short set_rate

	; 11/11/2023
	loop	check_vra_loop

;vra_not_supported:	; 19/05/2024
	mov	byte [VRA], 0
	jmp	short skip_rate

set_rate:
	mov	ax, [WAVE_SampleRate] ; 17/02/2017 (Erdogan Tan)

	mov    	dx, [NAMBAR]               	
	add    	dx, CODEC_PCM_FRONT_DACRATE_REG	; 2Ch
	out	dx, ax 			; PCM Front/Center Output Sample Rate

	;call	delay_100ms
	; 30/05/2024
	call	delay1_4ms

	; 12/11/2023
skip_rate:
	mov	ax, 0202h
  	mov	dx, [NAMBAR]
  	add	dx, CODEC_MASTER_VOL_REG	; 02h
	out	dx, ax

	; 11/11/2023
	call	delay1_4ms
	call	delay1_4ms
	call	delay1_4ms
	call	delay1_4ms

	mov	ax, 0202h
  	mov	dx, [NAMBAR]
  	add	dx, CODEC_PCM_OUT_REG		; 18h
  	out	dx, ax
	
	; 11/11/2023
	call	delay1_4ms
	call	delay1_4ms
	call	delay1_4ms
	call	delay1_4ms

	; 30/05/2024
	; 19/05/2024
	;clc

	; 06/02/2025
	mov	byte [volume], 29 ; max = 31, min = 0

        retn

;-----------------------------------------------------------------------------

reset_ac97_controller:
	; 19/05/2024
	; 11/11/2023
	; 10/06/2017
	; 29/05/2017
	; 28/05/2017
	; reset AC97 audio controller registers
	xor     ax, ax
        mov	dx, PI_CR_REG
	add	dx, [NABMBAR]
	out     dx, al

	; 19/05/2024
	call	delay1_4ms

        mov     dx, PO_CR_REG
	add	dx, [NABMBAR]
	out     dx, al

	; 19/05/2024
	call	delay1_4ms

        mov     dx, MC_CR_REG
	add	dx, [NABMBAR]
	out     dx, al

	; 19/05/2024
	call	delay1_4ms

        mov     al, RR
        mov     dx, PI_CR_REG
	add	dx, [NABMBAR]
	out     dx, al

	; 19/05/2024
	call	delay1_4ms

        mov     dx, PO_CR_REG
	add	dx, [NABMBAR]
	out     dx, al

	; 19/05/2024
	call	delay1_4ms

        mov     dx, MC_CR_REG
	add	dx, [NABMBAR]
	out     dx, al

	; 19/05/2024
	call	delay1_4ms

	retn

;-----------------------------------------------------------------------------

reset_ac97_codec:
	; 11/11/2023
	; 28/05/2017 - Erdogan Tan (Ref: KolibriOS, intelac97.asm)
	mov	dx, GLOB_CNT_REG ; 2Ch
	add	dx, [NABMBAR]
	in	eax, dx

	;test	eax, 2
	; 06/08/2022
	test	al, 2
	jz	short _r_ac97codec_cold

	call	warm_ac97codec_reset
	jnc	short _r_ac97codec_ok
_r_ac97codec_cold:
        call    cold_ac97codec_reset
        jnc     short _r_ac97codec_ok
	
	; 16/04/2017
        ;xor	eax, eax	; timeout error
       	;stc
	retn

_r_ac97codec_ok:
        xor     eax, eax
        ;mov	al, VIA_ACLINK_C00_READY ; 1
        inc	al
	retn

;-----------------------------------------------------------------------------

warm_ac97codec_reset:
	; 11/11/2023
	; 06/08/2022 - TRDOS 386 v2.0.5
	; 28/05/2017 - Erdogan Tan (Ref: KolibriOS, intelac97.asm)
	mov	eax, 6
	mov	dx, GLOB_CNT_REG ; 2Ch
	add	dx, [NABMBAR]
	out	dx, eax

	mov	cx, 10	; total 1s
_warm_ac97c_rst_wait:
	call	delay_100ms

	mov	dx, GLOB_STS_REG ; 30h
	add	dx, [NABMBAR]
	in	eax, dx

	test	eax, CTRL_ST_CREADY
	jnz	short _warm_ac97c_rst_ok

        dec     cx
        jnz     short _warm_ac97c_rst_wait

_warm_ac97c_rst_fail:
        stc
_warm_ac97c_rst_ok:
	retn

;-----------------------------------------------------------------------------

cold_ac97codec_reset:
	; 11/11/2023
	; 06/08/2022 - TRDOS 386 v2.0.5
	; 28/05/2017 - Erdogan Tan (Ref: KolibriOS, intelac97.asm)
        mov	eax, 2
	mov	dx, GLOB_CNT_REG ; 2Ch
	add	dx, [NABMBAR]
	out	dx, eax

	call	delay_100ms 	; wait 100 ms
	call	delay_100ms 	; wait 100 ms
	call	delay_100ms 	; wait 100 ms
	call	delay_100ms 	; wait 100 ms

	mov	cx, 16	; total 20*100 ms = 2s

_cold_ac97c_rst_wait:
	mov	dx, GLOB_STS_REG ; 30h
	add	dx, [NABMBAR]
	in	eax, dx

	test	eax, CTRL_ST_CREADY
	jnz	short _cold_ac97c_rst_ok

	call	delay_100ms

        dec     cx
        jnz     short _cold_ac97c_rst_wait

_cold_ac97c_rst_fail:
        stc
_cold_ac97c_rst_ok:
	retn

;-----------------------------------------------------------------------------

; 13/11/2024
; 30/05/2024
%if 1
check_vra:
	; 30/05/2024
	mov	byte [VRA], 1

	; 29/05/2024 - audio.s (TRDOS 386 Kernel) - 27/05/2024
	; 24/05/2024
	; 23/05/2024
	mov	dx, [NAMBAR]
	add	dx, CODEC_EXT_AUDIO_REG	; 28h
	in	ax, dx

	; 30/05/2024
	; 23/05/2024
	call	delay1_4ms

	; 30/05/2024
	test	al, BIT0
	;test	al, 1 ; BIT0 ; Variable Rate Audio bit
	jnz	short check_vra_ok

vra_not_supported:
	; 13/11/2023
	mov	byte [VRA], 0
check_vra_ok:
	retn
%endif

;-----------------------------------------------------------------------------
;-----------------------------------------------------------------------------

	; 08/02/2025
ac97_play_setup:

	; 07/02/2025
	; 06/02/2025

;ac97_init_play:
	;;;
	; 04/02/2025
	; 01/01/2025 (cgaplay.asm)
	; 28/11/2024 (ac97play.asm)
	; 25/11/2023
	; 18/11/2023 (ich_wav4.asm)
	; 13/11/2023 (ich_wav3.asm)

	cmp	byte [VRA], 1
	jb	short chk_sample_rate

;playwav_48_khz:
	jmp	allocate_memory

       ; 27/12/2026 - rwcplay4.asm 
chk_sample_rate:
	; set conversion parameters
	; (for 8, 11.025, 16, 22.050, 24, 32 kHZ)
	mov	ax, [WAVE_SampleRate]
	cmp	ax, 48000
	je	short playwav_48_khz

vra_err:
	sys_msg msg_no_vra, 0Fh
	jmp	Exit

; ----------------------------------------------------------------------------

	; 09/02/2025
	; 08/02/2025

playwav_48_khz:  ; 27/12/2026 - rwcplay4.asm
allocate_memory:
	; allocate 256 bytes of data for DCM_OUT Buffer Descriptor List. (BDL)

	;mov	ax, BDL_SIZE / 16
	; 09/02/2025
	mov	bx, BDL_SIZE / 16
	call	memAlloc
	mov	[BDL_BUFFER], ax	; segment

	; allocate 2 buffers, 64k each for now.

	;;mov	ax, BUFFERSIZE / 16	; 64k for .WAV file
	;mov	bx, [buffersize]	; word count
	; 09/02/2025
	mov	bx, ax ; **
	add	bx, 7
	shr	bx, 3	; / 8		; paragraph count
	push	bx
	call	memAlloc
	mov	[WAV_BUFFER_1], ax	; segment

	;;mov	ax, BUFFERSIZE / 16
	;mov	bx, [buffersize]	; word count
	;add	bx, 7
	;shr	bx, 3	; / 8		; paragraph count
	pop	bx
	call	memAlloc
	mov	[WAV_BUFFER_2], ax	; segment

	retn

;-----------------------------------------------------------------------------
;-----------------------------------------------------------------------------

        ; 27/12/2026 - rwcplay4.asm - Google AI
	; 08/02/2025
ac97_init_play:

	; 06/02/2025
_PlayNow:
	; 01/01/2025 (cgaplay.asm)
	; 18/12/2024 (ac97play.asm)
	; 30/12/2024 (cgaplay.s)
	; 29/12/2024 (vgaplay3.s)
	; 02/12/2024 (ac97play.s)

	; 29/05/2024 (TRDOS 386, playwav7.s)
	; ((Modified from playwav4.asm, ich_wav4.asm))
	; ------------------

	; create Buffer Descriptor List

	;  Generic Form of Buffer Descriptor
	;  ---------------------------------
	;  63   62    61-48    47-32   31-0
	;  ---  ---  --------  ------- -----
	;  IOC  BUP -reserved- Buffer  Buffer
	;		      Length   Pointer
	;		      [15:0]   [31:0]

	; 09/02/2025
	; 08/02/2025
	push	es
	mov	ax, [BDL_BUFFER]	; get segment # for BDL
	mov	es, ax

	mov	cx, 32 / 2		; make 32 entries in BDL
	xor	di, di
	;mov	di, bdl_buffer
_pw0:
	movzx	eax, word [WAV_BUFFER_1]
	shl	eax, 4			; convert seg:off ->0:offset
	stosd				; store pointer to wavbuffer1

	;mov	eax, BUFFERSIZE / 2	; size of buffer (32K) in (16bit) words
	; 13/11/2023 (ich_wav3.asm) - 18/11/2023 (ich_wav4.asm)
	mov	eax, [buffersize]

	;or	eax, IOC + BUP
	; 06/11/2023 (TUNELOOP version, without interrupt)
	or	eax, BUP
	stosd

	movzx	eax, word [WAV_BUFFER_2]
	shl	eax, 4			; convert seg:off ->0:offset
	stosd				; store pointer to wavbuffer2

	;mov	eax, BUFFERSIZE / 2 ; size of half buffer (32K)
	; 13/11/2023 (ich_wav3.asm) - 18/11/2023 (ich_wav4.asm)
	mov	eax, [buffersize]

	;or	eax, IOC + BUP
	; 06/11/2023 (TUNELOOP version, without interrupt)
	or	eax, BUP
	stosd

	loop	_pw0
	pop	es

        ; 27/12/2026 - rwcplay4.asm
ac97_RePlayRWC:
	mov	ax, [WAV_BUFFER_1]
	call	AC97_LoadFromRWC
	mov	ax, [count]
	add	[LoadedDataBytes], ax
	adc	word [LoadedDataBytes+2], 0

	mov	ax, [WAV_BUFFER_2]
	call	AC97_LoadFromRWC
	xor	eax, eax
	mov	ax, [count]
	add	[LoadedDataBytes], eax

	movzx	eax, word [BDL_BUFFER]
	shl	eax, 4
	mov	dx, [NABMBAR]
	add	dx, PO_BDBAR_REG
	out	dx, eax

	call	delay1_4ms
	mov	al, 31
	call	setLastValidIndex
	call	SetPCMOutVolume

	mov	dx, [NABMBAR]
	add	dx, PO_CR_REG
	mov	al, RPBM
	out	dx, al
	retn

;-----------------------------------------------------------------------------
;-----------------------------------------------------------------------------

; 01/01/2025 (cgaplay.asm)
; 29/12/2024 (vgaplay3.s)
; 18/12/2024 (ac97play.s)
;
; 18/11/2024
; Ref: TRDOS 386 v2.0.9, audio.s, Erdogan Tan, 06/06/2024


	; 06/02/2025
audio_stop:
	cmp	byte [audio_hardware], 1
	ja	short ac97_stop
	jmp	sb16_stop

;-----------------------------------------------------------------------------

ac97_stop:
	; 18/11/2024
	mov	byte [stopped], 2

ac97_po_cmd@:
	xor	al, al ; 0
ac97_po_cmd:
	mov     dx, [NABMBAR]
        add     dx, PO_CR_REG	; PCM out control register
	out	dx, al
	retn

;-----------------------------------------------------------------------------
;-----------------------------------------------------------------------------

	; 06/02/2025
audio_pause:
	cmp	byte [audio_hardware], 1
	ja	short ac97_pause
	jmp	sb16_pause

;-----------------------------------------------------------------------------

ac97_pause:
	mov	byte [stopped], 1 ; paused
	;mov	al, 0
	;jmp	short ac97_po_cmd
	jmp	short ac97_po_cmd@

;-----------------------------------------------------------------------------
;-----------------------------------------------------------------------------

	; 06/02/2025
audio_play:
	cmp	byte [audio_hardware], 1
	ja	short ac97_play
	jmp	sb16_play

;-----------------------------------------------------------------------------

ac97_play: ; continue to play (after pause)
	mov	byte [stopped], 0
	mov	al, RPBM
	jmp	short ac97_po_cmd

;-----------------------------------------------------------------------------

PORTB		EQU 061h
REFRESH_STATUS	EQU 010h	; Refresh signal status

delay_100ms:
	; 11/11/2023
	; 29/05/2017
	; 24/03/2017 ('codec.asm')
	; wait 100 ms
	push	cx
	mov	cx, 400  ; 400*0.25ms
_delay_x_ms:
	call	delay1_4ms
        loop	_delay_x_ms
	pop	cx
	retn

delay1_4ms:
        push    ax
        push    cx
        mov     cx, 16			; close enough.
	in	al, PORTB
	and	al, REFRESH_STATUS
	mov	ah, al			; Start toggle state
	or	cx, cx
	jz	short _d4ms1
	inc	cx			; Throwaway first toggle
_d4ms1:
	in	al, PORTB		; Read system control port
	and	al, REFRESH_STATUS	; Refresh toggles 15.085 microseconds
	cmp	ah, al
	je	short _d4ms1		; Wait for state change

	mov	ah, al			; Update with new state
	dec	cx
	jnz	short _d4ms1

	; 30/05/2024
	clc

        pop     cx
        pop     ax
        retn

;-----------------------------------------------------------------------------

; returns AL = current index value
getCurrentIndex:
	; 08/11/2023
	;push	dx
	mov	dx, [NABMBAR]
	add	dx, PO_CIV_REG
	in	al, dx
	;pop	dx
uLVI2:	;	06/11/2023
	retn

;-----------------------------------------------------------------------------

updateLVI:
	; 06/11/2023
	mov	dx, [NABMBAR]
	add	dx, PO_CIV_REG
	; (Current Index Value and Last Valid Index value)
	in	ax, dx

	cmp	al, ah ; is current index = last index ?
	jne	short uLVI2

	; 08/11/2023
	call	getCurrentIndex
 
	test	byte [flags], ENDOFFILE
	;jnz	short uLVI1
	jz	short uLVI0  ; 08/11/2023

	; 08/11/2023
	push	ax
	mov	dx, [NABMBAR]
	add	dx, PO_SR_REG  ; PCM out status register
	in	ax, dx

	test	al, 3 ; bit 1 = Current Equals Last Valid (CELV)
		      ; (has been processed)
		      ; bit 0 = 1 -> DMA Controller Halted (DCH)
	pop	ax
	jz	short uLVI1
uLVI3:
	xor	ax, ax
	; zf = 1
	retn
uLVI0:
        ; not at the end of the file yet.
	dec	al
	and	al, 1Fh
uLVI1:
	;call	setLastValidIndex
;uLVI2:
	;retn

;-----------------------------------------------------------------------------

;input AL = index # to stop on
setLastValidIndex:
	; 08/11/2023
	;push	dx
	mov	dx, [NABMBAR]
	add	dx, PO_LVI_REG
        out     dx, al
	;pop	dx
	retn

;=============================================================================
;	Detect (& Enable) Audio Device
;=============================================================================

	; 06/02/2025

detect_audio_device:

	; check for SB16 at first
	call	DetectSB16
	jnc	short detected
	
	call	Get_CPU_Type
	jc	short not_detected
	
	call	DetectAC97
	jc	short not_detected

	inc	byte [audio_hardware] ; 2 = AC'97
detected:
	inc	byte [audio_hardware] ; 1 = SB16
	
not_detected:			      ; 0 = none
	retn

;=============================================================================
;	Detect AC'97 Hardware
;=============================================================================

	; 06/02/2025
	; 04/02/2025 - cgaplay.asm
	; 30/05/2024
DetectAC97:
DetectICH:
	; 22/11/2023
	; 19/11/2023
	; 01/11/2023 - TRDOS 386 Kernel v2.0.7

	; 19/11/2023
	mov	si, valid_ids	; address of Valid ICH (AC97) Device IDs
	mov	cx, valid_id_count
pfd_1:
	lodsd
	call	pciFindDevice
	jnc	short d_ac97_1
	loop	pfd_1

	;stc
	retn

d_ac97_1:
	; eax = BUS/DEV/FN
	;	00000000BBBBBBBBDDDDDFFF00000000
	; edx = DEV/VENDOR
	;	DDDDDDDDDDDDDDDDVVVVVVVVVVVVVVVV

	; playwav4.asm - 19/05/2024

	mov	[bus_dev_fn], eax
	mov	[dev_vendor], edx

	; get ICH base address regs for mixer and bus master

        mov     al, NAMBAR_REG
        call    pciRegRead16			; read PCI registers 10-11
        ;and    dx, IO_ADDR_MASK 		; mask off BIT0
	; 19/05/2024
	and	dl, 0FEh

        mov     [NAMBAR], dx			; save audio mixer base addr

	mov     al, NABMBAR_REG
        call    pciRegRead16
        ;and    dx, IO_ADDR_MASK
	; 19/05/2024
	and	dl, 0C0h

        mov     [NABMBAR], dx			; save bus master base addr

	mov	al, AC97_INT_LINE ; Interrupt line register (3Ch)
	call	pciRegRead8 ; 17/02/2017

	mov	[ac97_int_ln_reg], dl

	;clc

	retn

;-----------------------------------------------------------------------------

; 06/02/2025
; 04/02/2025 (cgaplay.asm)
; 29/12/2024 (vgaplay3.s)
; 18/12/2024 (ac97play.s)
; --------------------------------------------------------
; 27/05/2024 - (TRDOS 386 Kernel) audio.s
; --------------------------------------------------------

NOT_PCI32_PCI16	EQU 03FFFFFFFh ; NOT BIT31+BIT30 ; 19/03/2017
NOT_BIT31 EQU 7FFFFFFFh

pciFindDevice:
	; 19/11/2023
	; 03/04/2017 ('pci.asm', 20/03/2017)
	;
	; scan through PCI space looking for a device+vendor ID
	;
	; Entry: EAX=Device+Vendor ID
	;
	; Exit: EAX=PCI address if device found
	;	EDX=Device+Vendor ID
	;       CY clear if found, set if not found. EAX invalid if CY set.
	;
	; Destroys: ebx, edi ; 19/11/2023

        ; 19/11/2023
	mov	ebx, eax
	mov	edi, 80000000h
nextPCIdevice:
	mov 	eax, edi		; read PCI registers
	call	pciRegRead32
	; 19/11/2023
	cmp	edx, ebx
	je	short PCIScanExit	; found
	; 19/11/2023
	cmp	edi, 80FFF800h
	jnb	short pfd_nf		; not found
	add	edi, 100h
	jmp	short nextPCIdevice
pfd_nf:
	stc
	retn
PCIScanExit:
	;pushf
	mov	eax, NOT_BIT31 	; 19/03/2017
	and	eax, edi	; return only bus/dev/fn #
	retn

; --------------------------------------------------------

pciRegRead:
	; 30/05/2024
	; 03/04/2017 ('pci.asm', 20/03/2017)
	;
	; 8/16/32bit PCI reader
	;
	; Entry: EAX=PCI Bus/Device/fn/register number
	;           BIT30 set if 32 bit access requested
	;           BIT29 set if 16 bit access requested
	;           otherwise defaults to 8 bit read
	;
	; Exit:  DL,DX,EDX register data depending on requested read size
	;
	; Note1: this routine is meant to be called via pciRegRead8,
	;	 pciRegread16 or pciRegRead32, listed below.
	;
	; Note2: don't attempt to read 32 bits of data from a non dword
	;	 aligned reg number. Likewise, don't do 16 bit reads from
	;	 non word aligned reg #
	
	push	ebx
	push	cx
        mov     ebx, eax		; save eax, dh
        mov     cl, dh

        and     eax, NOT_PCI32_PCI16	; clear out data size request
        or      eax, BIT31		; make a PCI access request
	; 01/01/2025 (NASM)
        and     al, ~3 ; NOT 3		; force index to be dword

        mov     dx, PCI_INDEX_PORT
	out	dx, eax			; write PCI selector
		
        mov     dx, PCI_DATA_PORT
        mov     al, bl
        and     al, 3			; figure out which port to
        add     dl, al			; read to

	test    ebx, PCI32+PCI16
        jnz     short _pregr0

	in	al, dx			; return 8 bits of data

	mov	dl, al
	mov     dh, cl			; restore dh for 8 bit read
	jmp	short _pregr2
_pregr0:	
	test    ebx, PCI32
        jnz	short _pregr1

	in	ax, dx

	mov     dx, ax			; return 16 bits of data
	jmp	short _pregr2
_pregr1:
	in	eax, dx			; return 32 bits of data

	mov	edx, eax
_pregr2:
	mov     eax, ebx		; restore eax
        and     eax, NOT_PCI32_PCI16	; clear out data size request
	pop	cx
	pop	ebx
	retn

pciRegRead8:
        and     eax, NOT_PCI32_PCI16	; set up 8 bit read size
        jmp     short pciRegRead	; call generic PCI access

pciRegRead16:
        and     eax, NOT_PCI32_PCI16	; set up 16 bit read size
        or      eax, PCI16		; call generic PCI access
        jmp     short pciRegRead

pciRegRead32:
        and     eax, NOT_PCI32_PCI16	; set up 32 bit read size
        or      eax, PCI32		; call generic PCI access
        jmp     pciRegRead

; --------------------------------------------------------

pciRegWrite:
	; 30/05/2024
	; 03/04/2017 ('pci.asm', 29/11/2016)
	;
	; 8/16/32bit PCI writer
	;
	; Entry: EAX=PCI Bus/Device/fn/register number
	;           BIT31 set if 32 bit access requested
	;           BIT30 set if 16 bit access requested
	;           otherwise defaults to 8bit read
	;        DL/DX/EDX data to write depending on size
	;
	; Note1: this routine is meant to be called via pciRegWrite8,
	;	 pciRegWrite16 or pciRegWrite32 as detailed below.
	;
	; Note2: don't attempt to write 32bits of data from a non dword
	;	 aligned reg number. Likewise, don't do 16 bit writes from
	;	 non word aligned reg #

	push	ebx
	push	ecx
        mov     ebx, eax		; save eax, edx
        mov     ecx, edx
	and     eax, NOT_PCI32_PCI16	; clear out data size request
        or      eax, BIT31		; make a PCI access request
	; 01/01/2025 (NASM)
        and     al, ~3 ; NOT 3		; force index to be dword

        mov     dx, PCI_INDEX_PORT
	out	dx, eax			; write PCI selector
		
        mov     dx, PCI_DATA_PORT
        mov     al, bl
        and     al, 3			; figure out which port to
        add     dl, al			; write to

	test    ebx, PCI32+PCI16
        jnz     short _pregw0
	
	mov	al, cl 			; put data into al
	out	dx, al
	
	jmp	short _pregw2
_pregw0:
	test    ebx, PCI32
        jnz     short _pregw1
	
	mov	ax, cx			; put data into ax
	out	dx, ax

	jmp	short _pregw2
_pregw1:
	mov	eax, ecx		; put data into eax
	out	dx, eax
_pregw2:
        mov     eax, ebx		; restore eax
        and     eax, NOT_PCI32_PCI16	; clear out data size request
        mov     edx, ecx		; restore dx
	pop	ecx
	pop	ebx
	retn

pciRegWrite8:
        and     eax, NOT_PCI32_PCI16	; set up 8 bit write size
        jmp	short pciRegWrite	; call generic PCI access

pciRegWrite16:
        and     eax, NOT_PCI32_PCI16	; set up 16 bit write size
        or      eax, PCI16		; call generic PCI access
        jmp	short pciRegWrite

pciRegWrite32:
        and     eax, NOT_PCI32_PCI16	; set up 32 bit write size
        or      eax, PCI32		; call generic PCI access
        jmp	pciRegWrite

; -------------------------------------------------------------
; ac97.inc (11/11/2023)
; -------------------------------------------------------------

; 06/02/2025
; 04/02/2025 - cgaplay.asm

; special characters
LF      EQU 10
CR      EQU 13

; PCI stuff

BIT0  EQU 1
BIT1  EQU 2
BIT2  EQU 4
BIT8  EQU 100h
BIT9  EQU 200h
BIT28 EQU 10000000h
BIT30 EQU 40000000h
BIT31 EQU 80000000h

BUP		equ	BIT30		; Buffer Underrun Policy.
					; if this buffer is the last buffer
					; in a playback, fill the remaining
					; samples with 0 (silence) or not.
					; It's a good idea to set this to 1
					; for the last buffer in playback,
					; otherwise you're likely to get a lot
					; of noise at the end of the sound.

RR		equ	BIT1		; reset registers. Nukes all regs
                                        ; except bits 4:2 of this register.
                                        ; Only set this bit if BIT 0 is 0
RPBM		equ	BIT0		; Run/Pause
					; set this bit to start the codec!
IO_ENA		EQU	BIT0		; i/o decode enable
BM_ENA		EQU	BIT2		; bus master enable

PCI_INDEX_PORT  EQU     0CF8h
PCI_DATA_PORT   EQU     0CFCh
PCI32           EQU     BIT31           ; bitflag to signal 32bit access
PCI16           EQU     BIT30           ; bitflag for 16bit access

AC97_INT_LINE	equ	3Ch		; AC97 Interrupt Line register offset

; Intel ICH2 equates. It is assumed that ICH0 and plain ole ICH are compatible.

INTEL_VID       equ     8086h           ; Intel's PCI vendor ID
; 03/11/2023 - Erdogan Tan (Ref: MenuetOS AC97 WAV Player source code, 2004)
SIS_VID		equ	1039h
NVIDIA_VID	equ	10DEh	 ; Ref: MPXPLAY/SBEMU/KOLIBRIOS AC97 source c.
AMD_VID		equ	1022h

ICH_DID         equ     2415h           ; ICH device ID
ICH0_DID        equ     2425h           ; ICH0
ICH2_DID        equ     2445h           ; ICH2 I think there are more ICHes.
                                        ; they all should be compatible.

; 17/02/2017 (Erdogan Tan, ref: ALSA Device IDs, ALSA project)
ICH3_DID	equ     2485h           ; ICH3
ICH4_DID        equ     24C5h           ; ICH4
ICH5_DID	equ     24D5h           ; ICH5
ICH6_DID	equ     266Eh           ; ICH6
ESB6300_DID	equ     25A6h           ; 6300ESB
ESB631X_DID	equ     2698h           ; 631XESB
ICH7_DID	equ	27DEh		; ICH7
; 03/11/2023 - Erdogan Tan (Ref: MenuetOS AC97 WAV Player source code, 2004)
MX82440_DID	equ	7195h
SI7012_DID	equ	7012h
NFORCE_DID	equ	01B1h
NFORCE2_DID	equ	006Ah
AMD8111_DID	equ	746Dh
AMD768_DID	equ	7445h
; 03/11/2023 - Erdogan Tan - Ref: MPXPLAY/SBEMU/KOLIBRIOS AC97 source code
CK804_DID	equ	0059h
MCP04_DID	equ	003Ah
CK8_DID		equ	008Ah
NFORCE3_DID	equ	00DAh
CK8S_DID	equ	00EAh

NAMBAR_REG	equ	10h		; native audio mixer BAR
NABMBAR_REG	equ	14h		; native audio bus mastering BAR

CODEC_MASTER_VOL_REG	equ	02h	; master volume
CODEC_MASTER_TONE_REG	equ	08h	; master tone (R+L)
CODEC_PCM_OUT_REG 	equ	18h     ; PCM output volume
CODEC_EXT_AUDIO_REG	equ	28h	; extended audio
CODEC_EXT_AUDIO_CTRL_REG equ	2Ah	; extended audio control
CODEC_PCM_FRONT_DACRATE_REG equ	2Ch	; PCM out sample rate

; ICH supports 3 different types of register sets for three types of things
; it can do, thus:
;
; PCM in (for recording) aka PI
; PCM out (for playback) aka PO
; MIC in (for recording) aka MC

PI_BDBAR_REG	equ	0		; PCM in buffer descriptor BAR
PO_BDBAR_REG	equ	10h		; PCM out buffer descriptor BAR

GLOB_CNT_REG	equ	2Ch		; Global control register
GLOB_STS_REG 	equ	30h		; Global Status register (RO)

PI_CR_REG 	equ	0Bh		; PCM in Control Register
PO_CR_REG	equ	1Bh		; PCM out Control Register
MC_CR_REG	equ	2Bh		; MIC in Control Register

PCI_CMD_REG	EQU	04h		; reg 04h, command register

CTRL_ST_CREADY		equ	BIT8+BIT9+BIT28 ; Primary Codec Ready
CODEC_REG_POWERDOWN	equ	26h

PO_CIV_REG	equ	14h		; PCM out current Index value (RO)
PO_LVI_REG	equ	15h		; PCM out Last Valid Index
PO_SR_REG	equ	16h		; PCM out Status register

BDL_SIZE	equ	32*8		; Buffer Descriptor List size

; 07/02/2025
PO_PICB_REG	equ 18h	; PCM Out Position In Current Buffer Register

; -------------------------------------------------------------

; 06/05/2025

; 22/12/2024
align 4

; 29/05/2024 (TRDOS 386)
; 17/02/2017
; Valid ICH device IDs

valid_ids:
	;dd (ICH_DID shl 16) + INTEL_VID	; 8086h:2415h
	dd (ICH_DID << 16) + INTEL_VID		; 8086h:2415h
	dd (ICH0_DID << 16) + INTEL_VID		; 8086h:2425h
	dd (ICH2_DID << 16) + INTEL_VID		; 8086h:2445h
	dd (ICH3_DID << 16) + INTEL_VID		; 8086h:2485h
	dd (ICH4_DID << 16) + INTEL_VID		; 8086h:24C5h
	dd (ICH5_DID << 16) + INTEL_VID		; 8086h:24D5h
	dd (ICH6_DID << 16) + INTEL_VID		; 8086h:266Eh
	dd (ESB6300_DID << 16) + INTEL_VID	; 8086h:25A6h
	dd (ESB631X_DID << 16) + INTEL_VID	; 8086h:2698h
	dd (ICH7_DID << 16) + INTEL_VID		; 8086h:27DEh
	; 03/11/2023 - Erdogan Tan
	dd (MX82440_DID << 16) + INTEL_VID	; 8086h:7195h
	dd (SI7012_DID << 16)  + SIS_VID	; 1039h:7012h
	dd (NFORCE_DID << 16)  + NVIDIA_VID	; 10DEh:01B1h
	dd (NFORCE2_DID << 16) + NVIDIA_VID	; 10DEh:006Ah
	dd (AMD8111_DID << 16) + AMD_VID	; 1022h:746Dh
	dd (AMD768_DID << 16)  + AMD_VID	; 1022h:7445h
	dd (CK804_DID << 16) + NVIDIA_VID	; 10DEh:0059h
	dd (MCP04_DID << 16) + NVIDIA_VID	; 10DEh:003Ah
	dd (CK8_DID << 16) + NVIDIA_VID		; 1022h:008Ah
	dd (NFORCE3_DID << 16) + NVIDIA_VID	; 10DEh:00DAh
	dd (CK8S_DID << 16) + NVIDIA_VID	; 10DEh:00EAh

valid_id_count equ (($ - valid_ids)>>2)	; 05/11/2023

	dd 0

;=============================================================================
;	Detect Sound Blaster 16 sound card (or compatible hardware)
;=============================================================================

	; 06/02/2025
	; 04/02/2025 - cgaplay2.asm
	; 24/11/2024
	; Ref: TRDOS 386 Kernel v2.0.9 audio.s (06/06/2024)
	;      DetectSB procedure (06/08/2022, v2.0.5)
DetectSB16:
	; 06/08/2022 - TRDOS 386 v2.0.5
	; 24/04/2017
ScanPort:
	mov	bx, 0210h	; start scanning ports
				; 210h, 220h, .. 260h
ResetDSP:       
	; 26/11/2024
	mov	dx, bx		; try to reset the DSP.
	add	dl, 06h

	mov	al, 1
	out	dx, al

	in	al, dx
	in	al, dx
	in	al, dx
	in	al, dx

	xor     al, al
	out	dx, al

	;add	dx, 08h
	add	dl, 08h
	mov	cx, 100
WaitID:
	in	al, dx
	or      al, al
	js      short GetID
	loop    WaitID
	jmp     short NextPort
GetID:          
	;sub	dx, 04h
	sub	dl, 04h
	in	al, dx
	cmp     al, 0AAh
	je      short Found
	;add	dx, 04h
	add	dl, 04h
	loop    WaitID
NextPort:
	;add	bx, 10h		; if not response,
	add	bl, 10h
	;cmp	bx, 260h	; try the next port.
	cmp	bl, 60h
	jbe     short ResetDSP
	stc
	retn
Found:
	mov     [audio_io_base], bx ; SB Port Address Found!
ScanIRQ:
SetIrqs:
	sub 	al, al ; 0
	mov 	[IRQnum], al ; reset
	; 27/11/2024
	;mov	[audio_intr], al

	; 25/11/2024
	; save IRQ status
	in      al, 21h		; save the IMR.
	mov	[IRQstatus], al

	; ah > 0 -> set IRQ vector
	; al = IRQ number
	mov	ax, 105h ; IRQ 5
	; 26/11/2024
	mov	dx, IRQ5_service
	call	set_hardware_int_vector
	mov	ax, 107h ; IRQ 7
	; 26/11/2024
	mov	dx, IRQ7_service
	call	set_hardware_int_vector

	mov     dx, [audio_io_base] ; tells to the SB to
	;add	dx, 0Ch		    ; generate a IRQ!
	add	dl, 0Ch
WaitSb:
	in	al, dx
	or      al, al
	js      short WaitSb
	mov     al, 0F2h
	out	dx, al
	; 24/11/2024
	xor     cx, cx	; wait until IRQ level
WaitIRQ: 
	mov	al, [IRQnum]
	cmp     al, 0 ; is changed or timeout.
	ja	short IrqOk
	dec	cx
	jnz	short WaitIRQ
	jmp	short RestoreIrqs
IrqOk:
	;;;
	; 27/11/2024
	mov	[audio_intr], al
	mov 	dx, [audio_io_base]
	;add	dx, 0Eh
	add	dl, 0Eh ; 8bit DMA-mode int ack
	in	al, dx	; SB acknowledge.
	;
	; 10/02/2025
	; 16bit DMA mode intr ack is
	; not necessary for initial IRQ scan
	;
	;inc	dx ; 0Fh ; 16bit DMA-mode int ack
	;in	al, dx	; SB 16 acknowledge.
	;
	;;;
	mov	al, 20h
	out	20h, al	; Hardware acknowledge.
RestoreIrqs:
	; ah = 0 -> reset IRQ vector
	; al = IRQ number
	mov	ax, 5 ; IRQ 5
	call	set_hardware_int_vector
	mov	ax, 7 ; IRQ 7
	call	set_hardware_int_vector

	cmp     byte [IRQnum], 1 ; IRQ level was changed?
	
	retn

;-----------------------------------------------------------------------------

	; 06/02/2025
	; 24/11/2024
set_hardware_int_vector:
	or	ah, ah
	jnz	short shintv_1 ; set user's audio interrupt handler

rhintv_1:		
	; reset the interrupt vector to the old interrupt handler
	push	ds
	cmp	al, 5
	jne	short rhintv_2

	; 25/11/2024
	; restore IRQ 5 status
	mov	ah, [IRQstatus]
	in	al, 21h
	and	ah, 00100000b ; 20h
	or	al, ah
	out     21h, al

	mov	dx, [old_irq5v_o]
	mov	ds, [old_irq5v_s]
shintv_3:
	mov	al, 0Dh
	mov	ah, 25h
	int	21h
	pop	ds
	retn

rhintv_2:
	; 25/11/2024
	; restore IRQ 7 status
	mov	ah, [IRQstatus]
	in	al, 21h
	and	ah, 10000000b ; 80h
	or	al, ah
	out     21h, al

	mov	dx, [old_irq7v_o]
	mov	ds, [old_irq7v_s]
shintv_4:
	mov	al, 0Fh
	mov	ah, 25h
	int	21h
	pop	ds
	retn

shintv_1:
	push	es

	cmp	al, 5
	jne	short shintv_2

	; INT 0Dh = IRQ 5 (default) interrupt number

	; 25/11/2024
	; enable IRQ 5
	; 26/11/2024
	in	al, 21h
	and	al, 11011111b
	out     21h, al

	mov	al, 0Fh
	mov	ah, 35h	; Get Interrupt Vector 
	int	21h
	mov	[old_irq5v_s], es
	mov	[old_irq5v_o], bx
	pop	es
	push	ds
	; 27/11/2024
	;mov	dx, IRQ5_service
	jmp	short shintv_3

shintv_2:	
	; al = 7
	; INT 0Fh = IRQ 7 (default) interrupt number

	; 25/11/2024
	; enable IRQ 7
	; 26/11/2024
	in	al, 21h
	and	al, 01111111b
	out     21h, al
	
	mov	al, 0Fh
	mov	ah, 35h	; Get Interrupt Vector 
	int	21h
	mov	[old_irq7v_s], es
	mov	[old_irq7v_o], bx
	pop	es
	push	ds
	; 27/11/2024
	;mov	dx, IRQ7_service
	jmp	short shintv_4

IRQ5_service:
	mov	byte [cs:IRQnum], 5
	iret

IRQ7_service:
	mov	byte [cs:IRQnum], 7
	iret

	; 27/11/2024
IRQ_service:
	push	ds
	push	dx
	push	ax
	;
	push	cs
	pop	ds
	mov	byte [IRQnum], 5
	mov     dx, [audio_io_base]
	;add	dx, 0Eh
	add	dl, 0Eh ; 8bit DMA-mode int ack
	cmp	byte [WAVE_BitsPerSample], 8
	jna	short irq_ack_@
	;inc	dl ; 0Fh ; 16bit DMA-mode int ack
	; 10/02/2025
	inc	dx
irq_ack_@:
	in	al, dx	; SB acknowledge.
	;
	mov	al, 20h
	out	20h, al	; Hardware acknowledge
	;
	pop	ax
	pop	dx
	pop	ds
	iret

;-----------------------------------------------------------------------------
; get CPU type - AC'97 audio system will not be checked if CPU is not 80386+
;-----------------------------------------------------------------------------
; Ref: ibmdos7.s - 10/07/2024 (Retro DOS v5.0, PCDOS 7.1 kernel)

	; 07/02/2025
	; 06/02/2025
Get_CPU_Type:
	pushf
	xor	ax, ax			; 0000 into AX
	push	ax			; put it on the stack...
	popf				; ...then shove it into the flags
	pushf				; get it back out of the flags...
	pop	ax			; ...and into ax
	and	ax, 0F000h		; mask off high four bits
	cmp	ax, 0F000h		; was it all 1's?
	je	short cpu_8086		; yes; it's an 8086 or 8088

	mov	ax, 0F000h		; now try to set the high four bits..
	push	ax
	popf
	pushf
	pop	ax			; ...and see what happens
	and	ax, 0F000h		; any high bits set ?
	jz	short cpu_286		; no, it's an 80286
cpu_386:				; yes, it's an 80386
	popf
	clc
	retn
cpu_8086:
cpu_286:
	popf
	stc
	retn

;-----------------------------------------------------------------------------
; settextmode - restore the VGA 80x25x16 text mode
;-----------------------------------------------------------------------------
	
	; 07/02/2025
settextmode:
	mov	ax, 0003h
	int	10h
	retn
	
;=============================================================================
; drawscopes - draw wave/voice sample scopes
;=============================================================================
	
	; 07/02/2025
drawscopes:
	call	get_current_sound_data
	mov	si, g_buffer

	xor     cx, cx
	xor     dx, dx
	xor	di, di
drawscope0:
	lodsw
	xor	ah, 80h
	xor	bh, bh
	mov	bl, ah	; Left Channel
	shl	bx, 1
	mov	ax, [RowOfs+bx]
	mov	[NewScope_L+di], ax
	xor	bh, bh
	lodsw
	xor	ah, 80h
	mov	bl, ah	; Right Channel
	shl	bx, 1
	mov	ax, [RowOfs+bx]
	mov	[NewScope_R+di], ax
	add	di, 2
	inc	cl
	jnz	short drawscope0

	mov	dx, 3C4h
	mov	ax, 0802h
	out	dx, ax

	;mov	dx, 3CEh
	mov	dl, 0CEh
	mov	al, 08h
	out	dx, al

	inc	dx

	xor	si, si
	push	es  ; ***
	mov	bx, 0A000h
	mov	es, bx
	mov	bx, 0645h
	; 0A0645h
drawscopel4:
	mov     al, 80h
drawscopel2:
	push	ax ; **
	push	dx ; *
	out	dx, al

	;mov	cx, 32
	mov	cl, 32
	mov	ax, 0FF00h
drawscopel3:
        mov	di, [OldScope_L+si]
	mov	dx, [NewScope_L+si]
        cmp	di, dx
        je	short drawscopef3
	add	di, bx
	mov	[es:di], al ; L
        mov     di, dx
	add	di, bx
	mov	[es:di], ah ; L
        mov     [OldScope_L+si], dx
drawscopef3:
	mov	di, [OldScope_R+si]
	mov	dx, [NewScope_R+si]
	cmp	di, dx
	je	short drawscopef4
	add	di, bx
	mov	[es:di+38], al ; R
	mov     di, dx
	add	di, bx
	mov	[es:di+38], ah ; R
	mov     [OldScope_R+si], dx
drawscopef4:
	add	si, 2*8
	inc	bx
	loop    drawscopel3

        pop     dx ; *
        pop     ax ; **
	sub	si, 2*256-2
	sub	bx, 32
        shr     al, 1
        jnz	short drawscopel2
	; 07/02/2025
	clc
	pop	es ; ***
        retn

;=============================================================================
; Get Current Sound Data
;=============================================================================
; Reference: TRDOS 386 v2.0.9 Kernel - audio.s file (28/01/2025)

	; 08/02/2025 (*)
	; !!! 18.2 block/second buffer sizing for proper wave scopes !!!
	; (wave graphics synchronization) 

	; 07/02/2025
get_current_sound_data:
	; get current sound (PCM out) data for graphics

	mov	di, g_buffer

	cmp	byte [audio_hardware], 1
	ja	short ac97_current_sound_data

;-----------------------------------------------------------------------------
	
	; 08/02/2025 (*)		
sb16_current_sound_data:
	mov	cx, [g_samples]
	
	cmp	byte [WAVE_BitsPerSample], 16
	jne	short sb16_gcd_1 ; 8 bit DMA channel
	in	al, 0C6h ; DMA channel 5 count register
	mov	ah, al
	in	al, 0C6h
	xchg	ah, al
	shl	ax, 1 ; word count -> byte count
	jmp	short sb16_gcd_2
sb16_gcd_1:
	in	al, 03h ; DMA channel 1 count register
	mov	ah, al
	in	al, 03h
	xchg	ah, al

        ; 27/12/2026 - Google AI
sb16_gcd_2:
	; AX = remaining DMA bytes (0 .. 2*buffersize)
	mov	bx, [buffersize]
	shl	bx, 1			; BX = total DMA buffer bytes (24576)
	sub	bx, ax			; BX = current playback byte offset in dma_buffer
	jnc	short .pos_ok
	xor	bx, bx
.pos_ok:
	mov	dx, [buffersize]
	shl	dx, 1
	sub	dx, cx			; Max safe offset = total_dma - g_samples
	cmp	bx, dx
	jbe	short .off_ok
	mov	bx, dx
.off_ok:
	and	bx, ~3			; Align to 4-byte sample boundary
	lea	si, [dma_buffer + bx]
	jmp	word [sound_data_copy]

;-----------------------------------------------------------------------------

	; 10/02/2025
	; 09/02/2025
	; 08/02/2025 (*)
	; 08/02/2025
	; 07/02/2025
ac97_current_sound_data:
	;mov	cx, 1024 ; always 16bit stereo
	; 08/02/2025
	mov	cx, 512

	mov	dx, PO_CIV_REG ; Position In Current Buff Reg
	add	dx, [NABMBAR]
	in	al, dx	; current index value
	mov	bx, [WAV_BUFFER_1]
	test	al, 1
	jz	short ac97_gcd_1
	mov	bx, [WAV_BUFFER_2]
ac97_gcd_1:
	; 10/02/2025
	;mov	dx, PO_PICB_REG ; Position In Current Buff Reg
	;add	dx, [NABMBAR]
	;in	ax, dx	; remain words
	; 08/02/2025
	;shl	ax, 1	; remain bytes
ac97_gcd_2:
	;cmp	ax, cx
	;jnb	short ac97_gcd_3
	;; remain count < graphics bytes
	;mov	ax, cx ; fix remain count to data size
	; 09/02/2025
	; 08/02/2025 (*)
	xor	si, si ; 1st half
ac97_gcd_3:
	push	ds

	; 08/02/2025
	;mov	si, [buffersize] ; 16 bit sample count
	;sub	si, ax
	;shl	si, 1 ; byte offset

	; 09/02/2025
	; si = 0, start of the wave/pcm data (dma) buffer
	; (buffer size is adjusted for playing in 1/18.2 second) 

	mov	ds, bx

	; ds:si = dma buffer offset
	; cx = load (source) count
	; es:di = g_buffer

	; AC97 dma buffer contains 16bit stereo samples (only)
	; copy samples to g_buffer

	;shr	cx, 1
	rep	movsw
	
	pop	ds
	retn

;-----------------------------------------------------------------------------

	; 07/02/2025
sdc_16bit_stereo:
	; si = dma buffer offset
	; cx = load (source) count = 1024
	; di = g_buffer
	shr	cx, 1
	rep	movsw
	retn

;-----------------------------------------------------------------------------

	; 07/02/2025
sdc_16bit_mono:
	; si = dma buffer offset
	; cx = load (source) count = 512
	; di = g_buffer
	shr	cx, 1
sdc_16bm_loop:
	lodsw
	stosw
	stosw
	loop	sdc_16bm_loop
	retn

;-----------------------------------------------------------------------------

	; 07/02/2025
sdc_8bit_stereo:
	; si = dma buffer offset
	; cx = load (source) count = 512
	; di = g_buffer

	; convert to 16 bit sample
sdc_8bs_loop:
	lodsb
	sub	al, 80h ; middle = 0, min = -128, max = 127
	shl	ax, 8
	stosw
	loop	sdc_8bs_loop
	retn

;-----------------------------------------------------------------------------

	; 07/02/2025
sdc_8bit_mono:
	; si = dma buffer offset
	; cx = load (source) count = 256
	; di = g_buffer

	; convert to 16 bit sample
sdc_8bm_loop:
	lodsb
	sub	al, 80h ; middle = 0, min = -128, max = 127
	shl	ax, 8
	stosw	; L
	; convert to stereo
	stosw	; R
	loop	sdc_8bm_loop
	retn

;-----------------------------------------------------------------------------
; Memory Allocation
;-----------------------------------------------------------------------------

	; 07/02/2025
	; Release memory not used
setFree:
	mov	bx, 65536/16	; 4K paragraphs ; 17/02/2017 (Erdogan Tan)

	mov	ah, 4Ah		; pass new length to DOS
	int	21h

	retn			; back to caller 
				; new size (allocated memory) = 64KB

;-----------------------------------------------------------------------------

	; 08/02/2025
	; bx = number of paragraphs

	; 07/02/2025
memAlloc:
	; input: AX = # of paragraphs required
	; output: AX = segment of block to use

	; 08/02/2025
	;mov	bx, ax
	mov	ah, 48h
	int	21h
	retn

;-----------------------------------------------------------------------------
; Print/Display Text
;-----------------------------------------------------------------------------

	; 07/02/2025
	; 04/02/2025 - cgaplay.asm
	; 01/01/2025 
	; 21/12/2024
	; 14/11/2024
PrintString:
	mov	ah, 0Eh
	mov	bx, 0Fh ; char attribute & color (white)
p_msg:
	; ah = 0Eh
	; bh = 0
	; bl = color
	; ds:si = msg address
p_next_chr:
	lodsb
	or	al, al
	jz	short p_retn ; retn
	int	10h
	jmp	short p_next_chr
p_retn:
	retn

;-----------------------------------------------------------------------------

;=============================================================================
;	Load IFF/ILBM files for VGA 640x480x16 graphics mode
;=============================================================================

; EX1B.ASM (21/6/1994, Carlos Hasan; MSDOS, 'RUNME.EXE', 'TNYPL211')

; 21/10/2017 (TRDOS 386, 'tmodplay.s', Erdogan Tan, NASM syntax)

;-----------------------------------------------------------------------------
; EQUATES AND STRUCTURES
;-----------------------------------------------------------------------------

ID_FORM equ 4D524F46h		; IFF/ILBM chunk IDs
ID_ILBM equ 4D424C49h
ID_BMHD equ 44484D42h
ID_CMAP equ 50414D43h
ID_BODY equ 59444F42h

struc Form			; IFF/ILBM header file format
  .ID:		resd 1
  .Length:	resd 1
  .Type:	resd 1
  .size:
endstruc

struc Chunk			; IFF/ILBM header chunk format
  .ID:		resd 1
  .Length:	resd 1
  .size:
endstruc

struc BMHD			; IFF/ILBM BMHD chunk format
  .Width: 	resw 1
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

struc CMAP			; IFF/ILBM CMAP chunk format
  .Colors:	resb 768
  .size:
endstruc

;------------------------------------------------------------------------------
; bswap - macro to reverse the byte order of a 32-bit register, converting
;         a value in little/big endian form to big/little endian form.
;------------------------------------------------------------------------------

;%macro	bswap   1
;       xchg    al, ah
;       rol     eax, 16
;       xchg    al, ah
;%endmacro

;------------------------------------------------------------------------------
; putlbm - draw the IFF/ILBM picture on VGA 640x480x16 graphics mode
; In:
;  ESI = IFF/ILBM image file address
;------------------------------------------------------------------------------

	; 07/02/2025
putlbm:
	; 06/02/2025
	mov	si, LOGO_ADDRESS
	
	;pushad

; check if this is a valid IFF/ILBM Deluxe Paint file

;	cmp	dword [si+Form.ID], ID_FORM
;	jne	short putlbmd0
;	cmp	dword [si+Form.Type], ID_ILBM
;	jne	short putlbmd0

; get the IFF/ILBM file length in bytes

	;mov	eax, [esi+Form.Length]
        ;bswap	eax
	;mov	ecx, eax

	mov	cx, [si+Form.Length+2]
	xchg	cl, ch

; decrease the file length and updates the file pointer

	;sub	ecx, 4
	sub	cx, 4	

	add	si, Form.size

; IFF/ILBM main parser body loop

putlbml0:
	;test	ecx, ecx
	test	cx, cx
        jle	short putlbmd1

; get the next chunk ID and length in bytes

	;mov	ebx, [si+Chunk.ID]
	;mov	eax, [si+Chunk.Length]
	;bswap	eax
	;xchg	ebx, eax
	mov	ax, [si+Chunk.ID]
	mov	bx, [si+Chunk.Length+2]
	xchg	bh, bl	

        add     si, Chunk.size

; word align the chunk length and decrease the file length counter

	;inc	ebx
	inc	bx
	and	bl, 0FEh ; ~1
	;sub	ecx, Chunk.size
	sub	cx, Chunk.size
        
	;sub	ecx, ebx
	sub	cx, bx

; check for the BMHD/CMAP/BODY chunk headers

	;cmp	eax, ID_BMHD
	cmp	ax, 'BM'
	je	short putlbmf0
	;cmp	eax, ID_CMAP
	cmp	ax, 'CM'
	je	short putlbmf1
	;cmp	eax, ID_BODY
	cmp	ax, 'BO'
        je      short putlbmf2

; advance to the next IFF/ILBM chunk structure

putlbmc0:
	;add	esi, ebx
	add	si, bx
	jmp     short putlbml0

putlbmd0:
	stc
	;popad
	retn

; process the BMHD bitmap header chunk

putlbmf0:
	cmp	byte [si+BMHD.Planes], 4
	jne	short putlbmd0
	cmp	byte [si+BMHD.Compression], 1
	jne	short putlbmd0
	cmp	byte [si+BMHD.Pad], 0
	jne	short putlbmd0
	;movzx	eax, word [esi+BMHD.Width]
	mov	ax, [si+BMHD.Width]
	xchg	al, ah
	;add	eax, 7
	;shr	eax, 3
	add	ax, 7
	shr	ax, 3
	;mov	[picture.width], eax
	mov	[picture.width], ax
	;movzx	eax, word [esi+BMHD.Height]
	mov	ax, [si+BMHD.Height]
	xchg	al, ah
	;mov	[picture.height], eax
	mov	[picture.height], ax
	jmp	short putlbmc0

putlbmd1:
	clc
	;popad
	retn

; process the CMAP colormap chunk

putlbmf1:
	mov	dx, 3C8h
	xor	al, al
	out	dx, al

	inc	dx
putlbml1:
	mov	al, [si]
	shr	al, 2
	out	dx, al

	inc	si
	dec	bx
	jg	short putlbml1
	jmp	putlbml0

; process the BODY bitmap body chunk

putlbmf2:
	;pushad
	pusha
        ;mov	edi, 0A0000h
        ;cld
	push	es
	mov	di, 0A000h
	mov	es, di
	xor	di, di
	mov	dx, 3CEh
	mov	ax, 0FF08h
	out	dx, ax
	;mov	dx, 3C4h
	mov	dl, 0C4h
	mov     al, 02h
        out	dx, al
	inc	dx
	;mov	ecx, [picture.height]
	mov	cx, [picture.height]
putlbml2:
	;push	ecx
	push	cx
	mov	al, 11h
putlbml3:
	;push	eax
	;push	edi
	push	ax
	push	di
        out	dx, al
	;mov	ebx, [picture.width]
	mov	bx, [picture.width]
putlbml4:
        lodsb
	xor	ch, ch
        test	al, al
        jl	short putlbmf3
	;movzx	ecx, al
	mov	cl, al 
	;inc	ecx
	inc	cx
	;sub	ebx, ecx
	sub	bx, cx
	rep	movsb
	jmp	short putlbmc4
putlbmf3:
	neg	al
	;movzx	ecx, al
	mov	cl, al ; ch = 0
	;inc	ecx
	;sub	ebx, ecx
	inc	cx
	sub	bx, cx
	lodsb
	rep	stosb
putlbmc4:
	;test	ebx, ebx
	test	bx, bx
	jg	short putlbml4
	;pop	edi
	;pop	eax
	pop	di
	pop	ax
	add	al, al
	jnc	short putlbml3
	;add	edi, 80
	add	di, 80
	;pop	ecx
	pop	cx
	loop	putlbml2
	pop	es
	;popad
	popa
        jmp	putlbmc0

;------------------------------------------------------------------------------
;------------------------------------------------------------------------------

align 2

; 22/10/2017
LOGO_ADDRESS:
; 27/10/2017
incbin "TINYPLAY.LBM"

;=============================================================================
;		preinitialized data
;=============================================================================
	
		db 0
FileHandle:	dd -1
		db 0


Credits:	db 'RWC Player v0.2 (Mode 12h Stereo Scope) for Retro DOS',10,13
		db 'by Erdogan Tan & Google AI.',10,13
		db '[Modified from twavplay.asm - December 2026.]',10,13,0
                db '27/12/2026'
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

		; 08/02/2025
sb16_init_err_msg:
		db 10,13
		db 'Sound Blaster 16 initialization error !',10,13,0
ac97_init_err_msg:
		db 10,13
		db 'AC97 hardware initialization error !',10,13,0
		
;init_err_msg:	;db 10,13
		;db 'Audio system initialization error !',10,13,0

msg_no_vra:	db 10,13
		db "No VRA support ! Only 48 kHZ sample rate supported !"
		db 10,13,0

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
		db "(Interpolated sample rate playing method)"
		db 0Dh, 0Ah, 0

msgSB16Info:	db 0Dh, 0Ah
		db " Audio Hardware: Sound Blaster 16", 0Dh, 0Ah
		db "      Base Port: "
msgBasePort:
		db "000h", 0Dh, 0Ah
		db "            IRQ: "
msgSB16IRQ:
		db 30h
		db 0Dh, 0Ah, 0

; 07/02/2025
msgPressAKey:	db 0Dh, 0Ah
		db ' ... press a key to continue ... '
		db 0Dh, 0Ah, 0

; 07/02/2025
half_buffer:	db 1

vra_ok:		db '.. VRA OK ..', 0Dh, 0Ah,0

;=============================================================================
;		uninitialized data
;=============================================================================

; 06/02/2025

; BSS

bss_start:

ABSOLUTE bss_start

alignb 4

;------------------------------------------------------------------------------
; IFF/ILBM DATA
;------------------------------------------------------------------------------

; 07/02/2025
picture.width:	resw 1 	; current picture width and height
picture.height:	resw 1

;------------------------------------------------------------------------------

; 07/02/2025 (SB16)
old_irq5v_o:	resw 1
old_irq5v_s:	resw 1
old_irq7v_o:	resw 1
old_irq7v_s:	resw 1

;------------------------------------------------------------------------------

; 27/12/2026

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

;------------------------------------------------------------------------------

rwc_file_name:	resb 80 ; wave file, path name (<= 80 bytes)

		resw 1

;------------------------------------------------------------------------------

ac97_int_ln_reg:
audio_intr:	resb 1
VRA:		resb 1	; Variable Rate Audio Support Status
                resb 1
flags:		resb 1

dev_vendor:	resd 1
bus_dev_fn:	resd 1
audio_io_base:		; Sound Blaster 16 base port address (220h)
NAMBAR:		resw 1
NABMBAR:	resw 1

audio_hardware:	resb 1
IRQnum:		resb 1
IRQstatus:	resb 1
volume:		resb 1
stopped:	resb 1

;------------------------------------------------------------------------------

alignb 16

RowOfs:		resw 256

NewScope_L:	resw 256
NewScope_R:	resw 256
OldScope_L:	resw 256
OldScope_R:	resw 256

;------------------------------------------------------------------------------

; 08/02/2025
; 256 byte buffer for descriptor list
BDL_BUFFER:	resw 1	; segment of 256 byte BDL buffer
; DMA buffers
WAV_BUFFER_1:	resw 1	; segment of 1st wav/pcm data buffer
WAV_BUFFER_2:	resw 1	; segment of 2nd wav/pcm data buffer

;------------------------------------------------------------------------------

loadsize:	resw 1	; (.wav file) read count (bytes) per one time
buffersize:	resd 1	; 16 bit samples (not bytes)

count:		resw 1	; byte count of one (wav file) read
LoadedDataBytes:
		resd 1	; total read/load count
		
timerticks:	resd 1	; (to eliminate excessive lookup of events in tuneloop)
			; (in order to get the emulator/qemu to run correctly)

;------------------------------------------------------------------------------

sound_data_copy: resw 1
g_samples:	resw 1

;------------------------------------------------------------------------------

; RWC v0.2 Decoder State
rwc_src_channels:	resb 1
rwc_src_bits:		resb 1
rwc_cur_sm:		resb 1
rwc_cur_sh:		resb 1
rwc_sb_left:		resb 1
rwc_sb_cnt:		resb 1
rwc_bit_idx:		resb 1
rwc_cur_byte:		resb 1
rwc_grp_cnt:		resb 1
rwc_grp_left:		resb 1
rwc_v24_lo:		resb 1
			resb 1
rwc_target_cnt:		resw 1
rwc_rem_samples:	resw 1
rwc_enc_m_len:		resw 1
rwc_out_off:		resw 1
rwc_dst_ptr:		resw 1
rwc_tmp_ptr:		resw 1
rwc_total_chunks:	resw 1
rwc_seek_entries:	resw 1
rwc_seek_step:		resw 1
rwc_cur_chunk:		resw 1
rwc_out_chunk_bytes:	resw 1
rwc_last_pcm_bytes:	resw 1
rwc_first_chunk_off:	resd 1
rwc_bit_buf:		resd 1
rwc_bit_buf2:		resd 1
rwc_s1_tmp:		resd 1
rwc_s2_tmp:		resd 1
rwc_s3_tmp:		resd 1

;------------------------------------------------------------------------------

alignb 16
dma_buffer:	resb 24576	; 2 x 12,288 bytes (starts at ~0x7500 < 0x8000 -> zero 64KB DMA page wrap!)

;alignb 16
g_buffer:	resb 1024

rwc_side_buf:	resw 512
rwc_io_buf:	resb 2600

alignb 16
;dma_buffer:	resb 16384
;rwc_pcm16_tmp: resb 8192
;rwc_pcm16_tmp equ dma_buffer + 16384
rwc_pcm16_tmp  equ LOGO_ADDRESS

bss_end:


