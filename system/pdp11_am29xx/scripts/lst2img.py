#!/usr/bin/env python3
"""Extract the code of a MACRO-11 listing into a memory image.

Reads the location column (columns 9-14) and the octal words or bytes that
follow it on each listing line, optionally relocates them, and writes the
"addr word" image used by tb/sim_main.cpp. Used for DEC's PDP-11 Absolute
Loader (DEC-11-UABLA-A-LA, a position-independent program assembled at
017400), which is not stored in this repository; see scripts/run_ptload.sh.

Usage: python3 -I lst2img.py LISTING OUT.img [--reloc N] [--set ADDR=WORD]...
       [--start ADDR]
(all numbers octal; --set and --start take relocated addresses)
"""
import re
import sys


def parse(path, reloc):
    mem = {}
    for line in open(path, encoding="latin-1"):
        line = line.rstrip("\n")
        loc = line[8:14]
        # Numbered source lines only (not the symbol and section tables).
        if not line[:7].strip().isdigit() or not re.fullmatch(r"[0-7]{6}", loc):
            continue
        addr = int(loc, 8) + reloc
        for tok in line[14:].split():
            if re.fullmatch(r"[0-7]{6}", tok):
                if addr & 1:
                    raise SystemExit(f"{path}: word at odd address {addr:o}")
                mem[addr] = int(tok, 8) & 0xFF
                mem[addr + 1] = int(tok, 8) >> 8
                addr += 2
            elif re.fullmatch(r"[0-7]{3}", tok):
                mem[addr] = int(tok, 8) & 0xFF
                addr += 1
            else:
                break
    return mem


def main():
    args = sys.argv[1:]
    if len(args) < 2:
        print(__doc__)
        sys.exit(2)
    src, out = args[0], args[1]
    reloc, sets, start = 0, [], None
    i = 2
    while i < len(args):
        if args[i] == "--reloc":
            reloc = int(args[i + 1], 8)
        elif args[i] == "--set":
            a, w = args[i + 1].split("=")
            sets.append((int(a, 8), int(w, 8)))
        elif args[i] == "--start":
            start = int(args[i + 1], 8)
        else:
            raise SystemExit(f"unknown option {args[i]}")
        i += 2
    mem = parse(src, reloc)
    for a, w in sets:
        mem[a] = w & 0xFF
        mem[a + 1] = w >> 8
    words = {}
    for a, b in mem.items():
        words[a & ~1] = words.get(a & ~1, 0) | (b << (8 * (a & 1)))
    with open(out, "w") as f:
        for a in sorted(words):
            f.write(f"{a:06o} {words[a]:06o}\n")
        if start is not None:
            f.write(f"start {start:o}\n")
    print(f"{out}: {len(words)} words")


if __name__ == "__main__":
    main()
