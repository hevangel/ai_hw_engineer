#!/usr/bin/env python3
"""Extract the code of a MACRO-10 listing into a PDP-10 memory image.

Used for DEC's KA10 diagnostics (MAINDEC-10-DAKAx), whose assembled
listings (.SEQ files of the KLAD pack) are not stored in this repository;
see scripts/run_diags.sh. Each numbered listing line with a location in
column 2 carries the assembled word in one of MACRO-10's print formats:

  OOO AA I XX YYYYYY      instruction (opcode, AC, indirect, index, Y)
  7 DDD FF I XX YYYYYY    I/O instruction (device code, function code)
  7 DDD F I XX YYYYYY     the same in the literal pool, as raw fields
                          (device code / 4, function code / 4)
  PP SS I XX YYYYYY       byte pointer
  LLLLLL<TAB>RRRRRR       halfwords
  CCC CCC CCC CCC CCC     ASCII, five 7-bit bytes, low bit 0
  SS SS SS SS SS SS       SIXBIT
  BBB NNNNNNNNNN          BYTE (7) followed by the remaining 29 bits

A location assembled twice keeps its last word, as the loader would.
Lines whose number carries MACRO-10 error letters (e.g. "6298Q") still
hold the assembled word and are kept.

Usage: python3 -I lst10img.py LISTING.seq OUT.img [--start ADDR]
       [--set ADDR=WORD]...          (octal)
Writes "addr word" octal pairs plus "start ADDR".
"""
import re
import sys

OCT = re.compile(r"[0-7]+")


def word_of(fields):
    """fields: the whitespace-separated octal groups after the location."""
    n = [len(f) for f in fields]
    v = [int(f, 8) for f in fields]
    if n == [3, 2, 1, 2, 6]:
        return v[0] << 27 | v[1] << 23 | v[2] << 22 | v[3] << 18 | v[4]
    if n == [1, 3, 2, 1, 2, 6] and v[0] == 7:
        return 7 << 33 | (v[1] >> 2) << 26 | (v[2] >> 2) << 23 | v[3] << 22 | v[4] << 18 | v[5]
    if n == [1, 3, 1, 1, 2, 6] and v[0] == 7:  # literal pool: raw fields
        return 7 << 33 | v[1] << 26 | v[2] << 23 | v[3] << 22 | v[4] << 18 | v[5]
    if n == [2, 2, 1, 2, 6]:  # byte pointer: position, size, I, X, Y
        return v[0] << 30 | v[1] << 24 | v[2] << 22 | v[3] << 18 | v[4]
    if n == [6, 6]:
        return v[0] << 18 | v[1]
    if n == [3] * 5:
        w = 0
        for c in v:
            w = w << 7 | c
        return w << 1
    if n == [2] * 6:
        w = 0
        for c in v:
            w = w << 6 | c
        return w
    if n == [3, 10]:
        return v[0] << 29 | v[1]
    raise ValueError(f"unknown word format {' '.join(fields)}")


def parse(path):
    mem = {}
    for raw in open(path, encoding="latin-1"):
        cols = raw.rstrip("\n").split("\t")
        if len(cols) < 3 or not re.fullmatch(r"\d+[A-Z]*", cols[0].strip()):
            continue
        loc = cols[1]
        if not re.fullmatch(r"[0-7]{6}", loc):
            continue
        # The word occupies column 3, or columns 3 and 4 for halfwords.
        fields = cols[2].split()
        if len(fields) == 1 and len(cols) > 3 and re.fullmatch(r"[0-7]{6}", cols[3]):
            fields.append(cols[3])
        if not fields or not all(OCT.fullmatch(f) for f in fields):
            continue  # labels, BLOCK, comments
        mem[int(loc, 8)] = word_of(fields) & (1 << 36) - 1
    return mem


def main():
    a = sys.argv[1:]
    if len(a) < 2:
        raise SystemExit(__doc__)
    mem = parse(a[0])
    start = None
    i = 2
    while i < len(a):
        if a[i] == "--start":
            start = int(a[i + 1], 8); i += 2
        elif a[i] == "--set":
            k, w = a[i + 1].split("=")
            mem[int(k, 8)] = int(w, 8); i += 2
        else:
            raise SystemExit(f"unknown option {a[i]}")
    with open(a[1], "w") as f:
        for addr in sorted(mem):
            f.write(f"{addr:06o} {mem[addr]:012o}\n")
        if start is not None:
            f.write(f"start {start:06o}\n")
    print(f"{a[1]}: {len(mem)} words")


if __name__ == "__main__":
    main()
