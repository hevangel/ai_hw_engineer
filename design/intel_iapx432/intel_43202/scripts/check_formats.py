#!/usr/bin/env python3
"""Consistency checks for the transcribed iAPX 432 GDP R3.2 descriptor layouts.

Checks that every field lies inside its structure, that no two fields of a
structure overlap (except the documented Completed/TDO-AD alias, which is a
separate bit inside a field and so is not listed), and that the type-0 fault
table uses 2-bit LL and 4-bit EEEE values. Exit status is nonzero on failure.
"""
import csv, itertools, pathlib, sys

SPEC = pathlib.Path(__file__).resolve().parent.parent / "spec"


def load(name):
    with open(SPEC / name) as f:
        return list(csv.DictReader((l for l in f if not l.startswith("#")),
                                   delimiter="\t"))


def main():
    errors = []
    rows = load("gdp_r32_formats.tsv")
    by = {}
    for r in rows:
        msb, lsb, w = int(r["msb"]), int(r["lsb"]), int(r["width"])
        if not 0 <= lsb <= msb < w:
            errors.append(f"{r['structure']}.{r['field']}: bits {msb}:{lsb} "
                          f"outside width {w}")
        by.setdefault(r["structure"], []).append((r["field"], msb, lsb))
    for s, fields in by.items():
        names = [f[0] for f in fields]
        if len(set(names)) != len(names):
            errors.append(f"{s}: duplicate field names")
        for (a, am, al), (b, bm, bl) in itertools.combinations(fields, 2):
            if al <= bm and bl <= am:
                errors.append(f"{s}: {a} {am}:{al} overlaps {b} {bm}:{bl}")
    faults = load("gdp_r32_faults.tsv")
    for f in faults:
        if len(f["ll"]) != 2 or len(f["eeee"]) != 4 or \
                set(f["ll"] + f["eeee"]) - {"0", "1"}:
            errors.append(f"fault {f['fault']}: bad encoding")
    for e in errors:
        print("FAIL:", e)
    print(f"{len(by)} structures, {len(rows)} fields, {len(faults)} type-0 "
          f"faults, {len(errors)} errors")
    return 1 if errors else 0


if __name__ == "__main__":
    sys.exit(main())
