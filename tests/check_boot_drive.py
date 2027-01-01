#!/usr/bin/env python3
"""Source-level regression of the common logical boot-drive contract."""
from pathlib import Path
import re

root = Path(__file__).resolve().parents[1]

def check(path, pattern):
    assert re.search(pattern, (root / path).read_text(), re.I), path + ": " + pattern

for hd in (False, True):
    family = "2hd" if hd else "2d"
    p = f"m6809/ipl_{family}.asm"
    decode = r"lda\s+>\$FD23\s+coma\s+anda\s+#3\s+"
    check(p, decode + (r"sta\s+>STDFDC_DRIVE" if hd else r"ora\s+#\$80\s+sta\s+>FM11_FDC_DRIVE"))
    check(p, decode + (r"ora\s+#4\s+" if hd else "") + r"jmp\s+IOSERVER_BASE")
    p = f"i8086/ipl_{family}.asm"
    check(p, r"mov dx,0xFD23\s+in al,dx\s+not al\s+and al,3\s+mov \[cs:boot_unit\],al")
    check(p, r"mov dx,FDC_SIDE\+1\s+mov al,\[cs:boot_unit\]\s+" +
          ("" if hd else r"or al,0x80\s+") + r"out dx,al")
    check(p, r"loaded:\s+mov al,\[cs:boot_unit\][^\n]*\n\s*" +
          (r"or al,4\s+" if hd else "") + r"jmp NATIVE_SEG:0x0000")
check("m6809/ipl_hdd.asm", r"lda\s+#8\s+jmp\s+\$D000")
check("i8086/ipl_hdd.asm", r"mov al,HDD_BOOT_DRIVE\s+jmp NATIVE_SEG:0")
check("m6809/ioserver.asm", r"sta\s+BOOTDRV\s+clr\s+HddReady\s+clr\s+HddRaw\s+lsra\s+lsra\s+sta\s+BOOTTYPE")
check("m6809/ioserver.asm", r"InitBootSystemRead\s+lda\s+BOOTDRV\s+sta\s+MBOX_DRIVE")
check("i8086/ioserver.asm", r"mov \[boot_drive\],al\s+mov \[es:BOOTDRV\],al\s+mov cl,2\s+shr al,cl\s+mov \[es:BOOTTYPE\],al")
for backend in ("cpu_z80", "cpu_v20"):
    check(f"i8086/{backend}.inc", r"call server_cold_init")
check("cpm22/bios/bios.asm", r"LDA\s+BOOTDRV\s+STA\s+0004H")
check("command/FORMAT.ASM", r"PARSED\s+LDA TARGET\s+LXI H,0FBF4H\s+CMP M\s+JZ UNSAFE")
check("command/FORMAT.ASM", r"LOADSOURCE[\s\S]+?LDA 0FBF4H\s+STA IODRV")
for dip in range(4):
    unit = (~dip) & 3
    assert unit >> 2 == 0 and (unit | 4) >> 2 == 1
assert 8 >> 2 == 2
print("PASS: CP/M-80 logical boot drive handoff and fixed HDD mapping")
