#!/usr/bin/env python3
"""Read the opcode tables 10 to 12 of AMD 20695H into JSON for the decoder test.

usage: read_tables.py TEXT OUT      TEXT: pdftotext -layout of the data sheet
"""
import json
import re
import sys

OPS = {"alu", "alux", "load", "store", "limm", "branch", "float", "fload",
       "fstore", "meu", "mload", "mstore"}
HEX = r"[0-9A-F]{2}h"
ROW = re.compile(
    r"^ {0,3}(?P<name>[A-Z][A-Z0-9]*\b.*?) {2,}(?P<b1>%s)(?P<mid>.*?)"
    r"\b(?P<type>short|long|vector)\b(?P<ops>.*)$" % HEX)
MODRM = re.compile(r"\b(?:11|mm|xx)-(?:[01x]{3})-(?:[01x]{3})\b")


def main():
    rows, odd, table = [], [], None
    for number, line in enumerate(open(sys.argv[1], encoding="utf-8"), 1):
        head = re.match(r"^ *Table (\d+)\. ", line)
        if head and ". . ." not in line:
            table = int(head[1])
        if table not in (10, 11, 12):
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
    json.dump(rows, open(sys.argv[2], "w"), indent=0)
    for t in (10, 11, 12):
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


main()
