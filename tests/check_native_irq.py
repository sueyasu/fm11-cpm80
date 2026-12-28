#!/usr/bin/env python3
"""Source and binary checks for native IRQ console waits."""
from pathlib import Path
import sys

makefile = Path("Makefile").read_text()
assert "MULTI_SECTOR has been removed" in makefile
assert "-DMULTI_SECTOR" not in makefile and "test-variants:" not in makefile
assert "-DCONSOLE_IRQ" not in makefile
assert "image-compat:" not in makefile
for name in ("ioserver.asm", "ipl_2d.asm", "ipl_2hd.asm"):
    assert "MULTI_SECTOR" not in (Path("i8086") / name).read_text()
floppy = Path("i8086/floppy.inc").read_text()
assert "mov ax,255" in floppy and "or al,0x10" not in floppy
assert "fdc_run" not in floppy
local = Path("i8086/local_console.inc").read_text()
assert "CONSOLE_IRQ" not in local
server = Path("i8086/ioserver.asm").read_text()
assert "CONSOLE_IRQ" not in server
assert "call local_irq_init" in server
# READY, HALT and DONE all share a real-time, half-second PTM deadline.
sub = local.split("local_subcall:", 1)[1].split("sub_wait:", 1)[0]
assert sub.count("call sub_wait") == 3 and "mov cx,0xffff" not in sub
assert "jnc .install\n    xor al,al\n    out dx,al" in sub  # release on HALT failure
wait_sub = local.split("sub_wait:", 1)[1].split(".ok:", 1)[0]
assert "call sub_timer_start" in wait_sub and "call disk_timer_pending" in wait_sub
assert "mov ax,0xaf04" in server and "mov ax,0x9f8c" in server
server09 = Path("m6809/ioserver.asm").read_text()
sub09 = server09.split("\nLpcStart\n", 1)[1].split("\nLpcWait\n", 1)[0]
assert sub09.count("lbsr    LpcWait") == 3 and "SUB_WAIT_MAX" not in sub09
assert "bcc     LpcInstall\n        clr     >CPUCTL" in sub09
wait09 = server09.split("\nLpcWait\n", 1)[1].split("\nLpcWaitOk\n", 1)[0]
assert "lbsr    SubTimerStart" in wait09 and "lbsr    DiskTimerPending" in wait09
assert "ldd     #1199" in server09 and "ldd     #35999" in server09

wait = local.split("local_conin:", 1)[1].split("local_key_valid   db", 1)[0]
assert "\n    hlt" not in wait.lower()
assert "mov al,0xf7\n    out 1,al\n    sti\n    nop" in wait
assert "cli\n    mov al,0xff\n    out 1,al" in wait
hint = bytes.fromhex("fb 90 87 db 87 d2 fa")
for name in sys.argv[1:3]:
    assert hint in Path(name).read_bytes(), name
print("PASS: native single-sector DMA, portable IRQ wait and guest PIC masking")


# Only best-effort UC1 output has a deadline. TTY/BAT output is blocking.
mirror09 = server09.split("\nServiceSerialMirror\n", 1)[1].split("\n        lbra    ServiceBad", 1)[0]
assert "lbsr    SubTimerStart" in mirror09 and "lbsr    DiskTimerPending" in mirror09
assert "SER_MIRROR_WAIT" not in server09 and "beq     SerialMirrorWait" in mirror09
mirror86 = server.split("cmp al,0x17", 1)[1].split("jmp failure", 1)[0]
assert "call sub_timer_start" in mirror86 and "call disk_timer_pending" in mirror86
assert "loop .mirror" not in mirror86 and "jz .mirror" in mirror86
assert "beq     ServiceSerialOut" in server09 and "jz .wait_tx" in server
print("PASS: real-time serial mirror deadline; ordinary serial output remains blocking")
