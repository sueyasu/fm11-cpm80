#!/usr/bin/env python3
"""Source and binary checks for portable native console waits."""
from pathlib import Path
import sys

makefile = Path("Makefile").read_text()
assert "MULTI_SECTOR ?= 0" in makefile
assert "CONSOLE_IRQ ?= 1" in makefile
for name in ("ioserver.asm", "ipl_2d.asm", "ipl_2hd.asm"):
    assert "%define MULTI_SECTOR 0" in (Path("i8086") / name).read_text()
local = Path("i8086/local_console.inc").read_text()
wait = local.split("local_conin:", 1)[1].split("local_key_valid   db", 1)[0]
assert "\n    hlt" not in wait.lower()
assert "mov al,0xf7\n    out 1,al\n    sti\n    nop" in wait
assert "cli\n    mov al,0xff\n    out 1,al" in wait
hint = bytes.fromhex("fb 90 87 db 87 d2 fa")
for name in sys.argv[1:3]:
    assert (hint in Path(name).read_bytes()) == (sys.argv[3] == "1"), name
print("PASS: native single-sector defaults, portable IRQ wait and guest PIC masking")
