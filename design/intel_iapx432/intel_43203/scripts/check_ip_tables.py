#!/usr/bin/env python3
"""Consistency checks for the 43203 Release 2.0/2.1 tables.

Relations are checked between tables transcribed from different parts of
171863-003 (function pages, Appendix A, Appendix C, Appendix E), against the
constants of Intel's sample program in Appendix F, and against the GDP
Release 3.2 tables where the two manuals describe the same thing. Known
contradictions are listed here; a new one, or one that disappears, fails.
"""
import csv, pathlib, re, sys

SPEC = pathlib.Path(__file__).resolve().parent.parent / "spec"
GDP = SPEC.parent.parent / "intel_43202" / "spec"
SYSTYPE = {"object table directory": 2, "context": 4, "process": 5,
           "processor": 6, "port": 7, "carrier": 8,
           "communication segment": 10, "descriptor control object": 11}
# Printed as type 00101 (process) on p.C-7; pp.C-9, C-10 print 00110. Ledger I11.
TS_KNOWN = {("Processor Binding and Qualification", "Processor AD"),
            ("Processor Binding and Qualification", "Processor DS")}
# Faults named alike in both releases with a different encoding.
R32_KNOWN = {"Carrier Queued Fault", "Process Level Objects Lock Fault",
             "Race Condition Fault"}
errors = []


def check(ok, msg):
    if not ok:
        errors.append(msg)


def load(path):
    with open(path) as f:
        return list(csv.DictReader((l for l in f if not l.startswith("#")),
                                   delimiter="\t"))


def functions(rows, cw):
    logical = [int(r["code"], 16) for r in rows if "L" in r["mode"]]
    check(sorted(logical) == [c for c in range(0x1C) if c != 0x0D],
          "logical function codes are not 00-1B without 0D")
    check(sorted({int(r["code"], 16) for r in rows if "P" in r["mode"]})
          == [0, 1, 2, 3], "physical function codes are not 00-03")
    slots = cw["Operands"]
    for r in rows:
        code = int(r["code"], 16)
        check(int(r["opid_page"]) == code + 3, f"{r['name']}: page ID is not code+3")
        check(int(r["opid_table"]) == code, f"{r['name']}: table ID is not the code")
        idx = [] if r["operands"] == "-" else \
            [int(o.split(":")[0]) for o in r["operands"].split(";")]
        check(idx == sorted(set(idx)), f"{r['name']}: operand order")
        check(all(slots[0] + i <= slots[1] for i in idx),
              f"{r['name']}: operand outside the operand area")
    # Function pages print hex byte offsets; Appendix A prints double bytes.
    for field, off in (("Process Selection Index", 0x0C), ("Function State", 0x0E),
                       ("Function Code", 0x10), ("Operands", 0x12), ("Results", 0x20)):
        check(cw[field][0] * 2 == off, f"{field}: byte offset is not {off:02X}H")
    check(cw["Operands"][1] * 2 == 0x1E and cw["Results"][1] * 2 + 1 == 0x33,
          "operand or result area end")


def objects(rows):
    layout = {}
    for r in rows:
        layout.setdefault((r["object"], r["part"]), []).append(r)
    size = {}
    for key, fields in layout.items():
        nxt = 0
        for r in fields:
            check(nxt is not None and int(r["first"]) == nxt,
                  f"{key}: gap or overlap at {r['field']}")
            nxt = None if r["last"] == "-" else int(r["last"]) + 1
        size[key[0], key[1]] = nxt
    cw = {r["field"]: (int(r["first"]), int(r["last"]))
          for r in layout["control_window", "DS"]}
    n = lambda f: f[1] - f[0] + 1
    info = size["fault_information", "DS"]
    check(info == 13, "fault information area is not 13 double bytes (p.C-1)")
    check(n(cw["Processor Fault Information"]) == info, "processor fault area size")
    for r in layout["process", "DS"]:
        if "Fault Information" in r["field"]:
            check(int(r["last"]) - int(r["first"]) + 1 == info, f"{r['field']} size")
    check(n(cw["Map Entries"]) == 5 * size["map_entry", "DS"], "five map entries")
    check(n(cw["Mapping Fault Information"]) == 5 * size["map_fault", "DS"],
          "five map faults")
    asd = {r["field"]: r for r in layout["processor", "AS"]}
    check(int(asd["Processor Object"]["first"]) * 4 == 28,
          "processor object AD is not at byte displacement 28 (p.G-2)")
    ctx = {r["field"]: int(r["first"]) for r in layout["context", "AS"]}
    check([ctx["Context"]] + [ctx[f"Entered Access Segment {i}"] for i in (1, 2, 3)]
          == [4, 5, 6, 7], "entered access segments are not slots 4-7 (p.2-9)")
    return cw, ctx


def formats(rows):
    s = {}
    for r in rows:
        s.setdefault(r["structure"], {})[r["field"]] = (int(r["msb"]), int(r["lsb"]))
        check(15 >= int(r["msb"]) >= int(r["lsb"]) >= 0, f"{r['structure']}.{r['field']}")
    for name, fields in s.items():
        used = [b for m, l in fields.values() for b in range(l, m + 1)]
        check(len(used) == len(set(used)), f"{name}: overlapping fields")
        if not name.startswith("fault_code"):
            check(len(used) == 16, f"{name}: fields do not fill the double byte")
    return s


def get(fmt, value, field):
    m, l = fmt[field]
    return value >> l & ((1 << (m - l + 1)) - 1)


def sample_program(s, ctx):
    """Constants of the Appendix F program, pp.F-5 to F-9."""
    sel = s["access_selector"]
    # name, literal, context access segment slot stated in the comments
    for name, lit, slot in (("message", 0b001100, ctx["Message"]),
                            ("request port", 0b100100, 9), ("reply port", 0b101000, 10),
                            ("dispatching port", 0b101100, 11),
                            ("processor carrier", 0b110000, 12)):
        check(get(sel, lit, "Entered Access Segment") == 0 and
              get(sel, lit, "Access Descriptor Index") == slot, f"App. F {name}")
    es = s["entry_state"]
    opened, closed = 0b0000101, 0b0000100
    check(get(es, opened, "Map Valid") == 1 and get(es, closed, "Map Valid") == 0 and
          get(es, opened, "Transfer Direction") == 1 and
          get(es, opened, "Transfer Mode") == 0, "App. F entry state")
    check(0x10000 - 0b1111110000000000 == 1024, "App. F mask")
    fs = s["function_state"]
    check(get(fs, 0x20, "RECEIVE Completion State") == 1 and
          get(fs, 0x10, "SEND Completion State") == 1 and
          get(fs, 0x0F, "Function Completion State") == 15, "App. F function state")


def faults(rows, names):
    groups = {r["owner"] for r in rows if r["scope"] != "op"}
    check({r["owner"] for r in rows if r["scope"] == "op"} ==
          {n for n in names if "PHYSICAL SEGMENT" not in n},
          "functions with fault lists differ from the function table")
    gdp = {r["fault"]: f"{r['ll']} {r['eeee']}" for r in load(GDP / "gdp_r32_faults.tsv")}
    found, differ, same = set(), set(), 0
    for r in rows:
        t, e = r["type"], r["encoding"]
        m = re.fullmatch(r"<(.+?)>(?: \((.+)\))?", r["item"])
        if m:
            check(m[1] in groups | {"Entered Access Segment Qualification"},
                  f"unknown group {m[1]}")
        if t == "FF":
            check(re.fullmatch(r"[01]{2} [01]{4}", e), f"{r['item']}: encoding {e}")
            if r["item"] in gdp:
                if gdp[r["item"]] == e:
                    same += 1
                else:
                    differ.add(r["item"])
        elif t == "TS":
            check(re.fullmatch(r"[01]{8}", e), f"{r['item']}: encoding {e}")
            if m and m[2]:
                want = SYSTYPE[re.sub(r" (AS|DS|AD)$", "", m[2]).lower()]
                if int(e[3:], 2) != want:
                    found.add((r["owner"], m[2]))
        else:
            check(e == "-", f"{r['item']}: unexpected encoding")
    check(found == TS_KNOWN, f"system type mismatches {found ^ TS_KNOWN}")
    check(differ == R32_KNOWN, f"Release 3.2 differences {differ ^ R32_KNOWN}")
    return same


def windows(rows):
    spans = []
    for r in rows:
        b, n = int(r["base"], 16), int(r["size"], 16)
        check(n & (n - 1) == 0 and b % n == 0 and b + n <= 0x10000,
              f"INIT window {r['window']}: size or alignment")
        spans.append((b, b + n))
    spans.sort()
    check(all(a[1] <= b[0] for a, b in zip(spans, spans[1:])), "INIT windows overlap")


def descriptors(rows, r32):
    """Pre-Release 3 layouts against iMAX, IPM p.C-5 and Release 3.2."""
    def group(rs):
        g = {}
        for r in rs:
            g.setdefault(r["structure"], {})[r["field"]] = (int(r["msb"]), int(r["lsb"]))
        return g
    new, old = group(rows), group(r32)
    width = {r["structure"]: int(r["width"]) for r in rows}
    for name, fields in new.items():
        used = [b for m, l in fields.values() for b in range(l, m + 1)]
        check(all(m >= l for m, l in fields.values()) and max(used) < width[name] and
              len(used) == len(set(used)), f"{name}: bad or overlapping fields")
    ad, sd = new["access_descriptor"], new["storage_descriptor"]
    check(sum(m - l + 1 for m, l in ad.values()) == 32, "access descriptor has holes")
    # iMAX p.DEF-11 rights constants.
    for f, v in (("type_rights", 2), ("delete_rights", 2**16), ("write_rights", 2**19),
                 ("unchecked_copy_rights", 2**17), ("read_rights", 2**18)):
        check(1 << ad[f][1] == v, f"access descriptor {f} differs from iMAX")
    # IPM p.C-5: the expected low five bits are A B V EE.
    for f, bits in (("allocated", (4, 4)), ("base_type", (3, 3)),
                    ("od_valid", (2, 2)), ("entry_type", (1, 0))):
        check(sd[f] == bits, f"storage descriptor {f} differs from IPM p.C-5")
    same = 0
    for name in ("access_descriptor", "storage_descriptor"):
        for f in new[name].keys() & old[name].keys():
            check(new[name][f] == old[name][f], f"{name}.{f} differs from Release 3.2")
            same += 1
    check(same == 19, f"{same} fields shared with Release 3.2, expected 19")
    return len(new), same


def main():
    fn = load(SPEC / "ip_r21_functions.tsv")
    cw, ctx = objects(load(SPEC / "ip_r21_objects.tsv"))
    functions(fn, cw)
    s = formats(load(SPEC / "ip_r21_formats.tsv"))
    sample_program(s, ctx)
    flt = load(SPEC / "ip_r21_faults.tsv")
    same = faults(flt, {r["name"] for r in fn})
    windows(load(SPEC / "ip_r21_init_windows.tsv"))
    ipcs = load(SPEC / "ip_r21_ipcs.tsv")
    check([int(r["code"]) for r in ipcs] == [*range(9), 15, 16, 17], "IPC codes")
    shared = {int(r["code"]) for r in load(GDP / "gdp_r32_ipcs.tsv") if r["ip"] == "yes"}
    check({int(r["code"]) for r in ipcs if r["class"] == "GDP+IP"} == shared,
          "shared IPC codes differ from the GDP table")
    # A-13 illegal pairs (XACK delay, write sample delay) leave these four.
    legal = [(x, w) for x in range(4) for w in (0, 1)
             if (x, w) not in {(1, 1), (2, 0), (3, 0), (3, 1)}]
    check(legal == [(0, 0), (0, 1), (1, 0), (2, 1)], "legal PS mode pairs")
    nd, nsame = descriptors(load(SPEC / "ip_r2_descriptors.tsv"),
                            load(GDP / "gdp_r32_formats.tsv"))
    for e in errors:
        print("ERROR:", e)
    print(f"{len(fn)} function rows, {len(s)} formats, {len(flt)} fault rows "
          f"({same} encodings equal to Release 3.2, {len(R32_KNOWN)} known different), "
          f"{len(ipcs)} IPCs, {nd} descriptor layouts ({nsame} fields equal to "
          f"Release 3.2), {len(errors)} errors")
    return bool(errors)


if __name__ == "__main__":
    sys.exit(main())
