#!/usr/bin/env python3
"""Tests for the arithmetic unit, from exact arithmetic (gdp_model.py).

gen_alu_vectors.py FILE SEED CASES

A line: operator code, type code, operand 1, operand 2, old destination, fault (0 none, 1 domain
error, 2 overflow, 3 underflow), result. Every operator meets every pair of corner values first.
Fails unless every operator raised each fault that the manual's table lists for it.
"""
import collections
import os
import random
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
SPEC = os.path.join(HERE, "..", "..", "intel_43201", "spec")
sys.path[:0] = [HERE, os.path.join(HERE, "..", "..", "intel_43201", "scripts")]
import check_float as cf                               # noqa: E402
import gdp_core as core                                # noqa: E402
import gdp_encoder as enc                              # noqa: E402
import gdp_model as model                              # noqa: E402

FAULT = {None: 0, model.DOMAIN: 1, model.OVERFLOW: 2, model.UNDERFLOW: 3}


def codes():
    out = {}
    with open(os.path.join(SPEC, "data_operations.tsv")) as f:
        for line in f:
            if not line.startswith(("#", "field")):
                field, name, code = line.split()
                out[field, name] = int(code)
    return out


def listed_faults():
    """The manual's table: operator -> faults [pp.12-18 to 12-22]."""
    out = collections.defaultdict(set)
    head = None
    with open(os.path.join(HERE, "..", "spec", "gdp_r32_data_faults.tsv")) as f:
        for line in f:
            if line.startswith("#"):
                continue
            c = line.rstrip("\n").split("\t")
            if head is None:
                head = c
                continue
            r = dict(zip(head, c))
            for fault in (model.DOMAIN, model.OVERFLOW, model.UNDERFLOW):
                if r["fault"].startswith(fault):
                    out[r["mnemonic"]].add(fault)
    return out


def operation(name):
    """Codes of the operator, types of its operands and their number."""
    table = codes()
    op, src, t = model.types_of(name)
    code = table["o", f"CVT_{t}" if op == "CVT" else op], table["t", (src or [t])[0]]
    return op, code, (src or [t])[0]


def corners(rng, bits):
    top = 1 << bits
    half = top >> 1
    return [0, 1, 2, top - 1, top - 2, half, half - 1, half + 1, 3, 1 << rng.randrange(bits), rng.getrandbits(bits)]


def main():
    path, seed, count = sys.argv[1], int(sys.argv[2]), int(sys.argv[3])
    rng, lines, seen = random.Random(seed), [], collections.defaultdict(collections.Counter)
    rows = [r for r in enc.load() if core.built(r) and r["mnemonic"] not in core.CONTROL | core.OBJECT
            and r["mnemonic"][:3] != "SAV" and r["mnemonic"] not in cf.NAMES]  # those belong to the floating-point unit
    for row in rows:
        name, sizes = row["mnemonic"], row["bytes"]
        op, code, t = operation(name)
        bits = 8 * model.SIZE[t]
        cases = [(a, b) for a in corners(rng, bits) for b in corners(rng, bits)]
        while len(cases) < max(count // len(rows), 150):
            width = rng.randint(1, bits)
            cases.append((rng.getrandbits(rng.choice([bits, width])), rng.getrandbits(rng.choice([bits, bits, width]))))
        for a, b in cases:
            old = rng.getrandbits(8 * sizes[-1])
            if op in ("EXT", "INS"):
                a = rng.getrandbits(16)
            elif op == "IDX":
                a = rng.getrandbits(32)
            elif op == "MIR":
                a = a | rng.choice([b, rng.getrandbits(bits), (1 << bits - 1) - 1, b - 1 & (1 << bits) - 1]) << bits
            fault = None
            try:
                result = model.execute(name, [a, b, old] if op == "INS" else [a, b], None)
            except model.Fault as f:
                result, fault = 0, str(f)
            seen[name][fault] += 1
            # Bits above the operands may hold anything.
            wide_a = a | rng.getrandbits(80) << 8 * (sizes[0] if len(sizes) > 1 else 1) & (1 << 80) - 1
            wide_b = b | rng.getrandbits(80) << bits & (1 << 32) - 1
            lines.append("%x %x %x %x %x %x %x" % (*code, wide_a, wide_b, old, FAULT[fault], result))
    rng.shuffle(lines)
    with open(path, "w") as f:
        f.write("\n".join(lines) + "\n")
    listed, wrong = listed_faults(), []
    for name, c in seen.items():
        if set(c) - {None} != ({model.OVERFLOW} if name == "CVT_I_O" else listed[name]):       # B10
            wrong.append((name, set(c) - {None}, listed[name]))
        if not c[None]:
            wrong.append((name, "always faults"))
    print(f"{len(lines)} cases of {len(rows)} operators, {sum(v for c in seen.values() for k, v in c.items() if k)} faults")
    for w in wrong:
        print("FAULTS DIFFER FROM THE TABLE:", *w)
    return bool(wrong)


if __name__ == "__main__":
    sys.exit(main())
