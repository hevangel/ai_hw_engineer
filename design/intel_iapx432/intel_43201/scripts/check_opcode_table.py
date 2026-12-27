#!/usr/bin/env python3
"""Consistency checks for the transcribed iAPX 432 GDP R3.2 encoding tables.

The instruction stream is consumed least-significant bit first, so the class
codes, and the opcodes within each class, must form LSB-first prefix codes:
no code may be a proper suffix (as printed MSB..LSB) of another. Identical
encodings are allowed only for operations that are the same bit operation on
equal-width types (e.g. Move Short Ordinal / Move Short Integer) or for a
documented alias. Read LSB first, the opcodes of each class must also fill
the code space from zero without a gap. Mnemonics must be unique and description pages must not
decrease within an operator group. Exit status is nonzero on any failure.
"""
import csv, itertools, sys, pathlib
from fractions import Fraction

SPEC = pathlib.Path(__file__).resolve().parent.parent / "spec"
SHARED = ("Move", "Zero", "One", "Save", "Equal", "Not Equal",
          "Equal Zero", "Not Equal Zero")
TYPES = ("Short Ordinal", "Short Integer", "Ordinal", "Integer", "Short Real")


def load(name):
    with open(SPEC / name) as f:
        return list(csv.DictReader((l for l in f if not l.startswith("#")),
                                   delimiter="\t"))


def suffix_conflict(a, b):
    return a != b and (a.endswith(b) or b.endswith(a))


def shared_op(n1, n2):
    def strip(n):
        for t in TYPES:
            if n.endswith(" " + t):
                return n[: -len(t) - 1]
        return None
    s1, s2 = strip(n1), strip(n2)
    return s1 is not None and s1 == s2 and s1 in SHARED


def main():
    errors = []
    classes = load("gdp_r32_classes.tsv")
    for a, b in itertools.combinations(classes, 2):
        if a["class"] == b["class"] or suffix_conflict(a["class"], b["class"]):
            errors.append(f"class code clash: {a} / {b}")
    lens = {c["class"]: (c["order"], c["operand_lengths"].split("(")[0])
            for c in classes}

    ops = load("gdp_r32_opcodes.tsv")
    for o in ops:
        if o["class"] not in lens:
            errors.append(f"{o['operator']}: unknown class {o['class']}")
            continue
        order, ln = lens[o["class"]]
        if order != o["order"] or ln != o["operand_lengths"]:
            errors.append(f"{o['operator']}: class {o['class']} is "
                          f"order {order} {ln}, table says order "
                          f"{o['order']} {o['operand_lengths']}")
    byc = {}
    for o in ops:
        byc.setdefault(o["class"], []).append(o)
    for c, group in byc.items():
        nones = [o for o in group if o["opcode"] == "none"]
        if nones and len(group) > 1:
            errors.append(f"class {c}: opcode 'none' shares its class: "
                          + ", ".join(o["operator"] for o in group))
        for a, b in itertools.combinations(group, 2):
            x, y = a["opcode"], b["opcode"]
            if "none" in (x, y):
                continue
            if x == y:
                if not (shared_op(a["operator"], b["operator"])
                        or "alias of" in a["note"] or "alias of" in b["note"]):
                    errors.append(f"class {c} opcode {x}: "
                                  f"{a['operator']} / {b['operator']}")
            elif suffix_conflict(x, y):
                errors.append(f"class {c}: {a['operator']} {x} is not "
                              f"prefix-free with {b['operator']} {y}")
        end = Fraction(0)
        for x in sorted({o["opcode"][::-1] for o in group} - {"enon"}):
            start = Fraction(int(x, 2), 2 ** len(x))
            if start > end:
                errors.append(f"class {c}: unused codes before {x[::-1]}")
            end = start + Fraction(1, 2 ** len(x))
    seen, last_page = {}, {}
    for o in ops:
        mn = o["mnemonic"]
        if mn in seen:
            errors.append(f"mnemonic {mn} used by {seen[mn]} and {o['operator']}")
        seen[mn] = o["operator"]
        page = int(o["page"].split("-")[1])
        if page < last_page.get(o["group"], 0):
            errors.append(f"{o['operator']}: page {o['page']} out of order")
        last_page[o["group"]] = page
    for e in errors:
        print("FAIL:", e)
    print(f"{len(classes)} classes, {len(ops)} operator rows, "
          f"{len(errors)} errors")
    return 1 if errors else 0


if __name__ == "__main__":
    sys.exit(main())
