#!/usr/bin/env python3
"""Reads OPT tables 19 to 24 (22007J) from the text of the PDF into decode_table.txt.

usage: read_tables.py TEXT [TEXT-OF-REV-D] > decode_table.txt        TEXT: made with pdftotext -layout

A line of the result: opcode bytes | mod r/m pattern | path | pipes | latency | mnemonic
With revision D (August 1999, Model 1 only) as second file, its tables 11 to 16 are compared for path and pipes.
"""
import re
import sys

HEX = r"[0-9A-F]{2}h"
ROW = re.compile(r"^\s*(?P<name>\S.*?)\s+(?P<b>%s(?:,?\s+%s)*)\s+(?P<m>(?:11|mm|xx)-[01x]{3}-?[01x]{2,3})?\s*"
                 r"(?P<path>DirectPath|VectorPath)\s*(?P<rest>.*)$" % (HEX, HEX))
PIPES = ("FADD", "FMUL", "FSTORE")

# Misprints, by mnemonic and printed bytes (specification 7.3): new bytes and pattern
FIX = {
    ("JMP far mem32 (indirect)", "EF"): ("FF", "mm-101-xxx"),
    ("LMSW mreg16", "0F 01"): ("0F 01", "11-110-xxx"),
    ("LMSW mem16", "0F 01"): ("0F 01", "mm-110-xxx"),
    ("XADD mreg8, reg8", "0F C0"): ("0F C0", "11-xxx-xxx"),
    ("XADD mem8, reg8", "0F C0"): ("0F C0", "mm-xxx-xxx"),
    ("XADD mreg16/32, reg16/32", "0F C1"): ("0F C1", "11-xxx-xxx"),
    ("XADD mem16/32, reg16/32", "0F C1"): ("0F C1", "mm-xxx-xxx"),
    ("FSTP [mem80real]", "D9"): ("DB", "mm-111-xxx"),
    ("FDIVR ST, ST(i)", "D8"): ("D8", "11-111-xxx"),
    ("FDIVR ST(i), ST", "DC"): ("DC", "11-110-xxx"),
    ("FSUBR ST, ST(i)", "D8"): ("D8", "11-101-xxx"),
    ("FSUBR ST(i), ST", "DC"): ("DC", "11-100-xxx"),
    ("CALL mem16:16/32", "FF"): ("FF", "mm-011-xxx"),
    # Printed as a register, with the pattern of memory. A far jump has no register form
    ("JMP far mreg32 (indirect)", "FF"): None,
}
FIX_PIPES = {("FSTP [mem32real]", "D9"): "FSTORE", ("FSTP [mem64real]", "DD"): "FSTORE"}


def read(path, tables, fix):
    rows, table = [], None
    for number, line in enumerate(open(path, encoding="utf-8"), 1):
        head = re.match(r"^\s*Table (\d+)\. ", line)
        if head and ". . ." not in line:
            table = int(head[1])
        if table not in tables or not re.search(r"\b(Direct|Vector)Path\b", line):
            continue
        m = ROW.match(line)
        if not m:
            print("%s:%d not understood: %s" % (path, number, line.strip()), file=sys.stderr)
            continue
        name = " ".join(m["name"].split())
        codes = " ".join(re.findall(r"[0-9A-F]{2}(?=h)", m["b"]))
        if re.fullmatch(HEX, name):             # a row without its mnemonic
            assert (name, codes) == ("0Fh", "43"), line
            name, codes = "CMOVAE/CMOVNB/CMOVNC reg16/32, mem16/32", "0F 43"
        pattern = m["m"] or "-"
        if pattern != "-":                      # the last digits are sometimes missing
            digits = pattern.replace("-", "")
            digits = digits.ljust(8, "x")
            pattern = "%s-%s-%s" % (digits[:2], digits[2:5], digits[5:])
        rest = m["rest"].split()
        pipes = rest[0] if rest and rest[0].split("/")[0] in PIPES else "-"
        latency = next((w for w in rest if re.match(r"^[\d~]", w)), "-") if fix else "-"
        if fix and (name, codes) in FIX:
            new = FIX[name, codes]
            if new is None:
                continue
            codes, pattern = new
        if fix:
            pipes = FIX_PIPES.get((name, codes), pipes)
        rows.append((codes, pattern, m["path"][:6].lower(), pipes, latency, name))
    return rows


def main():
    rows = read(sys.argv[1], range(19, 25), True)
    print("# Made by read_tables.py from OPT (22007J) tables 19 to 24, with the corrections of specification 7.3")
    print("# opcode | mod r/m | path | pipes | latency | mnemonic")
    for row in dict.fromkeys(rows):
        print(" | ".join(row))
    print(len(rows), "rows", file=sys.stderr)
    if len(sys.argv) > 2:
        key = lambda n: re.sub(r"\W", "", n).lower()
        old = {}
        for codes, pattern, path, pipes, _, name in read(sys.argv[2], range(11, 17), False):
            old.setdefault(key(name), set()).add((path, pipes))
        new = {}
        for codes, pattern, path, pipes, _, name in read(sys.argv[1], range(19, 25), False):
            new.setdefault(key(name), set()).add((path, pipes))
        same = [n for n in new if new[n] == old.get(n)]
        print(len(same), "mnemonics agree with revision D", file=sys.stderr)
        for n in sorted(set(new) | set(old)):
            if n not in same:
                print("  J %s   D %s   %s" % (new.get(n), old.get(n), n), file=sys.stderr)


main()
