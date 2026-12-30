#!/usr/bin/env python3
"""Test vectors for tb_intel_43202_fpu, from the exact model gdp_float.py.

gen_fpu_vectors.py FILE SEED CASES     one line per case, in hex:
op type_a type_b mode a b fault inexact result      mode: trap, rounding, precision; fault: 0 none, 1 + code

Fails if an operator does not show exactly the faults that the fault table lists.
"""
import collections
import csv
import os
import random
import sys

import check_float as cf
import gdp_float
import gdp_model as model

HERE = os.path.dirname(os.path.abspath(__file__))
SPEC = os.path.join(HERE, "..", "spec", "gdp_r32_data_faults.tsv")
CODES = os.path.join(HERE, "..", "..", "intel_43201", "spec", "data_operations.tsv")
FAULT = {None: 0, model.DOMAIN: 1, model.OVERFLOW: 2, model.UNDERFLOW: 3, model.INEXACT: 4}


def table(path):
    with open(path) as f:
        return list(csv.DictReader((x for x in f if not x.startswith("#")), delimiter="\t"))


def codes():
    rows = table(CODES)
    return tuple({r["name"]: int(r["code"]) for r in rows if r["field"] == field} for field in "ot")


def listed_faults():
    out = collections.defaultdict(set)
    for r in table(SPEC):
        name, fault = r["mnemonic"], r["fault"]
        out[name] |= set() if fault == "None" else {fault}
    return out


def main():
    path, seed, count = sys.argv[1], int(sys.argv[2]), int(sys.argv[3])
    rng, (op_code, type_code) = random.Random(seed), codes()
    seen, lines = collections.defaultdict(collections.Counter), []
    for name in cf.NAMES:
        op, _, to = model.types_of(name)
        kinds = cf.types(name)
        heavy = op in ("ADD", "SUB", "MUL", "DIV", "REM", "SQT") or name.startswith("CVT_TR")
        for _ in range(count // len(cf.NAMES) * (3 if heavy else 1) // 2 + 100):
            vals, rounding, trap = cf.operands(rng, name), rng.getrandbits(2), rng.random() < 0.25
            precision = rng.getrandbits(2)
            fault, inexact = None, False
            try:
                result = model.execute(name, vals, gdp_float.Exact(precision << 12 | rounding << 14, trap))
            except model.Fault as f:
                fault, result, inexact = str(f), getattr(f, "result", 0), getattr(f, "inexact", False)
            seen[name][fault] += 1
            wide = [v | rng.getrandbits(80) << 8 * model.SIZE[t] & (1 << 80) - 1 for v, t in zip(vals, kinds)]
            code = op_code[f"CVT_{to}" if op == "CVT" else op]
            second = type_code[kinds[1]] if len(kinds) > 1 else rng.randrange(5, 8)
            lines.append("%x %x %x %x %x %x %x %x %x" % (
                code, type_code[kinds[0]], second, trap << 4 | rounding << 2 | precision, wide[0],
                wide[1] if len(wide) > 1 else rng.getrandbits(80), FAULT[fault], inexact, result))
    rng.shuffle(lines)
    with open(path, "w") as f:
        f.write("\n".join(lines) + "\n")
    listed, wrong = listed_faults(), []
    for name, c in seen.items():
        if set(c) - {None} != listed[name] or not c[None]:
            wrong.append((name, set(c), listed[name]))
    print(f"{len(lines)} cases of {len(seen)} operators, {sum(v for c in seen.values() for k, v in c.items() if k)} faults")
    for w in wrong:
        print("FAULTS DIFFER FROM THE TABLE:", *w)
    return bool(wrong)


if __name__ == "__main__":
    sys.exit(main())
