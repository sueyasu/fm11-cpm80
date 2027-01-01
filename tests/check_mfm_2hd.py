#!/usr/bin/env python3
"""Check uniform 2HD geometry, 16-bit allocation entries, and sector mapping."""
from pathlib import Path
import struct
import sys
import tempfile
sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "tools"))
import mk2hd_d88 as hd

with tempfile.TemporaryDirectory() as tmp:
    path = Path(tmp) / "BIG.COM"
    contents = bytes(range(251)) * 4800  # 1,204,800 bytes, block IDs >255
    path.write_bytes(contents)
    ipl = bytes([0x12])*512
    native = bytes([0x34])*6144
    system = bytes([0x56])*6656
    raw = hd.make_raw(ipl, system, native, [path])
    assert len(raw) == 1261568
    assert raw[:1024] == ipl.ljust(1024,b"\0")
    assert raw[1024:7168] == native
    assert raw[16384:16384+6656] == system
    assert raw[16384+6656:32768] == bytes(32768-16384-6656)
    assert hd.DATA_OFFSET == 0x8000
    assert hd.TOTAL_BLOCKS == 300
    # Reconstruct file using CP/M >255-block directory record format.
    recovered = bytearray()
    blocks = []
    for i in range(128):
        e = raw[0x8000+i*32:0x8000+(i+1)*32]
        if e[0] == 0xe5:
            break
        assert e[0] == 0 and e[1:12] == b"BIG     COM"
        extent = e[12] + 32*e[14]
        assert extent // 2 == i
        count = (extent % 2)*128 + e[15]
        data = bytearray()
        for b in struct.unpack_from("<8H", e,16):
            if b:
                blocks.append(b)
                data.extend(raw[0x8000+b*4096:0x8000+(b+1)*4096])
        recovered.extend(data[:count*128])
    assert recovered[:len(contents)] == contents
    assert len(recovered) == (len(contents)+127)//128*128
    assert max(blocks)>255 and blocks == list(range(1,len(blocks)+1))
    d88=hd.make_d88(raw,"MFM5 TEST")
    assert len(d88)==0x2b0+154*8*1040
    assert d88[0x1b]==0x20 and struct.unpack_from("<I",d88,0x1c)[0]==len(d88)
    pos=0x2b0
    output=bytearray()
    for t in range(154):
        assert struct.unpack_from("<I",d88,0x20+4*t)[0]==pos
        for r in range(1,9):
            c,h,sec,n,spt,density,deleted,status,_,size=struct.unpack_from("<BBBBHBBB5sH",d88,pos)
            assert (c,h,sec,n,spt,density,deleted,status,size)==(t//2,t%2,r,3,8,0,0,0,1024)
            output.extend(d88[pos+16:pos+1040])
            pos+=1040
    assert output == raw
    # 128-byte record mapping into side-track cache with 256-byte bitmap units.
    for record in range(128):
        head, within = divmod(record,64)
        phys, sub = divmod(within,8)
        cache = (within//2)&~3
        assert cache==phys*4
        assert cache*256+sub*128==within*128
        assert head*8192+phys*1024+sub*128==record*128
print("PASS: all-MFM 2HD geometry, reserved slots, 16-bit allocation, D88/RAW, cache mapping")
