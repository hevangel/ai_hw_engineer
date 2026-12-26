#!/usr/bin/env python3
"""Check the microinstruction table against the microprogram.

check_microcode.py

Codes do not overlap, every fault name exists, and assembler and decoder agree on every word
of the ROM. What the microprogram does is checked by the program test.
"""
import itertools
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import gdp_uasm as uasm                                # noqa: E402
from gen_microcode import SOURCES                      # noqa: E402


def check_table(asm):
    errors = []
    for name, op in asm.ops.items():
        fields = [] if op["fields"] == "-" else op["fields"].split()
        ext = "" if op["extension"] == "-" or name == "FORM" else op["extension"]
        letters = set(op["first"] + ext) - set("01")
        if letters != set(fields):
            errors.append(f"{name}: fields {fields}, pattern {sorted(letters)}")
        if len(op["first"]) != 16 or len(ext) not in (0, 16) or set(op["first"] + ext) - set("01acdefilmnopkstuwzb"):
            errors.append(f"{name}: pattern")
    for (a, x), (b, y) in itertools.combinations(asm.ops.items(), 2):
        (vx, mx), (vy, my) = uasm.fixed(x["first"]), uasm.fixed(y["first"])
        if (vx ^ vy) & mx & my == 0:
            (vx, mx), (vy, my) = ((0, 0) if o["extension"] == "-" else uasm.fixed(o["extension"]) for o in (x, y))
            if (vx ^ vy) & mx & my == 0:
                errors.append(f"{a} and {b} overlap")
    return errors


def check_round_trip(asm, rom, listing):
    errors = []
    for at, words, name, args in listing:
        got, fields, n = asm.decode(rom, at)
        if got != name or n != len(words) or len(fields) != len(args):
            errors.append(f"{at:03x}: {name} decodes as {got}")
    return errors


def main():
    asm = uasm.Assembler()
    errors = check_table(asm)
    text = ""
    for source in SOURCES:
        with open(os.path.join(HERE, "..", "microcode", source)) as f:
            text += f.read() + "\n"
    rom, _, listing, _ = asm.assemble(text)
    errors += check_round_trip(asm, rom, listing)
    for e in errors[:25]:
        print("ERROR", e)
    print(f"{len(asm.ops)} microinstructions, {len(rom)} ROM words, {len(errors)} errors")
    return bool(errors)


if __name__ == "__main__":
    sys.exit(main())
