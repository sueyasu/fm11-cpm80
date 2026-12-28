#!/usr/bin/env python3
"""Check cylinder retention for ordinary I/O and raw FORMAT/verify."""
from pathlib import Path
import re

raw = Path("i8086/raw_disk.inc").read_text()
cache = Path("i8086/track_cache.inc").read_text()

def routine(text, label):
    # NASM global label; local .labels remain inside the routine.
    match = re.search(r"(?m)^" + re.escape(label) + r":\s*$", text)
    assert match, f"missing {label}"
    next_global = re.search(r"(?m)^[A-Za-z_][A-Za-z_0-9]*:\s*$",
                            text[match.end():])
    return text[match.end():match.end() + next_global.start()] if next_global else text[match.end():]

raw_service = routine(raw, "raw_service")
assert "call cache_reset_raw" in raw_service, "RAW API must preserve physical head positions"
assert "call cache_reset\n" not in raw_service, "RAW API must not perform full cache reset"
cache_reset_raw = routine(cache, "cache_reset_raw")
assert "call cache_flush_all" in cache_reset_raw, "RAW must first flush dirty data"
assert "call cache_clear_windows" in cache_reset_raw, "RAW must invalidate cache windows"
assert "cache_invalidate" not in cache_reset_raw
assert "fdc_forget_all" not in cache_reset_raw
cache_init = routine(cache, "cache_init")
assert "fdc_forget_all" in cache_init, "Cold init still forgets drive positions"
cache_reset = routine(cache, "cache_reset")
assert "call cache_invalidate" in cache_reset, "Explicit CACHE_RESET semantics must remain"
# 6809 server must implement precisely the same split. Successful
# RAW WRITE TRACK and READ verification must retain the known cylinders.
raw09 = Path("m6809/raw_disk.inc").read_text()
cache09 = Path("m6809/track_cache.inc").read_text()
raw_transfer09 = raw09.split("\nRawTransfer\n", 1)[1].split("\nRawFdc\n", 1)[0]
assert "lbsr    CacheResetRaw" in raw_transfer09
assert "lbsr    CacheReset\n" not in raw_transfer09
reset_raw09 = cache09.split("\nCacheResetRaw\n", 1)[1].split("\n* Select the window", 1)[0]
assert "lbsr    CacheFlushAll" in reset_raw09
assert "lbsr    CacheInvalidate" in reset_raw09
assert "FdcInvalidatePositions" not in reset_raw09
reset09 = cache09.split("\nCacheReset\n", 1)[1].split("\nCacheResetRaw\n", 1)[0]
assert "lbsr    FdcInvalidatePositions" in reset09
# After REF-3 the carry test branches directly to the common exit.
# Ensure failed transfers take the invalidation path, and successful
# transfers bypass it instead of requiring an otherwise unused label.
fdc_result09 = raw09.split("\nRawWaitDone\n", 1)[1].split("\nRawWaitTrack\n", 1)[0]
assert re.search(r"(?m)^\s+bcs\s+RawFdcBad\s*\n\s+bra\s+RawFdcExit\s*$", fdc_result09)
assert "FdcInvalidatePositions" not in fdc_result09
fdc_fail09 = raw09.split("\nRawFdcBad\n", 1)[1].split("\nRawFdcExit\n", 1)[0]
assert "lbsr    FdcInvalidatePositions" in fdc_fail09
fdc_exit09 = raw09.split("\nRawFdcExit\n", 1)[1].split("\nRawHdd\n", 1)[0]
assert "FdcInvalidatePositions" not in fdc_exit09
print("PASS: 6809 and 8088/V20 RAW FORMAT/verify retain head position; CACHE_RESET unchanged")

# Ordinary READ/WRITE must retain the position established by FdcSelect
# for both controllers. Only failure recovery may invalidate the drive.
io09 = Path("m6809/ioserver.asm").read_text()
read09 = io09.split("\nFdcReadSector\n", 1)[1].split("\nFrsFail\n", 1)[0]
assert "lbsr    FdcSelect" in read09
assert "lbsr    FcrReadWait" in read09
assert "FdcInvalidateDrive" not in read09
assert "FdcInvalidatePositions" not in read09
write09 = io09.split("\nFdcWriteCacheRun\n", 1)[1].split("\nFcrAbort\n", 1)[0]
assert "FdcInvalidateDrive" not in write09
assert "FdcInvalidatePositions" not in write09
retry09 = io09.split("\nDiskRetryLoop\n", 1)[1].split("\nDiskRetryHdd\n", 1)[0]
assert re.search(r"(?m)^\s+bcc\s+DiskRetryDone\s*$", retry09)
assert "lbsr    FdcInvalidateDrive" in retry09
floppy = Path("i8086/floppy.inc").read_text()
transfer = routine(floppy, "fdc2d_transfer")
assert "call fdc_seek" in transfer and "fdc_forget_all" not in transfer
assert "fdc_cylinder" not in transfer
assert "mov byte [fdc_cylinder+si],0xff" in routine(floppy, "fdc_recover")
print("PASS: ordinary 2D/2HD reads and writes retain cylinders; failures invalidate the selected drive")

# All serialized disk polling uses PTM timer 3, not CPU iteration budgets.
for arch, boot_paths in (
    ("m6809", ("ipl_2d.asm", "ipl_2hd.asm", "ipl_hdd.asm")),
    ("i8086", ("ipl_2d.asm", "ipl_2hd.asm", "ipl_hdd.asm")),
):
    for name in boot_paths:
        boot = Path(arch, name).read_text()
        if arch == "m6809":
            assert "DiskTimerStart" in boot and "DiskTimerPending" in boot
            assert "#35999" in boot and ">$FD3E" in boot and ">$FD39" in boot
        else:
            assert "disk_timer_start" in boot and "disk_timer_pending" in boot
            assert "0x9f8c" in boot and "0xfd3e" in boot and "0xfd39" in boot
for name in ("ioserver.asm", "hdd.inc", "raw_disk.inc"):
    disk = Path("m6809", name).read_text()
    assert "DiskTimerStart" in disk and "DiskTimerPending" in disk
for name in ("ioserver.asm", "floppy.inc", "hdd.inc", "hdd_boot_io.inc"):
    disk = Path("i8086", name).read_text()
    assert "disk_timer_start" in disk and "disk_timer_pending" in disk
print("PASS: PTM deadlines for boot, positioning, DMA and HDD result waits")

# Timer reload must explicitly acknowledge a stale timeout as well as
# setting the latch: legacy PTM implementations omit clear-on-write.
for arch in ("m6809", "i8086"):
    for name in ("ipl_2d.asm", "ipl_2hd.asm", "ipl_hdd.asm", "ioserver.asm"):
        source = Path(arch, name).read_text()
        instructions = "\n".join(
            line.split("*" if arch == "m6809" else ";", 1)[0].strip()
            for line in source.splitlines()
        )
        sequence = (r"std\s+>\$FD3E\s+lda\s+>\$FD39\s+lda\s+>\$FD3E\s+puls\s+cc,d,pc"
                    if arch == "m6809" else
                    r"out dx,al\s+inc dx\s+mov al,ah\s+out dx,al\s+mov dl,0x39\s+in al,dx\s+mov dl,0x3e\s+in al,dx\s+popf")
        assert re.search(sequence, instructions), f"{arch}/{name}: missing explicit T3 acknowledge"
print("PASS: explicit T3 timeout acknowledge on every IPL and native timer reload")
