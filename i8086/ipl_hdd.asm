; FM-11 CP/M-80 HDD IPL, adapted from fm11-cpm86 f72336a (MIT).
; Standard FM-11 8088 ROM loads C0/H0/records 0 and 1 at 07C0:0000.
; It jumps to 07C0:0000 (ROM v3.3, offsets 02CFh..0397h).
; Do not depend on register state left by the ROM.
cpu 8086
bits 16
org 0
%include "i8086/memory.inc"

start:
    cli
    xor ax,ax
    mov ss,ax
    mov sp,0x9000
    ; Release PTM reset, select CR3, external clock /8, no IRQ.
    mov dx,0xfd39
    mov al,1
    out dx,al
    dec dx
    mov al,0x80
    out dx,al
    inc dx
    xor al,al
    out dx,al
    dec dx
    inc ax
    out dx,al
    push cs
    pop ds
    ; Same conditional USART setup as the FDD IPL. Do not drop an
    ; existing serial connection by resetting an enabled transmitter.
    mov dx,0xfd07
    in al,dx
    test al,1
    jnz .serial_ready
    xor al,al
    out dx,al
    out dx,al
    out dx,al
    mov al,0x40
    out dx,al
    mov al,0x4e
    out dx,al
    mov al,0x37
    out dx,al
.serial_ready:
    mov ax,0x0100
    mov es,ax
    xor si,si
    xor di,di
    mov cx,256
    cld
    rep movsw
    jmp 0x0100:relocated

relocated:
    push cs
    pop ds
    call hdd_set_binary
    jc halt
    mov bx,NATIVE_PHYS
    mov si,HDD_SERVER_LBA
.load:
    call hdd_read_sector
    jc halt
    add bx,256
    inc si
    cmp si,HDD_SYSTEM_LBA
    jb .load
    mov al,HDD_BOOT_DRIVE
    jmp NATIVE_SEG:0

halt:
    cli
.wait:
    hlt
    jmp .wait

%include "i8086/hdd_boot_io.inc"
; PTM timer 3: 19200 Hz / 8, 15 s, continuous, no IRQ.
; Explicitly acknowledge stale timeout. Preserve registers; pending returns ZF=1.
disk_timer_start:
    push ax
    push dx
    pushf
    cli
    mov dx,0xfd3e
    mov ax,0x9f8c
    out dx,al
    inc dx
    mov al,ah
    out dx,al
    mov dl,0x39             ; acknowledge any stale T3 timeout
    in al,dx
    mov dl,0x3e             ; status then counter MSB clears flag
    in al,dx
    popf
    pop dx
    pop ax
    ret
disk_timer_pending:
    push ax
    push dx
    mov dx,0xfd39
    in al,dx
    test al,4
    pop dx
    pop ax
    ret

times 512-($-$$) db 0
