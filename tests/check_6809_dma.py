#!/usr/bin/env python3
"""Check 6809 build limits and profile-specific assembled IPL commands."""
from pathlib import Path
import sys

build = Path(sys.argv[1])
multi = int(sys.argv[2])
assert len((build / "ioserver.bin").read_bytes()) <= 0x1800
for family, port in (("2d", 0x18), ("2hd", 0x30)):
    data = (build / f"ipl_{family}.bin").read_bytes()
    assert len(data) <= 512
    cmd = bytes((0x86, 0x90 if multi else 0x80, 0xb7, 0xfd, port))
    other = bytes((0x86, 0x80 if multi else 0x90, 0xb7, 0xfd, port))
    assert cmd in data and other not in data, family
print("PASS: 6809 resident limits and selected FDD IPL transfer command")
