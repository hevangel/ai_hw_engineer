#!/usr/bin/env python3
"""Make a DECtape image in SIMH's 18b/36b format for the TD10 tests.

The image holds 578 blocks of 128 36-bit words, each word as two
little-endian 32-bit half words (left half first), as SIMH's kx10_dt.c
reads it. Word w of block b holds b,,w plus 1000000 in the left half so no
word is zero.

Usage: mkdtape.py IMAGE
"""
import struct
import sys


def main(argv):
    if len(argv) != 2:
        raise SystemExit(__doc__)
    out = bytearray()
    for b in range(578):
        for w in range(128):
            out += struct.pack("<II", 0o400000 | b, w)
    with open(argv[1], "wb") as f:
        f.write(out)
    print(f"{argv[1]}: 578 blocks, {len(out)} bytes")


if __name__ == "__main__":
    main(sys.argv)
