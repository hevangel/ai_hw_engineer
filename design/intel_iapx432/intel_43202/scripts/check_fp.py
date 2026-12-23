#!/usr/bin/env python3
"""Checks of the transcribed iAPX 432 GDP R3.2 floating-point rules (ARM ch.8).

1. Table 8-6 (signed zeros) against IEEE 754 results computed by the host
   C library through Python floats. The host library is an external oracle,
   not derived from the transcription. Operand order follows ch.10:
   SUB = op2 - op1, DIV = op2 / op1, REM = remainder of op2 by op1 (sign of
   the dividend), LSS/LEQ = op1 < / <= op2. A "+0*" entry must be exactly a
   zero result whose sign depends on the rounding mode under IEEE 754.
2. The operand classifier (Tables 8-3 to 8-5) against Python's own decoding
   of short-real and real bit patterns.
3. The ch.8 list of operators that reject unnormal/pseudo-zero temporary
   reals [p.8-17] against the ch.12 fault table conditions.
Exit status is nonzero on failure.
"""
import csv, math, pathlib, random, struct, sys

SPEC = pathlib.Path(__file__).resolve().parent.parent / "spec"
FMT = {"sr": (8, 23, False), "r": (11, 52, False), "tr": (15, 63, True)}


def load(name):
    with open(SPEC / name) as f:
        return list(csv.DictReader((l for l in f if not l.startswith("#")),
                                   delimiter="\t"))


def classify(kind, bits):
    """Tables 8-3, 8-4, 8-5. Returns (class, valid)."""
    ew, fw, explicit = FMT[kind]
    frac = bits & ((1 << fw) - 1)
    msb = (bits >> fw) & 1 if explicit else None
    exp = (bits >> (fw + (1 if explicit else 0))) & ((1 << ew) - 1)
    emax = (1 << ew) - 1
    if not explicit:
        if exp == emax:
            return ("nan" if frac else "infinity"), False
        if exp == 0:
            return ("denormal" if frac else "zero"), frac == 0
        return "normal", True
    if exp == emax:
        return ("nan" if frac else "infinity"), False
    if exp == 0:
        if msb:
            return "pseudo-denormal", False
        return ("denormal" if frac else "zero"), frac == 0
    if msb:
        return "normal", True
    # valid except for the operators listed on p.8-17
    return ("unnormal" if frac else "pseudo-zero"), True


def zval(tok):
    return {"+0": 0.0, "-0": -0.0, "+V": 1.0, "-V": -1.0}[tok]


def ztok(x):
    if x == 0:
        return "-0" if math.copysign(1, x) < 0 else "+0"
    return "+V" if x > 0 else "-V"


def ieee(op, a, b):
    """Expected entry for operator op with op1=a, op2=b."""
    if op in ("ADD", "SUB"):
        x, y = (a, b) if op == "ADD" else (b, -a)
        r = x + y
        if r == 0 and math.copysign(1, x) != math.copysign(1, y):
            return "+0*"          # exact zero sum of opposite signs
        return ztok(r)
    if op == "MUL":
        return ztok(a * b)
    if op in ("DIV", "REM"):
        if a == 0:
            return "--"
        return ztok(b / a if op == "DIV" else math.fmod(b, a))
    tf = lambda c: "T" if c else "F"
    return {"SQT": lambda: ztok(math.sqrt(a)) if a >= 0 else "--",
            "NEG": lambda: ztok(-a), "ABS": lambda: ztok(abs(a)),
            "EQL": lambda: tf(a == b), "EQZ": lambda: tf(a == 0),
            "LSS": lambda: tf(a < b), "LEQ": lambda: tf(a <= b),
            "PTV": lambda: tf(a > 0), "NTV": lambda: tf(a < 0)}[op]()


def main():
    errors, cells = [], 0
    for row in load("gdp_r32_signed_zeros.tsv"):
        a, b = zval(row["op1"]), zval(row["op2"])
        for op, got in row.items():
            if op in ("op1", "op2") or not got:
                continue
            cells += 1
            want = ieee(op, a, b)
            if got != want:
                errors.append(f"Table 8-6 {row['op1']} {row['op2']} {op}: "
                              f"manual {got}, IEEE {want}")
    rng = random.Random(432)
    specials = [0, 1, 0x7F800000, 0x7F800001, 0x00000001, 0x80000000,
                0x007FFFFF, 0xFF800000]
    samples = 0
    for kind, size, code in (("sr", 4, ">f"), ("r", 8, ">d")):
        width = size * 8
        pats = specials if kind == "sr" else [
            0, 0x7FF0000000000000, 0x7FF0000000000001, 1, 1 << 63]
        pats = pats + [rng.getrandbits(width) for _ in range(20000)]
        for p in pats:
            x = struct.unpack(code, p.to_bytes(size, "big"))[0]
            cls, valid = classify(kind, p)
            if math.isnan(x):
                want = "nan"
            elif math.isinf(x):
                want = "infinity"
            elif x == 0:
                want = "zero"
            elif abs(x) < (2.0 ** -126 if kind == "sr" else 2.0 ** -1022):
                want = "denormal"
            else:
                want = "normal"
            samples += 1
            if cls != want or valid != (want in ("zero", "normal")):
                errors.append(f"{kind} {p:#x}: classified {cls}, host {want}")
    unnorm_ops = {"SQT_TR", "DIV_TR", "REM_TR", "DIV_TR_SR", "DIV_TR_R",
                  "EQL_TR", "EQZ_TR", "LSS_TR", "LEQ_TR", "PTV_TR", "NTV_TR",
                  "CVT_TR_O", "CVT_TR_I", "CVT_TR_SR", "CVT_TR_R"}  # p.8-17
    in_table = {d["mnemonic"] for d in load("gdp_r32_data_faults.tsv")
                if "unnormalized" in d["condition"]}
    for m in sorted(unnorm_ops ^ in_table):
        side = "p.8-17 only" if m in unnorm_ops else "ch.12 only"
        errors.append(f"unnormal-operand list mismatch: {m} ({side})")
    for e in errors:
        print("FAIL:", e)
    print(f"{cells} signed-zero cells, {samples} classified patterns, "
          f"{len(unnorm_ops)} unnormal-rejecting operators, "
          f"{len(errors)} errors")
    return 1 if errors else 0


if __name__ == "__main__":
    sys.exit(main())
