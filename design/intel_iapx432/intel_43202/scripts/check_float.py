#!/usr/bin/env python3
"""Compare the exact floating-point model (gdp_float.py) with the host's x87 unit.

check_float.py [cases per operator and process]

Every floating-point operator, with corner cases and random operands in all precision and
rounding modes. Only two kinds of cases may differ, and are counted: numbers that round up to
the smallest normal number (B37), and unnormal operands that the x87 cannot take.
"""
import collections
import multiprocessing
import random
import sys
import tempfile

import gdp_float
import gdp_model as model

ARITH = [(op, a, b) for op in ("ADD", "SUB", "MUL", "DIV") for a, b in
         (("SR", "SR"), ("TR", "SR"), ("SR", "TR"), ("R", "R"), ("TR", "R"), ("R", "TR"), ("TR", "TR"))]
NAMES = [f"{op}_{a}" + (f"_{b}" if a != b else "") for op, a, b in ARITH] + \
        ["REM_TR", "SQT_TR"] + [f"CVT_TR_{t}" for t in ("O", "I", "SR", "R")] + \
        [f"{op}_{t}" for t in model.FLOAT for op in ("NEG", "ABS", "EQL", "EQZ", "LSS", "LEQ", "PTV", "NTV")] + \
        [f"CVT_{t}_TR" for t in ("O", "I", "SR", "R")]


def types(name):
    """The types of the source operands of a floating-point operator."""
    op, src, t = model.types_of(name)
    if op == "CVT":
        return src
    return src or [t] * (2 if op in ("EQL", "LSS", "LEQ", "REM") else 1)


def number(rng, t, near=None):
    """An operand with corner cases. near: a temporary real whose size it should have."""
    n = 8 * model.SIZE[t]
    if t not in model.FLOAT:
        return rng.choice([rng.getrandbits(n), rng.getrandbits(rng.randint(1, n)), 0, 1, (1 << n) - 1, 1 << n - 1])
    f, e = {"SR": (23, 8), "R": (52, 11), "TR": (63, 15)}[t]
    bias, sign, k = (1 << e - 1) - 1, rng.getrandbits(1), rng.randrange(16)
    if near is not None and k < 10:
        exp = (near >> 64 & 0x7FFF) - 16383 + bias + rng.choice([0, 0, 0, 1, -1, rng.randint(-70, 70)])
        exp = min(max(exp, 0), (1 << e) - 1)
    elif k < 5:
        exp = bias + rng.randint(-70, 70)
    elif k < 9:                                        # the limits of every type
        exp = bias + rng.choice([-16382, -1022, -126, 0, 127, 1023, 16383, 31, 32]) + rng.randint(-3, 3)
        exp = min(max(exp, 0), (1 << e) - 1)
    elif k < 11:
        exp = rng.choice([0, 1, 2, (1 << e) - 2, (1 << e) - 1])
    else:
        exp = rng.randrange(1 << e)
    ones = rng.randrange(f)
    frac = rng.choice([0, 1, (1 << f) - 1, 1 << f - 1, rng.getrandbits(f), rng.getrandbits(f),
                       (1 << f) - (1 << ones), (1 << f) - 1 - rng.getrandbits(3), 1 << ones, rng.getrandbits(f) >> ones << ones])
    if near is not None and rng.randrange(6) == 0:     # the same digits, so that sums cancel
        frac = (near & (1 << 63) - 1) >> 63 - f ^ rng.choice([0, 0, 1, 2])
    if exp == 0 and rng.randrange(8):
        frac = 0
    if t == "TR":
        whole = int(exp != 0)
        if exp and rng.randrange(10) == 0:             # unnormal, now and then very much so
            whole, frac = 0, frac >> rng.choice([0, 1, 5, 40, 62, 63])
        return sign << 79 | exp << 64 | whole << 63 | frac
    return sign << n - 1 | exp << f | frac


def edge(rng, kinds):
    """A sum at a limit of the temporary reals, which random operands hardly ever reach: the
    greatest number plus a small one, or a number below the range plus zero."""
    sign = rng.getrandbits(1)
    if rng.getrandbits(1):
        big = sign << 79 | 0x7FFE << 64 | (1 << 64) - rng.choice([1, 1 << 11, 1 << 40])
        small = [(rng.getrandbits(1) << 8 * model.SIZE[t] - 1) | (1 << {"SR": 30, "R": 62, "TR": 78}[t]) for t in kinds]
    else:
        big = sign << 79 | rng.randrange(1, 4) << 64 | rng.getrandbits(62)
        small = [rng.getrandbits(1) << 8 * model.SIZE[t] - 1 for t in kinds]
    k = rng.choice([i for i, t in enumerate(kinds) if t == "TR"])
    small[k] = big
    return small


def operands(rng, name):
    kinds = types(name)
    if name[:3] in ("ADD", "SUB") and "TR" in kinds and rng.randrange(12) == 0:
        return edge(rng, kinds)
    first = number(rng, kinds[0])
    if len(kinds) == 1:
        return [first]
    near = model.widen(kinds[0], first) if model.classify(kinds[0], first) != "invalid" else None
    second = number(rng, kinds[1], near)
    return [first, second]


def answer(name, vals, fpu):
    """("fault", kind, exceptional result) or ("value", result)."""
    try:
        return "value", model.execute(name, vals, fpu)
    except model.Fault as f:
        return "fault", str(f), getattr(f, "result", None)


def run(job):
    seed, count, directory = job
    x87, rng = model.load_x87(directory), random.Random(seed)
    same, other, errors = collections.Counter(), collections.Counter(), []
    for name in NAMES:
        for _ in range(count):
            vals, status, trap = operands(rng, name), rng.choice([0, 1, 2]) << 12 | rng.getrandbits(2) << 14, rng.random() < 0.25
            mine = answer(name, vals, gdp_float.Exact(status, trap))
            try:
                host = answer(name, vals, model.Float(x87, status, trap))
            except model.Unsupported as u:
                other[str(u)] += 1
                if name == "REM_TR" and mine[0] == "value" and "several" in str(u) \
                        and not model.is_partial(*map(model.normalize, vals), mine[1]):
                    errors.append((name, [hex(v) for v in vals], "not a remainder", hex(mine[1])))
                continue
            if mine[:2] == host[:2]:
                same[mine[1] if mine[0] == "fault" else "result"] += 1
            elif mine[1] == model.UNDERFLOW and host[1] != model.OVERFLOW:
                # The host's result must be the smallest normal number, whether stored or not.
                t = model.types_of(name)[2]
                least = {"SR": 1 << 23, "R": 1 << 52, "TR": 1 << 64 | 1 << 63}[t]
                if host[0] == "value" and host[1] & (1 << 8 * model.SIZE[t] - 1) - 1 == least or host[1] == model.INEXACT:
                    other["rounds up to the smallest normal number"] += 1
                else:
                    errors.append((name, [hex(v) for v in vals], hex(status), mine, host))
            else:
                errors.append((name, [hex(v) for v in vals], hex(status), trap, mine, host))
    return same, other, errors


def main():
    count = int(sys.argv[1]) if len(sys.argv) > 1 else 4000
    with tempfile.TemporaryDirectory() as root:
        dirs = [tempfile.mkdtemp(dir=root) for _ in range(4)]
        with multiprocessing.Pool(4) as pool:
            results = pool.map(run, [(432 + i, count, dirs[i]) for i in range(4)])
    same, other = (sum((r[k] for r in results), collections.Counter()) for k in (0, 1))
    errors = [e for r in results for e in r[2]]
    for e in errors[:12]:
        print("ERROR", *e)
    print(f"{sum(same.values())} cases of {len(NAMES)} operators agree with the x87 unit: {dict(same)}")
    print(f"  not comparable: {dict(other)}, {len(errors)} errors")
    return bool(errors)


if __name__ == "__main__":
    sys.exit(main())
