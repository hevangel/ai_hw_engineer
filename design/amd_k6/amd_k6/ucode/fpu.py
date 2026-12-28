#!/usr/bin/env python3
"""Program and constants of the sequence control inside the floating-point unit.

usage: fpu.py FILE      writes the SystemVerilog file

It computes the transcendental functions with the adder, the multiplier and the
divider of the unit, on numbers with 68 bits of significand. Each line starts one
of them and names a result register t0 to t7. The last line of a function rounds
to the 64 bits of a stack register.

FSIN, FCOS, FPTAN, FSINCOS   t0 = |x| rem pi/2 (66 bits of pi), then two series
F2XM1      x = n/16 + f:  2^x - 1 = T(n) + (1 + T(n)) (e^(f ln 2) - 1)
FPATAN     q = min / max = n/16 + ..: T(n) + atan((q - n/16) / (1 + q n/16))
FYL2X(P1)  x = 2^k m, s = (m - 1) / (m + 1): k + s (c0 + c1 s^2 + ...)
"""
import sys
from decimal import Decimal as D, getcontext
from fractions import Fraction as F

getcontext().prec = 90


def series_atan(x):
    k = 1
    while x > D("0.05"):
        x = x / (1 + (1 + x * x).sqrt())
        k *= 2
    t, s, n = x, D(0), 1
    while abs(t) > D(10) ** -85:
        s += t / n
        t, n = -t * x * x, n + 2
    return s * k


LN2 = D(2).ln()
PI = 4 * series_atan(D(1))


def encode(v, bits=68):
    """{zero, sign, exponent 18, significand 68}, rounded to the nearest number of so many bits"""
    v = F(v)
    if v == 0:
        return 1 << 87
    a, e = abs(v), 0
    while a >= F(2) ** (e + 1):
        e += 1
    while a < F(2) ** e:
        e -= 1
    m = round(a / F(2) ** (e - bits + 1))
    if m == 1 << bits:
        m, e = m >> 1, e + 1
    return int(v < 0) << 86 | (e & 0x3FFFF) << 68 | m << (68 - bits)


CONST, NAMES = [], {}


def const(name, v, bits=68):
    NAMES[name] = len(CONST)
    CONST.append((name, encode(v, bits)))


# The first seven in the order of FLD1 to FLDZ
for name, v in (("one", 1), ("l2t", D(10).ln() / LN2), ("l2e", 1 / LN2), ("pi", PI), ("lg2", LN2 / D(10).ln()), ("ln2", LN2), ("zero", 0)):
    const(name, v)
const("pio2", PI / 2)
const("pio4", PI / 4)
const("pi34", PI * 3 / 4)
const("two", 2)
# 66 bits, cut off as Intel documents it: 0.C90FDAA2 2168C234 C x 2^2
NAMES["pi66"] = len(CONST)
CONST.append(("pi66", encode(F(0xC90FDAA22168C234C, 1 << 67))))

fact = [D(1)]
for i in range(1, 24):
    fact.append(fact[-1] * i)
SIN = [(-1) ** i / fact[2 * i + 1] for i in range(1, 10)]           # x^3 to x^19
COS = [(-1) ** i / fact[2 * i] for i in range(1, 11)]               # x^2 to x^20
EXP = [1 / fact[i] for i in range(2, 11)]
ATAN = [D((-1) ** i) / (2 * i + 1) for i in range(1, 8)]
LOG = [2 / LN2 / (2 * i + 1) for i in range(0, 15)]
for name, s in (("sin", SIN), ("cos", COS), ("exp", EXP), ("atan", ATAN), ("log", LOG)):
    for i, v in enumerate(s):
        const("%s%d" % (name, i), v)
for i in range(-16, 17):
    const("e2_%d" % i, (LN2 * i / 16).exp() - 1 if i else 0)
for i in range(17):
    const("at_%d" % i, series_atan(D(i) / 16) if i else 0)

# ---- Program ----
MUL, ADD, SUB, DIV, REM, SPLIT, NONE, LOGB = range(8)
T = list(range(8))
K, KN, N16, POW = 8, 9, 10, 11          # a constant; the constant plus n; n/16; k
FIN, FINS, FINC, SEC = 1, 2, 3, 4       # last line: with the sign of the function, of a sine, of a cosine; second result, a cosine
ALWAYS, N0, ODD, SWAP, NEG, K0, WIDE = 1, 2, 3, 4, 5, 6, 7
LINES, LABELS, jumps = [], {}, []


def line(op, d, a, b, k=None, end=0):
    LINES.append([op, d, a, b, NAMES[k] if k else 0, end, 0, None])


def label(name): LABELS[name] = len(LINES)


def goto(cond, name):
    """After the line before"""
    LINES[-1][6:] = [cond, name]


def horner(dst, z, name, n):
    """dst = z * (c0 + z * (c1 + ...))"""
    line(MUL, dst, z, K, "%s%d" % (name, n - 1))
    for i in range(n - 2, -1, -1):
        line(ADD, dst, dst, K, "%s%d" % (name, i))
        line(MUL, dst, dst, z)


# t0: x without its sign. After REM the quadrant says which series
def trig(name, one):
    label(name)
    line(REM, 0, 0, K, "pi66")
    line(MUL, 1, 0, 0)
    goto(ODD, name + "_odd")
    for suffix, first in (("", one), ("_odd", "cos" if one == "sin" else "sin")):
        if suffix:
            label(name + suffix)
        if first == "sin":
            horner(2, 1, "sin", len(SIN))
            line(MUL, 2, 2, 0)
            line(ADD, 0, 0, 2, end=FINS if one == "sin" else FINC)
        else:
            horner(2, 1, "cos", len(COS))
            line(ADD, 0, K, 2, "one", end=FINS if one == "sin" else FINC)


trig("sin", "sin")
trig("cos", "cos")
label("tan")                                                    # and sine with cosine: WIDE
line(REM, 0, 0, K, "pi66")
line(MUL, 1, 0, 0)
horner(2, 1, "sin", len(SIN))
line(MUL, 2, 2, 0)
horner(3, 1, "cos", len(COS))
goto(WIDE, "both")
line(ADD, 2, 0, 2)
line(ADD, 3, K, 3, "one")
goto(ODD, "cot")
line(DIV, 0, 2, 3, end=FIN)
label("cot")
line(DIV, 0, 3, 2, end=FIN)
label("both")
line(NONE, 0, 0, 0)
goto(ODD, "both_odd")
line(ADD, 4, K, 3, "one", end=SEC)
line(ADD, 0, 0, 2, end=FINS)
label("both_odd")
line(ADD, 4, 0, 2, end=SEC)
line(ADD, 0, K, 3, "one", end=FINS)

label("exp")
line(SPLIT, 0, 0, K, "one")                                     # n = x * 16 to the nearest
line(SUB, 0, 0, N16)
line(MUL, 0, 0, K, "ln2")
horner(1, 0, "exp", len(EXP))
line(MUL, 1, 1, 0)
goto(N0, "exp_small")
line(ADD, 1, 1, 0)
line(MUL, 2, 1, KN, "e2_0")
line(ADD, 1, 1, 2)
line(ADD, 0, KN, 1, "e2_0", end=FIN)
label("exp_small")
line(ADD, 0, 0, 1, end=FIN)

# t0 the smaller, t1 the larger one. SWAP: |y| > |x|; NEG: x < 0
label("atan")
line(DIV, 0, 0, 1)
line(SPLIT, 0, 0, K, "one")
goto(N0, "atan_small")
line(SUB, 1, 0, N16)
line(MUL, 2, 0, N16)
line(ADD, 2, K, 2, "one")
line(DIV, 0, 1, 2)
label("atan_small")
line(MUL, 1, 0, 0)
horner(2, 1, "atan", len(ATAN))
line(MUL, 2, 2, 0)
goto(N0, "atan_direct")
line(ADD, 0, 0, 2)
goto(SWAP, "atan_table")
line(NONE, 0, 0, 0)
goto(NEG, "atan_table")
line(ADD, 0, KN, 0, "at_0", end=FIN)
label("atan_table")
line(ADD, 0, KN, 0, "at_0")
goto(ALWAYS, "atan_turn")
label("atan_direct")
line(NONE, 0, 0, 0)
goto(SWAP, "atan_sum")
line(NONE, 0, 0, 0)
goto(NEG, "atan_sum")
line(ADD, 0, 0, 2, end=FIN)
label("atan_sum")
line(ADD, 0, 0, 2)
label("atan_turn")
line(NONE, 0, 0, 0)
goto(SWAP, "atan_half")
line(SUB, 0, K, 0, "pi", end=FIN)
label("atan_half")
line(NONE, 0, 0, 0)
goto(NEG, "atan_obtuse")
line(SUB, 0, K, 0, "pio2", end=FIN)
label("atan_obtuse")
line(ADD, 0, K, 0, "pio2", end=FIN)

# t0 = x, t3 = y. FYL2XP1 starts at log1p, or at log_far if 1 + x is not between sqrt(1/2) and sqrt(2)
label("log_far")
line(ADD, 0, 0, K, "one")
goto(ALWAYS, "log")
label("log1p")
line(ADD, 1, 0, K, "two")
goto(ALWAYS, "log_div")
label("log")
line(LOGB, 0, 0, 0)                                             # x = 2^k m; t0 = m
line(ADD, 1, 0, K, "one")
line(SUB, 0, 0, K, "one")
label("log_div")
line(DIV, 0, 0, 1)
line(MUL, 1, 0, 0)
line(MUL, 2, 1, K, "log%d" % (len(LOG) - 1))
for i in range(len(LOG) - 2, 0, -1):
    line(ADD, 2, 2, K, "log%d" % i)
    line(MUL, 2, 2, 1)
line(MUL, 2, 2, 0)
line(MUL, 0, 0, K, "log0")
line(ADD, 0, 0, 2)
goto(K0, "log_near")
line(ADD, 0, 0, POW)
label("log_near")
line(MUL, 0, 0, 3, end=FIN)


def main():
    out = ["// Sequence control of the floating-point unit: program and constants.",
           "// Generated by ucode/fpu.py; do not edit.",
           "// A line: condition 3, target 8, end 3, constant 7, b 4, a 4, result 3, operation 3.",
           "// A constant: zero, sign, exponent 18, significand 68.",
           "module k6_fprog (", "    input  logic [7:0]  pc,", "    output logic [34:0] line,",
           "    input  logic [6:0]  k,", "    output logic [87:0] c,", "    // Where the functions start"]
    starts = ("sin", "cos", "tan", "exp", "atan", "log", "log1p", "log_far")
    out += ["    output logic [7:0][7:0] starts", ");"]
    out += ["    assign starts = {%s};" % ", ".join("8'd%d" % LABELS[s] for s in reversed(starts))]
    out += ["    localparam logic [34:0] PROG [%d] = '{" % len(LINES)]
    for i, (op, d, a, b, k, end, cond, to) in enumerate(LINES):
        w = cond << 32 | (LABELS[to] if to else 0) << 24 | end << 21 | k << 14 | b << 10 | a << 6 | d << 3 | op
        out.append("        35'h%09x%s  // %d %s" % (w, "," if i < len(LINES) - 1 else " ", i, " ".join(n for n, v in LABELS.items() if v == i)))
    out += ["    };", "    localparam logic [87:0] CONST [%d] = '{" % len(CONST)]
    for i, (name, v) in enumerate(CONST):
        out.append("        88'h%022x%s  // %d %s" % (v, "," if i < len(CONST) - 1 else " ", i, name))
    out += ["    };", "    assign line = pc < 8'd%d ? PROG[pc] : '0;" % len(LINES), "    assign c = k < 7'd%d ? CONST[k] : '0;" % len(CONST), "endmodule", ""]
    out = [x.rstrip() for x in out]
    with open(sys.argv[1], "w") as f:
        f.write("\n".join(out))
    print("%d lines, %d constants" % (len(LINES), len(CONST)))
    assert len(LINES) <= 256 and len(CONST) <= 128


if __name__ == "__main__":
    main()
