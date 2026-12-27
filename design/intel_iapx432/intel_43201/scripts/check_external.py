#!/usr/bin/env python3
"""Compare the GDP R3.2 encoding tables with two third-party transcriptions.

Usage: check_external.py --adapx DIR --image-builder DIR
  https://github.com/syunnPC/adapx                 @ b8afde0
  https://github.com/brouhaha/iapx432-image-builder @ 5030287
The files are only read as text; no third-party code is built or run.

Both sources were transcribed from Intel 171860-004, as ours was. Agreement
rules out copying errors on our side. It cannot settle a contradiction in
the manual. Known disagreements are listed in KNOWN with their ledger entry.
Exit status is nonzero on any other mismatch.
"""
import argparse, csv, pathlib, re, sys

SPEC = pathlib.Path(__file__).resolve().parent.parent / "spec"
BITS = {"b": 8, "db": 16, "w": 32, "dw": 64, "ew": 80}
# Operators where AdaPX uses the chapter 11 opcode and we use chapter 10 (A1).
KNOWN = {"SEND", "RECEIVE", "DELAY_PRCS", "SEND_PRCS", "SET_PRCS_MODE"}
# The image builder gives this class as w,db,dw. Page 11-2 prints w,db,db
# (page image checked), which also fits its only operator, MIR_SI.
XML_SLIPS = {"110011": [32, 16, 64]}


def load(name):
    with open(SPEC / name) as f:
        return list(csv.DictReader((l for l in f if not l.startswith("#")),
                                   delimiter="\t"))


def norm(mnemonic):
    return re.sub(r"[^A-Z0-9]", "_", mnemonic.upper())


def widths(lengths):
    return [BITS[x] for x in lengths.split("(")[0].split(",") if x in BITS]


def check_adapx(root, classes, ops, errors):
    src = (root / "core/src/gdp_operators.adb").read_text()
    spec = (root / "core/src/gdp_operators.ads").read_text()
    enum = re.search(r"type Operator_Id is\s*\((.*?)\);", spec, re.S).group(1)
    order = re.findall(r"\w+", re.sub(r"--.*", "", enum))
    theirs = {}
    owner = {}
    for code, n, w, first, last in re.findall(
            r"\(\(2#([01]+)#, \d, (\d), \[([\d, ]+)\], \w+\),\s*(\w+),\s*"
            r"(\w+)\)", src):
        theirs[code] = [int(x) for x in w.split(",") if int(x)]
        for name in order[order.index(first):order.index(last) + 1]:
            owner[name] = code
    ours = {c["class"]: widths(c["operand_lengths"]) for c in classes}
    if ours != theirs:
        errors.append(f"adapx classes: {set(ours) ^ set(theirs)} or operand "
                      f"widths {[c for c in ours if theirs.get(c) != ours[c]]}")
    codes = {}
    for name, bits, length in re.findall(
            r"(\w+)\s*=> \((?:2#)?([01]+)#?, (\d)\)", src):
        codes[name] = "none" if length == "0" else bits
        if length != "0" and len(bits) != int(length):
            errors.append(f"adapx {name}: malformed opcode row")
    mnem = dict(re.findall(r"when (\w+)\s*=>\s*return \"(\w+)\"", src))
    table = {norm(m): (owner[n], codes[n]) for n, m in mnem.items()}
    keys = {}
    for o in ops:
        keys.setdefault((o["class"], o["opcode"]), set()).add(
            norm(o["mnemonic"]))
    known = set()
    for key, names in keys.items():
        hit = names & set(table)
        if not hit:
            errors.append(f"adapx has no operator for {key} {sorted(names)}")
        for m in hit:
            if table[m] != key:
                if m in KNOWN:
                    known.add(m)
                else:
                    errors.append(f"adapx {m}: {table[m]}, ours {key}")
    mine = set().union(*keys.values())
    errors += [f"adapx-only operator {m}" for m in sorted(set(table) - mine)]
    if known != KNOWN:
        errors.append(f"known A1 disagreements changed: {known ^ KNOWN}")
    return len(theirs), len(table), len(known)


def check_xml(root, classes, ops, errors):
    # The file has typos in tag attributes, so it is not parsed as strict XML.
    text = (root / "iapx432-3.2.xml").read_text()
    def section(name):
        return re.search(rf'<enumeration name="{name}".*?</enumeration>',
                         text, re.S).group(0)
    cls = re.findall(r'operands="([^"]*)"\s+encoding="0b([01]+)"',
                     section("instruction_class"))
    if {c for _, c in cls} != {c["class"] for c in classes}:
        errors.append("image-builder class codes differ")
    ours = {c["class"]: widths(c["operand_lengths"]) for c in classes}
    for o, c in cls:
        if widths(o) not in (ours.get(c), XML_SLIPS.get(c)):
            errors.append(f"image-builder class {c}: {o}, ours {ours.get(c)}")
    fmt = dict(re.findall(r'operands="([^"]*)"\s+encoding="0b([01]+)"',
                          section("instruction_format")))
    mine = {}
    for row in re.findall(r"^\| [123] \|.*\|$",
                          (SPEC / "spec.md").read_text(), re.M):
        f = [x.strip() for x in row.strip("|").split("|")]
        if len(f) == 6 and re.fullmatch("[01]+", f[5]):
            mine[",".join(x for x in f[1:4] if x != "–")] = f[5]
    if len(mine) != 23 or fmt != mine:
        errors.append(f"image-builder formats: {set(fmt.items()) ^ set(mine.items())}")
    by_name = {re.sub(r"\W", "_", o["operator"].lower()): o for o in ops}
    n = 0
    for name, code in re.findall(r'name="(\w+)"\s+operands="[^"]*"\s+'
                                 r'encoding="(?:0b)?([01]*)"',
                                 section("instruction_opcode")):
        o = by_name.get(name)
        if o is None:
            errors.append(f"image-builder operator {name} not in our table")
        elif (code or "none") != o["opcode"]:
            errors.append(f"image-builder {name}: {code}, ours {o['opcode']}")
        n += 1
    return len(cls), len(fmt), n


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--adapx", type=pathlib.Path, required=True)
    ap.add_argument("--image-builder", type=pathlib.Path, required=True)
    a = ap.parse_args()
    errors = []
    classes = load("gdp_r32_classes.tsv")
    ops = load("gdp_r32_opcodes.tsv")
    x = check_adapx(a.adapx, classes, ops, errors)
    y = check_xml(a.image_builder, classes, ops, errors)
    for e in errors:
        print("FAIL:", e)
    print(f"adapx: {x[0]} classes, {x[1]} operators, {x[2]} known "
          f"disagreements (A1); image-builder: {y[0]} classes, {y[1]} "
          f"formats, {y[2]} operators; {len(errors)} errors")
    return 1 if errors else 0


if __name__ == "__main__":
    sys.exit(main())
