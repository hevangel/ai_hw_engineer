#!/usr/bin/env python3
"""Consistency checks for the GDP R3.2 IPC table.

The flush column of each requalify message must equal the set reachable from
its cache along the arrows of Figure 6-1 (transcribed below). The codes must
be 0..14, and the mode values must match the Dispatching Mode encoding of the
processor status word, which comes from a different chapter (p.9-31).
Exit status is nonzero on failure.
"""
import csv, pathlib, sys

SPEC = pathlib.Path(__file__).resolve().parent.parent / "spec"
# Figure 6-1 arrows, read from the page image.
ARROWS = {"processor": ["process", "object_table"], "process": ["context"],
          "object_table": ["data_object"], "context": ["data_object"],
          "data_object": []}
# IPC code -> cache whose flush it triggers. 2 and 6 are given in words in
# Table 6-1 and happen to equal the process and processor closures.
ROOT = {7: "processor", 8: "process", 5: "object_table", 9: "context",
        10: "data_object", 2: "process", 6: "processor"}


def load(name):
    with open(SPEC / name) as f:
        return list(csv.DictReader((l for l in f if not l.startswith("#")),
                                   delimiter="\t"))


def reach(c):
    out = {c}
    for n in ARROWS[c]:
        out |= reach(n)
    return out


def main():
    errors = []
    ipcs = load("gdp_r32_ipcs.tsv")
    if [int(r["code"]) for r in ipcs] != list(range(15)):
        errors.append("codes are not 0..14 in order")
    note = next(r["note"] for r in load("gdp_r32_formats.tsv")
                if (r["structure"], r["field"]) ==
                ("processor_status", "dispatching_mode"))
    modes = {}
    for item in note.split(","):
        code, name = item.split()[:2]
        modes[name] = code
    seen = set()
    for r in ipcs:
        code = int(r["code"])
        if (r["ip"] == "yes") != (code <= 7):
            errors.append(f"IPC {code}: IP applicability")
        if code in ROOT:
            want = reach(ROOT[code])
            if set(r["flushes"].split(",")) != want:
                errors.append(f"IPC {code}: flushes {r['flushes']}, "
                              f"Figure 6-1 gives {sorted(want)}")
        elif r["flushes"] != ("unstated" if code >= 11 else "none"):
            errors.append(f"IPC {code}: unexpected flush {r['flushes']}")
        if code >= 11:
            name = r["name"].split()[1].lower()
            seen.add(name)
            if modes.get(name) != r["mode"]:
                errors.append(f"IPC {code}: mode {r['mode']}, processor "
                              f"status gives {modes.get(name)}")
        elif r["mode"] != "-":
            errors.append(f"IPC {code}: mode on a non-mode message")
    if seen != set(modes):
        errors.append(f"modes {sorted(seen)} vs {sorted(modes)}")
    for e in errors:
        print("FAIL:", e)
    print(f"{len(ipcs)} IPCs, {len(ROOT)} flush sets, {len(seen)} "
          f"dispatching modes, {len(errors)} errors")
    return 1 if errors else 0


if __name__ == "__main__":
    sys.exit(main())
