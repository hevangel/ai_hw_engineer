#!/usr/bin/env python3
"""Consistency checks for the transcribed iAPX 432 GDP R3.2 descriptor layouts.

Checks that every field lies inside its structure, that no two fields of a
structure overlap (except the documented Completed/TDO-AD alias, which is a
separate bit inside a field and so is not listed), and that the type-0 fault
table uses 2-bit LL and 4-bit EEEE values, and that
system-object AP slots and DP fields do not overlap and DP fields start on
even bytes (every documented DP field is 16-bit aligned). Exit status is nonzero on failure.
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
    objs = load("gdp_r32_system_objects.tsv")
    parts = {}
    for o in objs:
        first = int(o["first"])
        last = None if o["last"] == "-" else int(o["last"])
        if last is not None and last < first:
            errors.append(f"{o['object']}.{o['field']}: last < first")
        if o["note"].startswith("area:"):
            continue
        parts.setdefault((o["object"], o["part"]), []).append(
            (o["field"], first, last))
    for (obj, part), fields in parts.items():
        for (a, af, al), (b, bf, bl) in itertools.combinations(fields, 2):
            al = 1 << 30 if al is None else al
            bl = 1 << 30 if bl is None else bl
            if af <= bl and bf <= al:
                errors.append(f"{obj} {part}: {a} overlaps {b}")
        if part == "DP" and any(f[1] % 2 for f in fields):
            errors.append(f"{obj} DP: field at an odd byte offset")
    for e in errors:
        print("FAIL:", e)
    print(f"{len(by)} structures, {len(rows)} fields, {len(faults)} type-0 "
          f"faults, {len(objs)} system-object fields, {len(errors)} errors")
    return 1 if errors else 0


if __name__ == "__main__":
    sys.exit(main())
