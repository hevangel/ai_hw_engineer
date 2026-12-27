#!/usr/bin/env python3
"""Convert a PDP-11 absolute loader tape (.load/.lda) to the bench image.

Blocks: 001 000, byte count (16-bit, little endian, header included),
load address, data bytes, checksum. A block of count 6 ends the tape; its
address is the start address (odd: no start).
Usage: abs2img.py TAPE IMAGE
"""
import sys


def main():
    data = open(sys.argv[1], 'rb').read()
    mem = {}
    start = None
    i = 0
    while i < len(data):
        if data[i] != 1:
            i += 1
            continue
        if i + 6 > len(data) or data[i + 1] != 0:
            raise SystemExit('bad block header at %d' % i)
        count = data[i + 2] | data[i + 3] << 8
        addr = data[i + 4] | data[i + 5] << 8
        body = data[i + 6:i + count]
        csum = sum(data[i:i + count + 1]) & 0xff
        # The final block may lack its checksum byte (m792low.load does).
        if i + count < len(data) and csum != 0:
            raise SystemExit('checksum error in block at %d' % i)
        if count == 6:
            if not addr & 1:
                start = addr
            break
        for k, b in enumerate(body):
            mem[addr + k] = b
        i += count + 1
    words = {}
    for a, b in mem.items():
        w = words.get(a & ~1, 0)
        words[a & ~1] = w | (b << 8 if a & 1 else b)
    with open(sys.argv[2], 'w') as fo:
        for a in sorted(words):
            fo.write('%06o %06o\n' % (a, words[a]))
        if start is not None:
            fo.write('start %06o\n' % start)


if __name__ == '__main__':
    main()
