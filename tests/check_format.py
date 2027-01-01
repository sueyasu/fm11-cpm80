#!/usr/bin/env python3
"""Structural asset and reserved-area layout regression."""
import sys
from pathlib import Path

com = Path(sys.argv[1]).read_bytes()
assets = [Path(p).read_bytes().ljust(1024, b"\0") for p in sys.argv[2:]]
assert len(assets) == 6
blob = b"".join(assets)
assert blob in com, "missing/reordered IPL assets"
start = com.index(blob)
# Workspace starts after assets: saved sector, track stream, system, stack.
assert 0x100 + start + len(blob) + 1024 + 10900 + 13312 + 256 <= 0xdc00
# Model the same sector advance sequence used by FORMAT.
for kind in ("2d", "2hd", "hdd"):
    spt = {"2d":16, "2hd":8, "hdd":32}[kind]
    def offset(t,s):
        return (t*spt+s-1)*(1024 if kind == "2hd" else 256)
    def span(t,s,n):
        first = offset(t,s)
        pos = first
        while n:
            size = 1024 if kind == "2hd" else 256
            assert n >= size and offset(t,s) == pos
            n -= size
            pos += size
            s += 1
            if s > spt:
                t,s=t+1,1
        return first,pos
    ipl = 1024 if kind == "2hd" else 512
    assert span(0,1,ipl)==(0,ipl)
    assert span(0,2 if kind=="2hd" else 3,6144)==(ipl,ipl+6144)
    t,s=(0,27) if kind=="hdd" else (2,1)
    off={"2d":8192,"2hd":16384,"hdd":6656}[kind]
    system = 7168 if kind == "2hd" else 6656
    assert span(t,s,system)==(off,off+system)
print("PASS: FORMAT.COM IPL assets, TPA workspace and three boot layouts")
