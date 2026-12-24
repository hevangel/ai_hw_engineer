#!/usr/bin/env python3
"""Consistency checks for the transcribed iAPX 432 GDP R3.2 descriptor layouts.

Checks that every field lies inside its structure, that no two fields of a
structure overlap (except the documented Completed/TDO-AD alias, which is a
separate bit inside a field and so is not listed), and that the type-0 fault
table uses 2-bit LL and 4-bit EEEE values, and that
system-object AP slots and DP fields do not overlap and DP fields start on
even bytes (every documented DP field is 16-bit aligned). It also checks the
data operator fault table: every data operator in the 43201 opcode table has
an entry, mnemonics exist there, fault/note combinations are legal and each
operator's R/P marks are consistent. Fault areas (ch.12) must tile their
span without gaps or overlaps and match the size and position of the
corresponding system-object slot (ch.9). Exit status is nonzero on failure.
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
    dfaults = load("gdp_r32_data_faults.tsv")
    opc = SPEC.parent.parent / "intel_43201" / "spec" / "gdp_r32_opcodes.tsv"
    with open(opc) as f:
        ops = list(csv.DictReader((l for l in f if not l.startswith("#")),
                                  delimiter="\t"))
    data_ops = {o["mnemonic"] for o in ops if o["group"] != "OBJECT"}
    legal = {"None": {""}, "Domain Error": {""}, "Overflow": {"1", "2", "3"},
             "Underflow": {"1", "2", "3"}, "Inexact": {"4"}}
    rp = {}
    for d in dfaults:
        m = d["mnemonic"]
        if m not in data_ops:
            errors.append(f"data fault {m}: not a data operator mnemonic")
        if d["note"] not in legal.get(d["fault"], set()):
            errors.append(f"data fault {m}: bad fault/note "
                          f"{d['fault']}({d['note']})")
        if rp.setdefault(m, (d["r"], d["p"])) != (d["r"], d["p"]):
            errors.append(f"data fault {m}: inconsistent R/P marks")
        if d["fault"] == "Inexact" and d["r"] != "x":
            errors.append(f"data fault {m}: Inexact without rounding")
    for m in sorted(data_ops - set(rp)):
        errors.append(f"data operator {m}: no data fault entry")
    areas = {}
    for a in load("gdp_r32_fault_areas.tsv"):
        areas.setdefault(a["area"], []).append((int(a["first"]),
                                                int(a["last"]), a["field"]))
    for name, fl in areas.items():
        fl.sort()
        for (f0, l0, n0), (f1, l1, n1) in zip(fl, fl[1:]):
            if f1 != l0 + 1:
                errors.append(f"{name}: {n0} ends {l0}, {n1} starts {f1}")
    span = {n: (fl[0][0], fl[-1][1]) for n, fl in areas.items()}
    if span["fault_data_area"] != (0, 47):
        errors.append("fault_data_area is not 48 bytes")
    slot = {(o["object"], o["part"], o["field"]):
            (int(o["first"]), None if o["last"] == "-" else int(o["last"]))
            for o in objs}
    homes = [("processor_fault_access_area", "processor", "AP",
              "Processor Fault Access Area", 0),
             ("process_fault_access_area", "process", "AP",
              "Process Fault Access Area", 0),
             ("allocation_fault_area", "process", "DP",
              "Allocation Fault Area", 0),
             ("process_fault_restart_area", "carrier", "DP",
              "Process Fault Restart Area", 0),
             ("trace_control_data_area", "context", "DP",
              "Trace Control Data Area", 0),
             ("fault_data_area", "processor", "DP",
              "Processor Fault Data Area", 16),
             ("fault_data_area", "process", "DP",
              "Context Fault Data Area", 48),
             ("fault_data_area", "carrier", "DP",
              "Process Fault Data Area", 24)]
    for area, obj, part, field, base in homes:
        want = tuple(v + base for v in span[area])
        got = slot.get((obj, part, field))
        if got != want:
            errors.append(f"{obj} {field}: slot {got}, fault area {want}")
    for e in errors:
        print("FAIL:", e)
    print(f"{len(by)} structures, {len(rows)} fields, {len(faults)} type-0 "
          f"faults, {len(objs)} system-object fields, {len(dfaults)} data "
          f"fault rows for {len(rp)} operators, {len(areas)} fault areas, "
          f"{len(errors)} errors")
    return 1 if errors else 0


if __name__ == "__main__":
    sys.exit(main())
