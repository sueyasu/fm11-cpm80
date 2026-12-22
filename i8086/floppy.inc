; 8237/FDC transport adapted from fm11-cpm86 8f094f9 (MIT).
fdc2d_read:
    mov ah,0x44              ; CH0, single, I/O -> memory
    jmp short fdc_single

fdc2d_write:
    mov ah,0x48              ; CH0, single, memory -> I/O
fdc_single:
    mov byte [fdc_run],0
    mov byte [disk_raw],0
    jmp short fdc2d_transfer

; AL=drive, CH=cylinder, CL=sector (1-based), DH=head.
; Cache caller supplies physical DMA bank/offset and run length.
fdc_write_run:
    mov ah,0x48
    mov byte [disk_raw],0
fdc2d_transfer:
    push ax
    push bx
    push cx
    push dx
    push si
    push di
    push bp
    mov bp,dx                ; preserve head in DH before DX becomes I/O port

    mov bx,ax                ; BL=logical drive, BH=8237 CH0 mode
    cmp bl,8
    jae .invalid
    cmp dh,1
    ja .invalid
    cmp cl,1
    jb .invalid
    cmp bl,4
    jb .validate_2d
    sub bl,4                 ; E:..H: -> standard FDC units 0..3
    inc bh                   ; CH0 mode 44/48 -> CH1 45/49
    cmp ch,77
    jae .invalid
    cmp cl,26
    ja .invalid
    jmp .validated
.validate_2d:
    cmp ch,40
    jae .invalid
    cmp cl,16
    ja .invalid
    jmp .validated
.invalid:
    jmp .bad               ; 8086 conditional branches have 8-bit reach
.validated:
    call disk_retry
    jmp .restore

.attempt:
    ; Type I commands must never run with the selected DMA channel enabled.
    call dma_mask
    call fdc_seek
    jnc .positioned
    ret
.positioned:
    cmp byte [disk_raw],0
    je .private_dma
    mov si,[raw_dma]
    mov di,CPM_SEG/0x1000
    mov ax,[raw_length]
    dec ax
    jmp .dma_count_ready
.private_dma:
    cmp byte [fdc_run],0
    jne .cache_dma
    ; Convert the real-mode CS:offset into an 8237 bank:offset address.
    ; 256-byte transfer must not cross a 64 KiB DMA page boundary.
    mov ax,cs
    mov di,fdc2d_buffer
    call dma_linear
    cmp ax,0xff00
    jbe .dma_ok
    stc
    ret
.dma_ok:
    mov si,ax                ; 16-bit DMA address
    mov di,dx                ; DMA bank (bits 16..19)
    mov ax,255
    jmp short .dma_count_ready
.cache_dma:
    mov si,[fdc_run_addr]
    xor ax,ax
    mov al,[fdc_run_bank]
    mov di,ax
    mov ah,[fdc_run]
    xor al,al
    dec ax
.dma_count_ready:
    call dma_program

    mov dx,0xfd1a           ; sector register; track set by fdc_seek
    test bh,1
    je .sector_port
    mov dl,0x32
.sector_port:
    mov al,cl
    out dx,al
    mov dx,0xfd1c           ; FD1C or FD34: side
    test bh,1
    je .side_port
    mov dl,0x34
.side_port:
    mov ax,bp                ; original caller DH, not port high byte FDh
    mov al,ah
    cmp dl,0x34
    jne .side_ready
    or ah,ch                 ; C0/H0 is FM; all other tracks MFM
    jz .side_ready
    or al,0x40
.side_ready:
    out dx,al
    inc dx                  ; FD1D: physical drive
    mov al,bl
    test bh,1
    jne .drive_ready
    or al,0x80
.drive_ready:
    out dx,al

    call dma_unmask
    mov dx,0xfd18
    test bh,1
    je .command_port
    mov dl,0x30
.command_port:
    mov ax,0x9c80           ; READ SECTOR + Type II read error mask
    cmp bh,0x44
    je .start
    cmp bh,0x45
    je .start
    mov ax,0xfca0           ; WRITE SECTOR + Type II write error mask
.start:
    cmp byte [disk_raw],0
    je .issue
    mov al,[raw_fdc_command]
    cmp al,0xf0
    jne .issue
    mov ah,0xe4             ; Type III WRITE TRACK
.issue:
    cmp byte [fdc_run],1
    jbe .issue_now
    or al,0x10
.issue_now:
    out dx,al
    mov cx,16
.command_delay:
    loop .command_delay

    ; Poll with the command-specific error mask; AH survives IN AL.
    push bx
    mov bx,8
.poll_again:
    mov cx,0xffff
.poll:
    in al,dx
    test al,ah
    jnz .poll_failed
    test al,0x03            ; BUSY or DRQ
    jz .poll_done
    loop .poll
    dec bx
    jnz .poll_again
.poll_failed:
    pop bx
    and al,ah
    test al,0x40            ; write protected (only on write commands)
    jz .fail
    mov byte [disk_attempts],1 ; stop after this failure
.fail:
    stc                     ; caller masks DMA and aborts
    ret
.poll_done:
    pop bx
    call dma_terminal
    jnz .tc_ok
    ; INDEX may terminate WRITE TRACK in any density, not sector I/O.
    cmp byte [disk_raw],0
    je .fail
    cmp byte [raw_fdc_command],0xf0
    jne .fail
    mov si,6400-(128+16*338-22)-1
    mov dx,0x11
    or cl,cl
    jz .track_count
    mov dl,0x13
    mov si,10900-(128+26*338-22)-1
    cmp byte [raw_n],0
    jne .track_count
    mov si,10900-4418-1
.track_count:
    xor al,al
    out 0x1c,al
    in al,dx
    mov ah,al
    in al,dx
    xchg al,ah
    cmp ax,si
    ja .fail
.tc_ok:
    clc
    ret
.bad:
    stc
.restore:
    pop bp
    pop di
    pop si
    pop dx
    pop cx
    pop bx
    pop ax
    ret

; BL = physical unit, BH = 8237 mode (bit 0 is controller channel).
; SI = position-table index, independent of the requested CP/M drive.
fdc_position_index:
    mov si,bx
    and si,3
    test bh,1
    jz .done
    add si,4
.done:
    ret

; CH = desired cylinder, BL = unit, BH = DMA mode.
; Preserve BX/CX/BP; only AX/DX/SI are scratch. DMA is masked by caller.
; Each controller has one TRACK register shared by its four drives;
; restore the selected drive's saved position BEFORE issuing SEEK.
fdc_seek:
    call fdc_position_index
    mov dx,0xfd1d
    test bh,1
    je .select
    mov dl,0x35
.select:
    mov al,bl
    test bh,1
    jne .motor_ready
    or al,0x80
.motor_ready:
    out dx,al
    sub dx,5                 ; FD18/FD30 command/status
    call fdc_wait_idle
    jc .done
    mov al,[fdc_cylinder+si]
    cmp al,0xff
    jne .known
    mov al,0x0b              ; RESTORE, no verify
    call fdc_type1
    jc .done
    xor al,al
    mov [fdc_cylinder+si],al
.known:
    inc dx                   ; restore controller TRACK register
    out dx,al
    dec dx
    cmp al,ch
    je .success
    add dx,3                 ; DATA = requested SEEK destination
    mov al,ch
    out dx,al
    sub dx,3
    mov al,0x1b              ; SEEK, no verify
    call fdc_type1
    jc .done
    mov [fdc_cylinder+si],ch
.success:
    clc
.done:
    ret

; Wait for Type I completion. Bit 1 is INDEX, not DRQ in Type I status.
; Allow BUSY to assert before polling; keep the requested CH/CL intact.
fdc_type1:
    out dx,al
    push cx
    mov cx,16
.delay:
    loop .delay
    pop cx
    call fdc_wait_idle
    jc .done
    test al,0x90             ; not ready or seek error
    jz .done                 ; TEST clears CF
    stc
.done:
    ret

fdc_wait_idle:
    ; Timed FDC SEEK can exceed two seconds across 76 tracks.
    ; Use a bounded outer timeout instead of a single 16-bit poll.
    push bx
    push cx
    mov bx,64
.retry:
    mov cx,0xffff
.poll:
    in al,dx
    test al,1
    jz .done                 ; TEST clears CF
    loop .poll
    dec bx
    jnz .retry
    stc
.done:
    pop cx
    pop bx
    ret

; Cold init and cache reset/media login must forget hardware positions.
; Keep registers and FLAGS unchanged (also used after direct-I/O utility).
fdc_forget_all:
    mov word [fdc_cylinder],0xffff
    mov word [fdc_cylinder+2],0xffff
    mov word [fdc_cylinder+4],0xffff
    mov word [fdc_cylinder+6],0xffff
    ret


; Controller-specific recovery. BH=mode, BL=FDC physical unit.
; Return DX=FDC status port. Keep original request in CX/BP/BX.
fdc_recover:
    call dma_mask
    call fdc_position_index
    mov byte [fdc_cylinder+si],0xff
    mov dx,0xfd18
    test bh,1
    jz .abort
    mov dl,0x30
.abort:
    mov al,0xd0
    out dx,al
    in al,dx
    ret

; All 8237 disk channels use the same mode encoding (BH, bits 1:0).
; AX=segment, DI=offset -> DX:AX=physical address. No DMA I/O.
dma_linear:
    mov dx,16
    mul dx
    add ax,di
    adc dx,0
    ret

; AX=byte count minus one, SI=address, DI=bank; caller masked channel.
; Preserve BX/CX/SI/DI/BP, clobber AX/DX. Clear stale TC exactly once.
dma_program:
    push ax
    xor al,al
    out 0x1c,al
    xor dx,dx
    mov dl,bh
    and dl,3
    shl dl,1
    add dl,0x10
    mov ax,si
    out dx,al
    mov al,ah
    out dx,al
    inc dx
    pop ax
    out dx,al
    mov al,ah
    out dx,al
    mov dl,bh
    and dl,3
    add dl,0x20
    mov ax,di
    out dx,al
    mov al,bh
    out 0x1b,al
    in al,0x18
    ret

dma_mask:
    mov al,bh
    and al,3
    or al,4
    out 0x1a,al
    ret

dma_unmask:
    mov al,bh
    and al,3
    out 0x1a,al
    ret

; Mask channel, consume TC once, ZF=0 iff selected channel completed.
; CL=channel number, also used by the FDC WRITE TRACK residual check.
dma_terminal:
    call dma_mask
    in al,0x18
    mov cl,bh
    and cl,3
    shr al,cl
    test al,1
    ret

; Common retry counter. Both callbacks preserve BX/BP. The FDC may
; consume CX and rebuild SI/DI; HDD keeps its computed DMA address.
; Raw commands are single-attempt; FDC write protect shortens the loop
; to one failed attempt. Never send FDC recovery commands to the MDC.
disk_retry:
    mov byte [disk_attempts],3
    cmp byte [disk_raw],0
    je .retry
    mov byte [disk_attempts],1
.retry:
    push cx
    test bh,2
    jnz .hdd
    call fdc2d_transfer.attempt
    jmp short .result
.hdd:
    call hdd_transfer_buffer.attempt
.result:
    pop cx
    jnc .done
    test bh,2
    jnz .next
    call fdc_recover
.next:
    dec byte [disk_attempts]
    jz .bad
    test bh,2
    jnz .hdd_ready
    call fdc_wait_idle
    jnc .retry
    jmp short .bad
.hdd_ready:
    mov dx,0xfdc0
    in al,dx
    test al,0x80
    jnz .retry
.bad:
    stc
.done:
    ret

disk_attempts db 0

disk_raw db 0
fdc_run db 0
fdc_run_addr dw 0
fdc_run_bank db 0
fdc_cylinder: times 8 db 0xff
; Reserve the bottom 256 bytes of the private native stack window.
; DMA scratch is populated before use; no need to store it on disk.
fdc2d_buffer equ NATIVE_SLOT

