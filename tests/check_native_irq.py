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
wait = local.split("local_conin:", 1)[1].split("local_key_valid   db", 1)[0]
assert "\n    hlt" not in wait.lower()
assert "mov al,0xf7\n    out 1,al\n    sti\n    nop" in wait
assert "cli\n    mov al,0xff\n    out 1,al" in wait
hint = bytes.fromhex("fb 90 87 db 87 d2 fa")
for name in sys.argv[1:3]:
    assert hint in Path(name).read_bytes(), name
print("PASS: native single-sector DMA, portable IRQ wait and guest PIC masking")

