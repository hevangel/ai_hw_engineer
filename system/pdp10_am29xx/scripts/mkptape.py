#!/usr/bin/env python3
"""Make a READ IN paper tape (RIM10 block) from an assembled image.

The tape starts with a pointer word -n,,a-1, then n words for locations a
through a+n-1 in binary frames (eighth hole punched, six bits each, high
bits first). The image's words from its lowest to its highest address are
followed by JRST to the start address, which READ IN stores last and starts
at (SIMH ptr_boot).

Optional tail data follows the block: --spare puts one binary word (the
read that READ IN leaves in progress takes it), --text its bytes as ASCII
frames, --words its octal words as binary frames, with a blank frame before
each word (binary mode skips it).

Usage: mkptape.py IMAGE TAPE [--spare] [--text STRING] [--words W,W,...]
"""
import sys

M36 = (1 << 36) - 1


def frames(word):
    return bytes(0o200 | ((word >> s) & 0o77) for s in (30, 24, 18, 12, 6, 0))


def main(argv):
    image, tape = argv[1], argv[2]
    text, words, spare = "", [], False
    i = 3
    while i < len(argv):
        if argv[i] == "--spare":
            spare = True
            i += 1
            continue
        if argv[i] == "--text":
            text = argv[i + 1].encode().decode("unicode_escape")
        elif argv[i] == "--words":
            words = [int(w, 8) for w in argv[i + 1].split(",") if w]
        else:
            raise SystemExit(f"unknown option {argv[i]}")
        i += 2
    mem, start = {}, None
    for line in open(image):
        f = line.split()
        if f and f[0] == "start":
            start = int(f[1], 8)
        elif len(f) == 2:
            mem[int(f[0], 8)] = int(f[1], 8)
    lo, hi = min(mem), max(mem)
    block = [mem.get(a, 0) for a in range(lo, hi + 1)] + [(0o254 << 27) | start]
    n = len(block)
    out = bytearray(frames(((-n & 0o777777) << 18) | ((lo - 1) & 0o777777)))
    for w in block:
        out += frames(w)
    if spare:
        out += frames(0o777777777777)
    out += text.encode("latin-1")
    for w in words:
        out += b"\0" + frames(w & M36)
    open(tape, "wb").write(bytes(out))
    print(f"{tape}: {n} words at {lo:o}, start {start:o}, {len(out)} frames")


if __name__ == "__main__":
    main(sys.argv)
