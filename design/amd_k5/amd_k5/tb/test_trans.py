#!/usr/bin/env python3
"""Accuracy and special cases of the transcendental instructions.

usage: test_trans.py BENCH WORK SEED [COUNT] [--jobs N]
Results are compared with 60-digit values (the error limit is one unit in the
last place), status words and special results with the host processor. The
host reduces arguments with a 66-bit pi, so its values are not used.
"""
import argparse
import os
import random
import struct
import subprocess
import sys
from concurrent.futures import ProcessPoolExecutor
from decimal import Decimal as D, getcontext
from fractions import Fraction as F
from pathlib import Path

import test_x87 as t
sys.path.insert(0, str(Path(__file__).resolve().parent.parent / "scripts"))
import k5_fprom as rom

PREC = 90
OPS = {"f2xm1": 0xf0, "fyl2x": 0xf1, "fptan": 0xf2, "fpatan": 0xf3, "fyl2xp1": 0xf9, "fsincos": 0xfb, "fsin": 0xfe, "fcos": 0xff}


def val(b):
    m, e = struct.unpack("<QH", b)
    k = e & 0x7fff
    if k == 0x7fff or (k and not m >> 63):
        return None
    return F(m) * F(2) ** (max(k, 1) - 16446) * (-1 if e >> 15 else 1)


def dec(f): return D(f.numerator) / D(f.denominator)


def series(x, first):
    s = term = first
    n = 1 if first == 1 else 2
    while abs(term) > D(10) ** -PREC * max(abs(s), D(10) ** -30) and term:
        term = -term * x * x / (n * (n + 1))
        s += term
        n += 2
    return s


def sincos(f):
    getcontext().prec = PREC + 30
    x = dec(f)
    k = int((x * 2 / PI120).to_integral_value())
    r = x - k * PI120 / 2
    s, c = series(r, r) if r else D(0), series(r, D(1))
    return [(s, c), (c, -s), (-s, -c), (-c, s)][k & 3]


def atan(x):
    return rom.atan(x) if x <= 1 else PI120 / 2 - rom.atan(1 / x)


getcontext().prec = 130
PI120 = 16 * sum((D(1) if i % 2 == 0 else D(-1)) / ((2*i + 1) * D(5) ** (2*i + 1)) for i in range(95)) \
    - 4 * sum((D(1) if i % 2 == 0 else D(-1)) / ((2*i + 1) * D(239) ** (2*i + 1)) for i in range(30))
getcontext().prec = PREC


def log1(f):
    """log2(1 + f) of a Fraction"""
    if abs(f) < F(1, 2 ** 40):
        x = dec(f)
        return (x - x*x/2 + x**3/3 - x**4/4 + x**5/5) / rom.LN2
    return dec(1 + f).ln() / rom.LN2


def exact(op, a, b):
    """Results in ST0, ST1 order, None when undefined or special"""
    getcontext().prec = PREC
    if a is None or (b is None and op in ("fyl2x", "fyl2xp1", "fpatan")):
        return None
    if op == "f2xm1":
        if not a or abs(a) > 1: return None
        x = dec(a) * rom.LN2
        return [x + x*x/2 + x**3/6 + x**4/24 if abs(a) < F(1, 2**60) else x.exp() - 1]
    if op == "fyl2x":
        if a <= 0 or not b or a == 1: return None
        k = exponent(a)
        return [dec(b) * (k if a == F(2) ** k else log1(a - 1))]     # exact for a power of two
    if op == "fyl2xp1":
        return [dec(b) * log1(a)] if a and b and -F(29289, 100000) <= a <= F(414, 1000) else None
    if op == "fpatan":
        if not a or not b: return None
        r = atan(dec(abs(b / a)))
        r = r if a > 0 else PI120 - r
        return [r if b > 0 else -r]
    if not a or abs(a) >= 2 ** 63: return None
    s, c = sincos(a)
    return dict(fsin=[s], fcos=[c], fsincos=[c, s], fptan=[D(1), s / c])[op]


def exponent(v):
    """Power of two at or below a positive Fraction"""
    e = v.numerator.bit_length() - v.denominator.bit_length()
    return e if v >= F(2) ** e else e - 1


def ulps(got, want):
    v, w = val(got), F(want)
    return 1e9 if v is None else float(abs(v - w) / F(2) ** max(exponent(abs(w)) - 63, -16445))


def pack(s, e, m): return struct.pack("<QH", m, s << 15 | e)


def any80(rng):
    e, m = t.f80(rng)
    return struct.pack("<QH", m, e)


def operands(rng, op):
    s = rng.getrandbits(1)
    m = rng.choice([1 << 63, (1 << 64) - 1, 1 << 63 | 1] + 5 * [rng.getrandbits(63) | 1 << 63])
    n = lambda lo, hi: rng.randrange(0x3fff + lo, 0x3fff + hi)
    any_ = any80(rng)
    other = pack(rng.getrandbits(1), n(-4, 5), rng.getrandbits(63) | 1 << 63)
    if rng.random() < .15:
        return any_, rng.choice([other, any80(rng)])
    if op == "f2xm1": return pack(s, n(rng.choice([-8, -8, -80]), 0), m), other
    if op == "fyl2x":
        k = rng.random()
        if k < .3: return pack(0, 0x3fff, 1 << 63 | rng.getrandbits(rng.randrange(1, 63))), other
        if k < .5: return pack(0, 0x3ffe, (1 << 64) - 1 - rng.getrandbits(rng.randrange(1, 63))), other
        return pack(0, n(-1, 2) if k < .8 else rng.randrange(1, 0x7fff), m), other
    if op == "fyl2xp1": return pack(s, n(rng.choice([-7, -70]), -1), m), other
    if op == "fpatan": return pack(s, n(-6, 7), m), pack(rng.getrandbits(1), n(-6, 7), rng.getrandbits(63) | 1 << 63)
    k = rng.random()
    if k < .15:                                             # next to a multiple of pi/2
        getcontext().prec = PREC
        v = F(PI120 * rng.randrange(1, 1 << rng.randrange(1, 60)) / 2)
        e = exponent(v)
        return pack(s, 0x3fff + e, min(round(v / F(2) ** (e - 63)), (1 << 64) - 1)), other
    return pack(s, n(-5, 3) if k < .6 else n(-40, 65), m), other


def run(args, seed):
    rng = random.Random(seed)
    code, data, cases = bytearray(), bytearray(), []
    log = t.LOG
    for i in range(args.count):
        op = rng.choice(list(OPS))
        a, b = operands(rng, op)
        p = t.DATA + len(data)
        data += a + b
        code += b"\xdb\xe3\xdb\x2d" + t.le(p + 10, 4) + b"\xdb\x2d" + t.le(p, 4) + bytes([0xd9, OPS[op]]) + b"\xdd\x35" + t.le(log, 4)
        cases.append((op, a, b, log))
        log += 108
    w = Path(args.work)
    exe, img, dump = w / f"t{seed}", w / f"t{seed}.bin", w / f"t{seed}.mem"
    exe.write_bytes(t.elf(code, data)); exe.chmod(0o755)
    img.write_bytes(t.image(code, data))
    host = subprocess.run([str(exe.resolve())], stdout=subprocess.PIPE, timeout=20).stdout
    r = subprocess.run([args.bench, "-n", "6000000", "-dump", str(dump), str(img)], stdout=subprocess.PIPE, timeout=100)
    if r.returncode or not dump.exists():
        return ["bench: " + r.stdout.decode()[:200]], {}
    k5 = dump.read_bytes()[t.LOG:t.SIZE]
    for f in (exe, img, dump): f.unlink()
    bad, worst = [], {}
    for op, a, b, at in cases:
        h, k = host[at - t.LOG:at - t.LOG + 108], k5[at - t.LOG:at - t.LOG + 108]
        want = exact(op, val(a), val(b))
        hs, ks = struct.unpack("<HxxHxxH", h[:10]), struct.unpack("<HxxHxxH", k[:10])
        err = []
        if (hs[1] ^ ks[1]) & ~(0 if ks[1] & 0x41 else 0x200) & ~(0x220 if want and F(want[0]) == val(k[28:38]) else 0):
            err.append(f"sw {ks[1]:04x} host {hs[1]:04x}")
        if hs[2] != ks[2]: err.append(f"tw {ks[2]:04x} host {hs[2]:04x}")
        if want and not ks[1] & 1:
            for i, v in enumerate(want):
                u = ulps(k[28 + 10*i:38 + 10*i], v)
                worst[op] = max(worst.get(op, 0), u)
                if u > 1: err.append(f"ST{i} {t.show(k).split()[6 + i]} error {u:.3g} ulp, host {t.show(h).split()[6 + i]}")
        elif want is None or ks[1] & 1:
            va, big = val(a), op in ("fsin", "fcos", "fsincos", "fptan")
            for i in range(2):
                x, y = k[28 + 10*i:38 + 10*i], h[28 + 10*i:38 + 10*i]
                undefined = va is not None and ((op == "f2xm1" and abs(va) > 1) or (op == "fyl2xp1" and not -F(29289, 100000) <= va <= F(414, 1000)))
                if x != y and not undefined and not (val(x) is not None and val(y) is not None and t.close(x, y)):
                    err.append(f"ST{i} {t.show(k).split()[6 + i]} host {t.show(h).split()[6 + i]}")
            if undefined: err = []
        if err:
            bad.append(f"{op} {a[::-1].hex()} {b[::-1].hex()}: " + ", ".join(err))
    return bad, worst


def main():
    p = argparse.ArgumentParser()
    p.add_argument("bench"); p.add_argument("work"); p.add_argument("seed", type=int); p.add_argument("count", type=int, nargs="?", default=1000)
    p.add_argument("--jobs", type=int, default=os.cpu_count()); p.add_argument("--show", type=int, default=20)
    args = p.parse_args()
    Path(args.work).mkdir(parents=True, exist_ok=True)
    total, worst, n = 0, {}, args.jobs
    args.count = (args.count + n - 1) // n
    with ProcessPoolExecutor(n) as ex:
        for bad, w in ex.map(run, [args] * n, range(args.seed * n, args.seed * n + n)):
            for x in bad[:max(0, args.show - total)]: print(x)
            total += len(bad)
            for k, v in w.items(): worst[k] = max(worst.get(k, 0), v)
    print("largest errors in units of the last place:", ", ".join(f"{k} {v:.3f}" for k, v in sorted(worst.items())))
    print(f"{args.count * n} operations, {total} wrong")
    return total != 0


if __name__ == "__main__":
    sys.exit(main())
