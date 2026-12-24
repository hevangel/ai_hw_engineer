#!/usr/bin/env python3
"""Turn the flat 64 KiB program into the testbench's word image."""
import pathlib
import struct
import sys

binary = pathlib.Path(sys.argv[1]).read_bytes()
if len(binary) > 0x10000:
    raise SystemExit("image larger than 64 KiB")
binary = binary.ljust(0x10000, b"\0")
words = struct.unpack("<16384I", binary)
pathlib.Path(sys.argv[2]).write_text("@3c000\n" + "".join(f"{word:08x}\n" for word in words))
