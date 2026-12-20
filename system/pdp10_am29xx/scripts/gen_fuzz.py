#!/usr/bin/env python3
"""Generate a random KA10 test image for the SIMH oracle.

Layout:
  0-17       accumulators; AC16/AC17 hold small index offsets and are never
             written (instructions use AC fields 0-14)
  1000-      code: random instructions, then a run of HALTs
  2000-2077  data operands (direct addresses 2000-2037, plus an index below 040)
  2100-2117  indirect words pointing back into the data block
  2120-2127  byte pointers into 2000-2057
  2200-2277  stack for PUSH/POP

Jumps and skips only go forward, so every program halts. Shift counts for
ASH and ASHC stay below 29: SIMH tests their overflow with 64-bit C shifts
that drop bits for larger counts (see report/final_report.md).

Usage: gen_fuzz.py SEED N OUT.img [--groups g1,g2,...]
"""
import random
import sys

GROUPS = {
    "move": [0o200, 0o201, 0o202, 0o203, 0o204, 0o205, 0o206, 0o207,
             0o210, 0o211, 0o212, 0o213, 0o214, 0o215, 0o216, 0o217, 0o250],
    "bool": list(range(0o400, 0o500)),
    "half": list(range(0o500, 0o600)),
    "test": list(range(0o600, 0o700)),
    "arith": list(range(0o270, 0o300)) + list(range(0o300, 0o320)),
    "jump": list(range(0o320, 0o400)) + [0o252, 0o253, 0o255],
    "muldiv": list(range(0o220, 0o240)),
    "shift": [0o240, 0o241, 0o242, 0o243, 0o244, 0o245, 0o246],
    "byte": [0o133, 0o134, 0o135, 0o136, 0o137],
    "stack": [0o261, 0o262],
    "misc": [0o264, 0o265, 0o266, 0o256, 0o257],
    "fp": [0o130, 0o131, 0o132] + list(range(0o140, 0o200)),
}

FMASK = (1 << 36) - 1
SIGN = 1 << 35


def rand_word(r):
    c = r.random()
    if c < 0.15:
        return r.choice([0, 1, FMASK, SIGN, SIGN - 1, SIGN + 1, 2, FMASK - 1,
                         0o777777, 0o777777000000, 0o000001000001])
    if c < 0.35:
        return r.randrange(0, 1 << 12)
    if c < 0.45:
        return (FMASK - r.randrange(0, 1 << 12)) & FMASK
    return r.getrandbits(36)


def rand_fp(r):
    """A floating-point operand: mostly normalized, plus zeros, unnormalized
    fractions, extreme exponents and negative words with a zero fraction."""
    c = r.random()
    if c < 0.08:
        return 0
    if c < 0.16:
        return r.getrandbits(36)
    if c < 0.22:                                       # -2^k forms
        return SIGN | (r.getrandbits(8) << 27)
    if c < 0.30:                                       # unnormalized
        frac = r.getrandbits(r.randrange(1, 27))
    else:
        frac = (1 << 26) | r.getrandbits(26)
        if r.random() < 0.2:
            frac &= ~((1 << r.randrange(0, 26)) - 1)   # short fractions
    if r.random() < 0.15:
        exp = r.choice([0, 1, 2, 0o176, 0o177, 0o200, 0o201, 0o375, 0o376, 0o377])
    else:
        exp = r.randrange(0o160, 0o220)
    w = (exp << 27) | frac
    if r.random() < 0.45:
        w = (-w) & FMASK
    return w


def word(op, ac, ind, x, y):
    return (op << 27) | (ac << 23) | (ind << 22) | (x << 18) | (y & 0o777777)


def gen(seed, n, groups):
    r = random.Random(seed)
    img = {}
    fp = "fp" in groups
    rw = (lambda: rand_fp(r) if r.random() < 0.7 else rand_word(r)) if fp else (lambda: rand_word(r))
    for a in range(0o16):
        img[a] = rw()
    img[0o16] = r.randrange(0, 0o40)
    img[0o17] = r.randrange(0, 0o20)
    for a in range(0o2000, 0o2100):
        img[a] = rw()
    for a in range(0o2100, 0o2120):
        img[a] = word(0, 0, 0, r.choice([0, 0, 0o16, 0o17]), 0o2000 + r.randrange(0, 0o30))
    for a in range(0o2120, 0o2130):
        s = r.choice([1, 3, 6, 7, 9, 12, 18, 36, r.randrange(1, 37)])
        p = r.randrange(0, 37)
        img[a] = (p << 30) | (s << 24) | (0o2000 + r.randrange(0, 0o50))
    ops = [op for g in groups for op in GROUPS[g]]
    pc = 0o1000
    for _ in range(n):
        op = r.choice(ops)
        ac = r.randrange(0, 0o15)
        ind, x = 0, 0
        is_jump = (0o320 <= op < 0o330 or 0o340 <= op < 0o350 or 0o360 <= op < 0o370
                   or op in (0o252, 0o253, 0o255, 0o243, 0o264, 0o265, 0o266))
        if is_jump:
            y = pc + r.randrange(1, 4)                     # forward target
            if op == 0o255:
                ac = r.randrange(0, 0o20)
            if op in (0o264, 0o266):                       # JSR/JSA store at E
                y = 0o2000 + r.randrange(0, 0o100)
                # they jump to E+1: put a JRST back after the data word
                y = None
        elif op in GROUPS["shift"]:
            if op in (0o240, 0o244):
                k = r.randrange(0, 29)
            else:
                k = r.randrange(0, 0o400)
            y = k if r.random() < 0.5 else (-k) & 0o777777
        elif op == 0o132:                                  # FSC scale
            k = r.randrange(0, 0o400)
            y = k if r.random() < 0.5 else (-k) & 0o777777
        elif op in GROUPS["byte"]:
            y = 0o2120 + r.randrange(0, 0o10)
        elif op in GROUPS["stack"]:
            ac = 0o14
            y = 0o2000 + r.randrange(0, 0o100)
        elif op == 0o256:                                  # XCT a harmless word
            y = 0o2000 + r.randrange(0, 0o100)
            img_x = word(r.choice([0o200, 0o201, 0o270, 0o400, 0o434]), r.randrange(0, 0o15),
                         0, 0, 0o2000 + r.randrange(0, 0o100))
            # XCT executes a separate, fixed word
            y = 0o3000 + (pc & 0o777)
            img[y] = img_x
        else:
            y = 0o2000 + r.randrange(0, 0o40)    # + index (< 040) stays below the indirect words
            c = r.random()
            if c < 0.15:
                ind = 1
                y = 0o2100 + r.randrange(0, 0o20)
            elif c < 0.3:
                x = r.choice([0o16, 0o17])
        if y is None:
            # JSR/JSA: target is a private word followed by JRST back
            t = 0o4000 + 2 * ((pc - 0o1000) & 0o777)
            img[t] = 0
            img[t + 1] = word(0o254, 0, 0, 0, pc + 1)
            y = t
        img[pc] = word(op, ac, ind, x, y)
        pc += 1
    if "stack" in groups:
        img[0o14] = (0o777700 << 18) | 0o2200
    for i in range(4):
        img[pc + i] = word(0o254, 4, 0, 0, pc + i)       # HALT
    return img


def main(argv):
    seed, n, out = int(argv[1]), int(argv[2]), argv[3]
    if n > 0o700:
        # Code runs from 1000 up to the data block at 2000, plus the HALTs.
        sys.exit(f"gen_fuzz: at most {0o700} instructions per program (code area 1000-1777)")
    groups = list(GROUPS)
    if len(argv) > 5 and argv[4] == "--groups":
        groups = argv[5].split(",")
    img = gen(seed, n, groups)
    with open(out, "w") as f:
        for a in sorted(img):
            f.write(f"{a:06o} {img[a]:012o}\n")
        f.write("start 1000\n")


if __name__ == "__main__":
    main(sys.argv)
