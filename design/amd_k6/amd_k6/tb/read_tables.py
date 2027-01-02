#!/usr/bin/env python3
"""Read the opcode tables of the data sheet for the decoder test: 10 to 12 of AMD 20695H, 14 to 17 of 21850J (K6-2).

usage: read_tables.py TEXT OUT [k6-2]      TEXT: pdftotext -layout of the data sheet

OUT gets one line per row: bytes, mod r/m pattern, decode type, operations.
Rows in FIX are corrected as listed in the specification (C4, C5).
"""
import re
import sys

OPS = {"alu", "alux", "load", "store", "limm", "branch", "float", "fload",
       "fstore", "meu", "mload", "mstore"}
HEX = r"[0-9A-F]{2}h"
ROW = re.compile(
    r"^ {0,3}(?P<name>[A-Z][A-Z0-9]*\b.*?) {2,}(?P<b1>%s)(?P<mid>.*?)"
    r"\b(?P<type>short|long|vector)\b(?P<ops>.*)$" % HEX)
MODRM = re.compile(r"\b(?:11|mm|xx)-(?:[01x]{3})-(?:[01x]{3})\b")


# Instruction name pattern: (bytes, mod r/m) in place of the printed ones; None: no such instruction
FIX = [
    (r"JB/JNAE short", "72", "-"),
    (r"LMSW mreg", "0F 01", "11-110-xxx"),
    (r"LMSW mem", "0F 01", "mm-110-xxx"),
    (r"FSTP mem80", "DB", "mm-111-xxx"),
    (r"PACKSSWB mmreg, mem", "0F 63", "mm-xxx-xxx"),
    (r"FDIVR ST\(0\), ST", "D8", "11-111-xxx"),
    (r"FDIVR ST\(I\), ST", "DC", "11-110-xxx"),
    (r"FSUBR ST\(0\), ST", "D8", "11-101-xxx"),
    (r"FSUBR ST\(i\), ST", "DC", "11-100-xxx"),
    (r"FABS", "D9 E1", "-"),
    (r"FCOMPP", "DE", "11-011-001"),
    (r"FST ST\(i\)", "DD", "11-010-xxx"),
    (r"PS[LR][LA][WDQ] mmreg, mem", None, "mm-xxx-xxx"),
    (r"PSRAQ", None, None),
]


def fix(row):
    for pattern, code, modrm in FIX:
        if re.match(pattern, row["name"]):
            if modrm is None:
                return None
            row["bytes"] = code.split() if code else row["bytes"]
            row["modrm"] = None if modrm == "-" else modrm
            if row["name"].startswith("PS") and "mem" in row["name"]:
                row["ops"] = ["mload", "meu"]
    return row


def main():
    tables, source = ((14, 15, 16, 17), "21850J tables 14 to 17") if "k6-2" in sys.argv[3:] else ((10, 11, 12), "20695H tables 10 to 12")
    rows, odd, table = [], [], None
    for number, line in enumerate(open(sys.argv[1], encoding="utf-8"), 1):
        head = re.match(r"^ *Table (\d+)\. ", line)
        if head and ". . ." not in line:
            table = int(head[1])
        if table not in tables:
            continue
        if not re.search(r"\b(short|long|vector)\b", line):
            continue
        m = ROW.match(line)
        if not m:
            odd.append((number, line.rstrip()))
            continue
        ops = [o.strip() for o in m["ops"].replace("*", " ").split(",")]
        ops = [o for o in ops if o]
        if any(o not in OPS for o in ops):
            odd.append((number, line.rstrip()))
            continue
        second = re.findall(HEX, m["mid"])
        modrm = MODRM.search(m["mid"])
        rows.append({"table": table, "name": m["name"].strip(),
                     "bytes": [m["b1"][:2]] + [b[:2] for b in second],
                     "modrm": modrm[0] if modrm else None,
                     "type": m["type"], "ops": ops})
    for t in tables:
        print("table", t, sum(r["table"] == t for r in rows), "rows")
    print(len(odd), "lines not understood")
    for number, line in odd:
        print(number, re.sub(" +", " ", line))
    limits = {"short": 2, "long": 4, "vector": 0}
    for r in rows:
        if len(r["ops"]) > limits[r["type"]]:
            print("too many operations:", r)
    seen = {}
    for r in rows:
        key = (tuple(r["bytes"]), r["modrm"])
        if key in seen and seen[key]["name"].split()[0] != r["name"].split()[0]:
            print("same encoding:", seen[key]["name"], "|", r["name"], key)
        seen.setdefault(key, r)

    rows = [r for r in map(fix, rows) if r]
    with open(sys.argv[2], "w") as out:
        out.write("# AMD %s with corrections, made by read_tables.py\n" % source)
        for r in rows:
            out.write(" | ".join([" ".join(r["bytes"]), r["modrm"] or "-", r["type"],
                                  " ".join(r["ops"]) or "-", r["name"]]) + "\n")


main()
