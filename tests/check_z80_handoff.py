#!/usr/bin/env python3
"""Check assembled hand-off sequences, not physical bus timing."""
from pathlib import Path
import sys

server, bios6809, bios8088 = (Path(p).read_bytes() for p in sys.argv[1:])
bank = bytes.fromhex("ba 2f fd b0 01 ee")
handoff = bytes.fromhex("ba 05 fd b0 01 ee 90 90 90 90 90 e8")
assert bank + handoff in server
assert bytes.fromhex("f3 af 32 05 fd 00 fb c9") in bios6809
assert bytes.fromhex("f3 af 32 05 fd 00 00 fb c9") in bios8088
print("PASS: bank initialization and target-specific Z80 hand-off padding")
