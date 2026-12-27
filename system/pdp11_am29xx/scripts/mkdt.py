#!/usr/bin/env python3
"""Make DECtape images for tests/tc11.s (SIMH 16-bit format, 578 x 256 words).

Usage: mkdt.py pattern OUT   (word = (block * 256 + word) * 5 + 0123, 16 bits)
       mkdt.py blank OUT     (an empty file: a new tape)
"""
import struct
import sys

kind, out = sys.argv[1], sys.argv[2]
with open(out, 'wb') as f:
    if kind == 'pattern':
        f.write(b''.join(struct.pack('<H', (i * 5 + 0o123) & 0xFFFF) for i in range(578 * 256)))
