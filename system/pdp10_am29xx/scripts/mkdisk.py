#!/usr/bin/env python3
"""Make an RP03 disk pack image in SIMH's format for the RP10.

One little-endian 64-bit word per 36-bit word, 128-word sectors in order
(10 sectors per surface, 20 surfaces per cylinder). Word w of sector s is
(600000 + s),,w; the image holds the first SECTORS sectors (default 220, a
little more than cylinder 0), the rest of the pack reads as zero.

Usage: python3 scripts/mkdisk.py OUT [SECTORS]
"""
import struct
import sys


def main(argv):
    out = argv[1]
    n = int(argv[2]) if len(argv) > 2 else 220
    with open(out, "wb") as f:
        for s in range(n):
            for w in range(128):
                f.write(struct.pack("<Q", ((0o600000 + s) & 0o777777) << 18 | w))
    print(f"{out}: {n} sectors")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
