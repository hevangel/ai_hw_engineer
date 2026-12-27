#!/usr/bin/env python3
"""Cross-checks of the iAPX 432 GDP R3.2 object fault lists (ARM ch.12).

The per-operator lists (pp.12-29 to 12-34), the type 0 fault list
(pp.12-11, 12-12), the object type table (p.9-11) and the 43201 opcode
table are separate transcriptions of separate pages. This script checks
them against each other:

- every 43201 object operator has a fault list, and every listed
  operator is a 43201 object mnemonic;
- every type 0 item names a fault in the type 0 list, with the same
  LL EEEE encoding;
- every type 2 object-type test (Z = 1) uses the system type code of the
  object it names;
- every type 2 entry-kind test (Z = 0) decodes to a defined object table
  entry kind (section 3, p.9-13), and a named object gets its kind;
- every <Group> reference resolves;
- object_operators.md has one "### MNEMONIC [page]" section per object
  operator, with the page given in the 43201 opcode table.

Discrepancies the manual itself contains are listed in KNOWN with their
ledger entry. They are reported but do not fail; any other mismatch fails.
"""
import csv, pathlib, re, sys

HERE = pathlib.Path(__file__).resolve().parent.parent
SPEC = HERE / "spec"
OPCODES = HERE.parent / "intel_43201" / "spec" / "gdp_r32_opcodes.tsv"

# System type codes, 43202 spec section 3.1 [p.9-11].
SYSTYPE = {"Obj. Table Directory": "00001", "Object Table": "00001",
           "Domain": "00010", "Instruction": "00011", "Context": "00100",
           "Process": "00101", "Processor": "00110", "Port": "00111",
           "Carrier": "01000", "SRO": "01001", "PSO": "01010",
           "Claim": "01011", "TCO": "01110", "PCO": "10000"}
# Expected entry kind for entry-kind tests that name an object.
KIND_OF = {"Interconnect": "interconnect", "Object Table": "storage"}


def entry_kind(k):
    """Object table entry kind from the low 5 bits [p.9-13]."""
    if k[3:] == "11":
        return "storage"
    if k[3:] == "10":
        return "refinement"
    if k[3:] == "01":
        return None                       # reserved
    return {"000": "free", "001": "header", "010": "interconnect",
            "011": "interconnect"}.get(k[:3])


# Printed name in the operator lists -> name in the type 0 list.
ALIAS = {"context type rights": "context object type rights",
         "process level object lock": "process level objects lock",
         "bus error": "bus error", "surrogate carrier validity":
         "surrogate carrier validity"}
KNOWN = {
    ("type0", "Bus Error", "01 0010"): "B3",
    ("type0", "Offset Overflow", "00 0001"): "B15",
    ("ts", "<Object Qualification Faults (PCO)>", "1 01010"): "B16",
    ("ts", "<Object Qualification Faults (Object Table)>", "0 00100"): "B17",
    ("group", "<Delay Port Service Faults>", ""): "B18",
    ("group", "<Process Qualification Faults>", ""): "B18",
}


def rows(path):
    with open(path) as f:
        return list(csv.DictReader((l for l in f if not l.startswith("#")),
                                   delimiter="\t"))


def norm(name):
    n = name.lower().strip()
    n = re.sub(r"\s+faults?$", "", n)
    return ALIAS.get(n, n)


def main():
    errors, known = [], set()

    def report(key, msg):
        if key in KNOWN:
            known.add(key)
        else:
            errors.append(msg)

    faults = rows(SPEC / "gdp_r32_object_faults.tsv")
    type0 = {}
    for f in rows(SPEC / "gdp_r32_faults.tsv"):
        type0.setdefault(norm(f["fault"]), set()).add(f"{f['ll']} {f['eeee']}")
    obj_ops = {r["mnemonic"] for r in rows(OPCODES) if r["group"] == "OBJECT"}
    listed = {f["owner"] for f in faults if f["scope"] == "op"}
    for m in sorted(obj_ops - listed):
        errors.append(f"object operator {m} has no fault list")
    for m in sorted(listed - obj_ops):
        errors.append(f"fault list for unknown operator {m}")
    groups = {f["owner"] for f in faults if f["scope"] in ("group", "interface")}
    groups |= {"Return"}                 # Return and Fault lists <Return>
    for f in faults:
        item, enc, typ = f["item"], f["encoding"], f["type"]
        where = f"{f['owner']} [{f['page']}]: {item}"
        m = re.fullmatch(r"<([^()>]+?)(?: \(([^)]+)\))?>", item)
        if typ.startswith("0"):
            n = norm(item)
            if enc not in type0.get(n, set()):
                report(("type0", item, enc),
                       f"{where} {enc} not in the type 0 list "
                       f"(list has {sorted(type0.get(n, []))})")
        elif typ.startswith("2"):
            z, k = enc.split()
            if z == "1":
                obj = m.group(2) if m else (
                    "Object Table" if "Object Table" in f["owner"] else None)
                if obj not in SYSTYPE or SYSTYPE[obj] != k:
                    report(("ts", item, enc), f"{where} type test {k} does "
                           f"not match {obj} ({SYSTYPE.get(obj)})")
            else:
                kind = entry_kind(k)
                obj = m.group(2) if m else None
                if kind is None:
                    errors.append(f"{where}: {k} is a reserved entry kind")
                elif obj and KIND_OF.get(obj) != kind:
                    report(("ts", item, enc), f"{where}: {obj} tested as "
                           f"a {kind} entry, expected {KIND_OF.get(obj)}")
        if m and not typ:
            if m.group(1) not in groups:
                report(("group", item, ""), f"{where}: undefined group")
    pages = {r["mnemonic"]: r["page"] for r in rows(OPCODES)
             if r["group"] == "OBJECT"}
    heads = re.findall(r"^### (\S+) \[([^\]]+)\]$",
                       (SPEC / "object_operators.md").read_text(), re.M)
    seen = {}
    for m, pg in heads:
        if m in seen:
            errors.append(f"object_operators.md: {m} described twice")
        seen[m] = pg
        if pages.get(m) != pg:
            errors.append(f"object_operators.md: {m} [{pg}], opcode table "
                          f"{pages.get(m)}")
    for m in sorted(set(pages) - set(seen)):
        errors.append(f"object_operators.md: no section for {m}")
    for key in sorted(known):
        print(f"KNOWN ({KNOWN[key]}): {key[1]} {key[2]}".rstrip())
    for e in errors:
        print("FAIL:", e)
    print(f"{len(faults)} fault-list rows, {len(listed)} object operators, "
          f"{len(seen)} algorithm sections, "
          f"{len(known)} known manual discrepancies, {len(errors)} errors")
    return 1 if errors else 0


if __name__ == "__main__":
    sys.exit(main())
