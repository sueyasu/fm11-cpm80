#!/usr/bin/env python3
"""Source and binary checks for native IRQ console waits."""
from pathlib import Path
import sys

makefile = Path("Makefile").read_text()
assert "MULTI_SECTOR ?= 0" in makefile
assert "-DCONSOLE_IRQ" not in makefile
assert "image-compat:" not in makefile
for name in ("ioserver.asm", "ipl_2d.asm", "ipl_2hd.asm"):
    assert "%define MULTI_SECTOR 0" in (Path("i8086") / name).read_text()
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
print("PASS: native single-sector defaults, portable IRQ wait and guest PIC masking")

