; Adapted from fm11-cpm86 src/cbios_track_cache.inc at 291c351 (MIT).
; Two 8 KiB physical side-track windows at CACHE_SEG and CACHE_SEG+0200h.
; Same core selection, lazy fill, bitmaps, copy and flush as CP/M-86.
; Fixed segments instead of MRT reservation. DS=CS, ES preserved.
; Adapter supplies cur_disk, cur_track (cylinder*2+head), cur_sector
; (128-byte record within side-track), and sector_physical_read/write.
; Bitmaps use 256-byte offset units; 2HD sectors occupy four units.
; Bounce buffer accommodates one complete 1024-byte physical sector.
cache_init:
    mov byte [hdd_ready],0
    call cache_clear_windows
    jmp fdc_forget_all

; Drop both track windows without touching the physical drive positions.
; RAW sector operations need coherency but should not re-home the head.
cache_clear_windows:
    mov byte [cache_used],0
    mov byte [cache_next],0
    mov word [cache_valid],0
    mov word [cache_valid+2],0
    mov word [cache_valid+4],0
    mov word [cache_valid+6],0
    mov word [cache_dirty],0
    mov word [cache_dirty+2],0
    mov word [cache_dirty+4],0
    mov word [cache_dirty+6],0
    ret

; Explicit cache reset preserves its original conservative behavior:
; flush, invalidate, and forget every FDC drive position.
cache_invalidate:
    jmp cache_init

cache_reset:
    call cache_flush_all
    jc .done
    call cache_invalidate
    clc
.done:
    ret

; RAW_DISK_API operates on the same physical heads that the native server
; tracks through fdc_cylinder. Flush and discard cached sectors, but retain
; that position information. Calling cache_reset here caused every verify
; sector to RESTORE and SEEK again (seconds per sector in timed mode).
cache_reset_raw:
    call cache_flush_all
    jc .done
    call cache_clear_windows
    clc
.done:
    ret

; Map SI=window (0/1), BX=physical sector (0..31) to
; DI=bitmap word offset (0,2,4,6), AX=single bit mask.
; Changes AX/CX/DI, preserves BX and SI.
cache_bit:
    mov di,si
    shl di,1
    shl di,1
    mov ax,bx
    cmp ax,16
    jb .low
    add di,2
    sub ax,16
.low:
    mov cl,al
    mov ax,1
    shl ax,cl
    ret

; Select matching drive + logical side-track, otherwise evict one of
; the two windows. Dirty victim must be flushed successfully first.
; Returns SI=window and CF=0 or CF=1 on failed victim flush.
cache_select:
    push ax
    push bx
    push cx
    push dx
    xor si,si
.search:
    mov al,1
    mov cx,si
    shl al,cl
    test byte [cache_used],al
    jz .next
    mov al,[cur_disk]
    cmp al,[cache_drive+si]
    jne .next
    mov bx,si
    shl bx,1
    mov ax,[cur_track]
    cmp ax,[cache_track+bx]
    je .found
.next:
    inc si
    cmp si,2
    jb .search
    ; Prefer an unused window; otherwise use round-robin victim.
    xor si,si
    test byte [cache_used],1
    jz .allocate
    inc si
    test byte [cache_used],2
    jz .allocate
    xor si,si
    mov al,[cache_next]
    xor ah,ah
    mov si,ax
    call cache_flush_window
    jc .failure
.allocate:
    mov bx,si
    shl bx,1
    mov al,[cur_disk]
    mov [cache_drive+si],al
    mov ax,[cur_track]
    mov [cache_track+bx],ax
    mov bx,si
    shl bx,1
    shl bx,1
    mov word [cache_valid+bx],0
    mov word [cache_valid+bx+2],0
    mov word [cache_dirty+bx],0
    mov word [cache_dirty+bx+2],0
    mov ax,1
    mov cx,si
    shl al,cl
    or [cache_used],al
    mov ax,si
    xor al,1
    mov [cache_next],al
.found:
    mov [cache_slot],si
    clc
    jmp .done
.failure:
    stc
.done:
    pop dx
    pop cx
    pop bx
    pop ax
    ret

; Ensure current physical sector is resident. A miss loads ONLY that
; physical sector; neither the rest of the track nor dirty data is lost.
; All caller registers except flags preserved.
cache_sector_index:
    mov bx,[cur_sector]
    shr bx,1
    cmp byte [cur_disk],4
    jb .done
    cmp byte [cur_disk],8
    jae .done
    and bx,0xfffc
.done:
    ret

cache_ensure:
    push ax
    push bx
    push cx
    push dx
    push si
    push di
    call cache_select
    jc .done
    call cache_sector_index
    call cache_bit
    test [cache_valid+di],ax
    jnz .hit
    ; Hardware READ can fail; don't set valid bit on failure.
    call sector_physical_read
    jc .done
    call cache_copy_in
    call cache_sector_index
    mov si,[cache_slot]
    call cache_bit
    or [cache_valid+di],ax
.hit:
    clc
.done:
    pop di
    pop si
    pop dx
    pop cx
    pop bx
    pop ax
    ret

; Copy physical sector in fdc2d_buffer into active cache window.
cache_copy_in:
    push ax
    push cx
    push si
    push di
    push es
    mov si,[cache_slot]
    shl si,1
    mov ax,[cache_segments+si]
    mov es,ax
    mov di,[cur_sector]
    and di,0xfffe
    cmp byte [cur_disk],4
    jb .offset
    cmp byte [cur_disk],8
    jae .offset
    and di,0xfff8
.offset:
    mov cl,7
    shl di,cl                   ; aligned record offset * 128
    mov si,fdc2d_buffer
    mov cx,128
    cmp byte [cur_disk],4
    jb .copy
    cmp byte [cur_disk],8
    jae .copy
    mov cx,512
.copy:
    cld
    rep movsw
    pop es
    pop di
    pop si
    pop cx
    pop ax
    ret

; Copy one cached physical sector to DMA bounce buffer for write-back.
; SI=window, BX=physical sector; preserves all caller registers.
cache_copy_out:
    push ax
    push cx
    push si
    push di
    push ds
    push es
    mov di,si
    shl di,1
    mov ax,[cache_segments+di]
    mov ds,ax
    mov si,bx
    mov cl,8
    shl si,cl
    mov di,fdc2d_buffer
    push cs
    pop es
    mov cx,128
    cmp byte [cs:cur_disk],4
    jb .copy
    cmp byte [cs:cur_disk],8
    jae .copy
    mov cx,512
.copy:
    cld
    rep movsw
    pop es
    pop ds
    pop di
    pop si
    pop cx
    pop ax
    ret

; Mark the currently selected physical sector dirty after 128-byte
; record copy. No host I/O until directory commit / eviction / WBOOT.
cache_mark_dirty:
    push ax
    push bx
    push cx
    push si
    push di
    mov si,[cache_slot]
    call cache_sector_index
    call cache_bit
    or [cache_dirty+di],ax
    pop di
    pop si
    pop cx
    pop bx
    pop ax
    ret

; Flush a single window, writing only dirty physical sectors.
; SI=window; preserves all registers except CF. Do not clear a dirty bit
; until its physical WRITE succeeds. On failure, retain window and dirty
; mask; further cache replacement returns an error instead of data loss.
cache_flush_window:
    push ax
    push bx
    push cx
    push dx
    push si
    push di
    push bp
    push ds
    push es
    ; Unused slots cannot contain dirty data. Do not inspect stale tags.
    mov bx,0
.loop:
    call cache_bit
    test [cache_dirty+di],ax
    jnz .dirty
    jmp .next
.dirty:
    ; Save the BDOS-selected disk position; physical transport uses it.
    mov al,[cur_disk]
    mov [cache_saved_drive],al
    mov ax,[cur_track]
    mov [cache_saved_track],ax
    mov ax,[cur_sector]
    mov [cache_saved_sector],ax
    mov al,[cache_drive+si]
    mov [cur_disk],al
    mov di,si
    shl di,1
    mov ax,[cache_track+di]
    mov [cur_track],ax
    mov ax,bx
    shl ax,1
    mov [cur_sector],ax
    call cache_disk_run
.restore:
    pushf
    mov al,[cache_saved_drive]
    mov [cur_disk],al
    mov ax,[cache_saved_track]
    mov [cur_track],ax
    mov ax,[cache_saved_sector]
    mov [cur_sector],ax
    popf
    jc .fail
    ; Clear only after the complete run succeeded.
.clear_run:
    call cache_bit
    not ax
    and [cache_dirty+di],ax
    dec bp
    jz .next
    inc bx
    jmp short .clear_run
.next:
    inc bx
    cmp bx,32
    jae .all_done
    jmp .loop
.all_done:
    clc
    jmp .done
.fail:
    stc
.done:
    pop es
    pop ds
    pop bp
    pop di
    pop si
    pop dx
    pop cx
    pop bx
    pop ax
    ret

; SI=window, BX=first dirty sector. Return BP=run length, CF=result.
; Cache window is physically contiguous; restrict a run to a 64 KiB
; DMA bank and a maximum of 16 records. No bounce copy for direct disk transfers; only HDD writes can contain multiple sectors.
cache_disk_run:
    push bx
    mov bp,1
    mov dx,32
    cmp byte [cur_disk],8
    je .scan
    jmp .scanned
.scan:
    cmp bp,16
    jae .scanned
    inc bx
    cmp bx,dx
    jae .scanned
    call cache_bit
    test [cache_dirty+di],ax
    jz .scanned
    inc bp
    jmp short .scan
.scanned:
    pop bx
    mov di,si
    shl di,1
    mov ax,[cache_segments+di]
    push ax
    push bx
    mov cl,8
    shl bx,cl
    mov di,ax
    mov cl,4
    shl di,cl
    add di,bx               ; physical low word
    mov ax,di
    neg ax
    jz .bank_ok
    mov cl,8
    shr ax,cl
    cmp ax,bp
    jae .bank_ok
    mov bp,ax
.bank_ok:
    pop bx
    pop ax
    or bp,bp
    jz .bounce
    cmp byte [cur_disk],8
    jne .floppy
    push bx
    mov cl,8
    shl bx,cl
    mov cx,bp
    call hdd_write_run
    pop bx
    ret
.floppy:
.direct:
    push bx
    push si
    mov cl,8
    shl bx,cl
    mov di,bx
    call dma_linear
    cmp dx,15
    ja .bad_address
    mov [fdc_direct_addr],ax
    mov [fdc_direct_bank],dl
    mov byte [fdc_direct],1
    ; Same physical CHS translation as ordinary sector I/O.
    call sector_floppy_chs
    call fdc_write_direct
    mov byte [fdc_direct],0
    pop si
    pop bx
    ret
.bad_address:
    pop si
    pop bx
    stc
    ret
.bounce:
    mov bp,1
    call cache_copy_out
    call sector_physical_write
    ret

; Flush both windows, including pending data for other drives.
cache_flush_all:
    push si
    xor si,si
    call cache_flush_window
    jc .done
    inc si
    call cache_flush_window
.done:
    pop si
    ret

; Drive name and track identify each window. Per-window valid + dirty
; masks describe only the sectors touched in that physical track.
cache_segments dw CACHE_SEG,CACHE_SEG+0x0200
cache_drive db 0xff,0xff
cache_track dw 0xffff,0xffff
cache_used db 0
cache_next db 0
cache_slot dw 0
cache_valid dw 0,0,0,0
cache_dirty dw 0,0,0,0
cache_saved_drive db 0
cache_saved_track dw 0
cache_saved_sector dw 0
cache_write_type db 0


