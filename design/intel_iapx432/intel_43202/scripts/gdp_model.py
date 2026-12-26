"""Results and faults of the iAPX 432 data operators (spec section 6).

Integers use Python's exact arithmetic. Floating point uses the host's x87 unit
(x87_ref.c), which knows nothing of the GDP; the GDP's own rules (invalid operands,
fault instead of a special value) come from spec 6.2. The manual does not say what
result valid unnormal operands give; they are normalized first (ASSUMPTION B26).
"""
import ctypes
import os
import struct
import subprocess

DOMAIN, OVERFLOW, UNDERFLOW, INEXACT = "Domain Error", "Overflow", "Underflow", "Inexact"
FLOAT = ("SR", "R", "TR")
SIZE = {"C": 1, "SO": 2, "SI": 2, "O": 4, "I": 4, "SR": 4, "R": 8, "TR": 10}


class Fault(Exception):
    pass


class Unsupported(Exception):
    pass


def load_x87(directory):
    src = os.path.join(os.path.dirname(os.path.abspath(__file__)), "x87_ref.c")
    lib = os.path.join(directory, "x87_ref.so")
    subprocess.run(["gcc", "-O1", "-shared", "-fPIC", "-o", lib, src], check=True)
    return ctypes.CDLL(lib)


# ------------------------------------------------------------------ integers
def signed(v, n):
    return v - (1 << n) if v >> (n - 1) else v


def integer(op, t, ops):
    n = 8 * SIZE[t]
    top, sg = (1 << n) - 1, t in ("SI", "I")
    val = [signed(v, n) if sg else v for v in ops]

    def fit(v):
        lo, hi = (-(1 << (n - 1)), (1 << (n - 1)) - 1) if sg else (0, top)
        if not lo <= v <= hi:
            raise Fault(OVERFLOW)
        return v & top

    if op in ("ZRO", "ONE"):
        return op == "ONE"
    a = ops[0]
    if op == "MOV":
        return a
    if op == "NOT":
        return a ^ top
    if op == "NEG":
        return fit(-val[0])
    if op in ("INC", "DEC"):
        return fit(val[0] + (1 if op == "INC" else -1))
    if op == "EQZ":
        return a == 0
    if op == "NEZ":
        return a != 0
    if op == "PTV":
        return val[0] > 0
    if op == "NTV":
        return val[0] < 0
    if op == "SIG":
        return a.bit_length() - 1 if a else n
    b = ops[1]
    if op in ("AND", "IOR", "XOR", "EQV"):
        return {"AND": a & b, "IOR": a | b, "XOR": a ^ b, "EQV": a ^ b ^ top}[op]
    if op in ("EQL", "NEQ", "LSS", "LEQ"):
        return {"EQL": a == b, "NEQ": a != b, "LSS": val[0] < val[1], "LEQ": val[0] <= val[1]}[op]
    if op in ("ADD", "SUB", "MUL"):
        return fit({"ADD": val[1] + val[0], "SUB": val[1] - val[0], "MUL": val[1] * val[0]}[op])
    if op in ("DIV", "REM"):
        if a == 0:
            raise Fault(DOMAIN)
        q = abs(val[1]) // abs(val[0])
        if (val[0] < 0) != (val[1] < 0):
            q = -q
        if op == "DIV":
            return fit(q)
        return (val[1] - q * val[0]) & top
    if op in ("EXT", "INS"):
        start, width = a & (n - 1), ((a >> 8) & (n - 1)) + 1
        field = (1 << width) - 1
        if op == "EXT":
            return ((b >> start) | (b << (n - start))) & field
        for i in range(width):                       # bits past the top wrap to bit 0
            p = (start + i) % n
            ops[2] = ops[2] & ~(1 << p) | ((b >> i) & 1) << p
        return ops[2]
    if op == "IDX":                                   # B12
        scaled = b << (a & 15)
        return (scaled & 0x7FF) | ((a >> 16) + ((scaled >> 11 & 0x3FFF) << 2) & 0xFFFF) << 16
    if op == "MIR":
        lo, hi, v = signed(a & top, n), signed(a >> n, n), signed(b, n)
        if v < lo:
            raise Fault(UNDERFLOW)
        if v > hi:
            raise Fault(OVERFLOW)
        return b
    raise Unsupported(op)


def convert_integer(src, dst, v):
    if src in ("SI", "I"):
        v = signed(v, 8 * SIZE[src])
    n = 8 * SIZE[dst]
    lo, hi = (-(1 << (n - 1)), (1 << (n - 1)) - 1) if dst in ("SI", "I") else (0, (1 << n) - 1)
    if not lo <= v <= hi:
        raise Fault(OVERFLOW)
    return v & ((1 << n) - 1)


# ------------------------------------------------------------ floating point
def classify(t, v):
    """zero, normal, unnormal (pseudo-zero included) or invalid (spec 6.2)."""
    f, e = {"SR": (23, 8), "R": (52, 11), "TR": (64, 15)}[t]
    frac, exp = v & ((1 << f) - 1), v >> f & ((1 << e) - 1)
    if exp == (1 << e) - 1 or (exp == 0 and frac):
        return "invalid"
    if exp == 0:
        return "zero"
    return "normal" if t != "TR" or frac >> 63 else "unnormal"


def widen(t, v):
    """The same number as a temporary real."""
    if t == "TR":
        return v
    f, e, bias = {"SR": (23, 8, 127), "R": (52, 11, 1023)}[t]
    frac, exp, sign = v & ((1 << f) - 1), v >> f & ((1 << e) - 1), v >> (f + e)
    if exp == 0:
        return sign << 79
    return sign << 79 | (exp - bias + 16383) << 64 | 1 << 63 | frac << (63 - f)


def normalize(v):
    """A temporary real with the leading bit set, if its exponent allows that."""
    frac, exp, sign = v & (1 << 64) - 1, v >> 64 & 0x7FFF, v >> 79
    if frac == 0:
        return sign << 79
    s = 64 - frac.bit_length()
    if exp <= s:
        raise Unsupported("unnormal too small to normalize")
    return sign << 79 | exp - s << 64 | frac << s


def number(v):
    """A temporary real as (integer, power of two)."""
    m = v & (1 << 64) - 1
    return (-m if v >> 79 else m), (v >> 64 & 0x7FFF) - 16383 - 63


def is_partial(divisor, dividend, r):
    """r is a legal result of one remainder step: exact, no larger, same sign."""
    (a, ea), (b, eb), (c, ec) = number(divisor), number(dividend), number(r)
    e = min(ea, eb, ec)
    a, b, c = abs(a) << ea - e, b << eb - e, c << ec - e
    return (b - c) % a == 0 and abs(c) < abs(b) and dividend >> 79 == r >> 79


def from_int(v):
    if v == 0:
        return 0
    m = abs(v)
    s = 64 - m.bit_length()
    return (v < 0) << 79 | (16383 + 63 - s) << 64 | m << s


class Float:
    def __init__(self, x87, status=0, inexact_fault=False):
        """status is the context status word: precision 13:12, rounding 15:14."""
        self.x87, self.trap = x87, inexact_fault
        pc = {0: 3, 1: 2, 2: 0}[status >> 12 & 3]
        rc = {0: 0, 1: 2, 2: 1, 3: 3}[status >> 14 & 3]
        self.cw = 0x3F | pc << 8 | rc << 10

    def valid(self, op, types, vals):
        strict = op in ("SQT", "EQL", "EQZ", "LSS", "LEQ", "PTV", "NTV", "CVT")
        for i, (t, v) in enumerate(zip(types, vals)):
            c = classify(t, v)
            if c == "invalid" or (c == "unnormal" and (strict or (op in ("DIV", "REM") and i == 0))):
                raise Fault(DOMAIN)

    def finish(self, sw, value, tiny):
        if sw & 8:
            raise Fault(OVERFLOW)
        if sw & 16 or tiny:
            raise Fault(UNDERFLOW)
        if sw & 32 and self.trap:
            raise Fault(INEXACT)
        return value

    def arith(self, op, types, vals):
        self.valid(op, types, vals)
        a = normalize(widen(types[0], vals[0]))
        b = normalize(widen(types[1], vals[1])) if op != "SQT" else None
        if op == "REM":
            return self.remainder(a, b)
        if op == "DIV" and not a << 1 & (1 << 80) - 1 or op == "SQT" and a >> 79 and a != 1 << 79:
            raise Fault(DOMAIN)
        out = ctypes.create_string_buffer(10)
        sw = self.x87.x87_op({"ADD": 0, "SUB": 1, "MUL": 2, "DIV": 3, "SQT": 4}[op], a.to_bytes(10, "little"),
                             None if b is None else b.to_bytes(10, "little"), self.cw, out)
        r = int.from_bytes(out.raw, "little")
        return self.finish(sw, r, r >> 64 & 0x7FFF == 0 and r & (1 << 64) - 1)

    def remainder(self, a, b):
        """The complete remainder, when one step can give it (ASSUMPTION B27)."""
        if not a << 1 & (1 << 80) - 1:
            raise Fault(DOMAIN)
        (m, ea), (n, eb) = number(a), number(b)
        if n == 0 or eb < ea and abs(n) < abs(m) << ea - eb:
            return b
        if eb - ea >= 63:
            raise Unsupported("remainder that may need several steps")
        r = (abs(n) << max(eb - ea, 0)) % (abs(m) << max(ea - eb, 0))
        if r == 0:
            return b >> 79 << 79
        s = 64 - r.bit_length()
        exp = min(ea, eb) + 16383 + 63 - s
        if exp < 1:
            raise Fault(UNDERFLOW)
        return b >> 79 << 79 | exp << 64 | r << s

    def compare(self, op, t, vals):
        self.valid(op, (t,) * 2, vals)

        def key(v):
            v = widen(t, v)
            m = v & (1 << 79) - 1
            return -m if v >> 79 else m
        a = key(vals[0])
        b = key(vals[1]) if len(vals) > 1 and op in ("EQL", "LSS", "LEQ") else 0
        return {"EQL": a == b, "LSS": a < b, "LEQ": a <= b, "EQZ": a == 0, "PTV": a > 0, "NTV": a < 0}[op]

    def narrow(self, dst, v):
        self.valid("CVT", ("TR",), (v,))
        out = ctypes.create_string_buffer(10)
        size = SIZE[dst]
        sw = self.x87.x87_store(size if dst in FLOAT else 0, v.to_bytes(10, "little"), self.cw, out)
        if dst in FLOAT:
            r = int.from_bytes(out.raw[:size], "little")
            f = 23 if dst == "SR" else 52
            return self.finish(sw, r, r >> f & (255 if dst == "SR" else 2047) == 0 and r & (1 << f) - 1)
        if dst == "O" and v >> 79 and v != 1 << 79:
            raise Fault(DOMAIN)                       # B28
        i = struct.unpack("<q", out.raw[:8])[0]
        lo, hi = (0, (1 << 32) - 1) if dst == "O" else (-(1 << 31), (1 << 31) - 1)
        if sw & 1 or not lo <= i <= hi:
            raise Fault(OVERFLOW)
        return self.finish(sw & 32, i & 0xFFFFFFFF, False)


def types_of(mnemonic):
    """Operator, source types and destination type of a data operator."""
    op, *t = mnemonic.split("_")
    if op == "CVT":
        return op, [t[0]], t[1]
    if op in ("ADD", "SUB", "MUL", "DIV") and t[-1] in FLOAT:
        return op, [t[0], t[-1]], "TR"
    return op, None, t[0]


def execute(mnemonic, vals, fpu):
    """Result of a data operator, or Fault. vals are unsigned images of the operands."""
    op, src, t = types_of(mnemonic)
    if op == "CVT":
        s = src[0]
        if s in FLOAT:
            if t == "TR":
                fpu.valid("WIDEN", (s,), vals)
                return widen(s, vals[0])
            return fpu.narrow(t, vals[0])
        if t == "TR":
            return from_int(signed(vals[0], 32) if s == "I" else vals[0])
        return convert_integer(s, t, vals[0])
    if t not in FLOAT:
        return int(integer(op, t, list(vals)))
    if op in ("ADD", "SUB", "MUL", "DIV", "REM", "SQT"):
        return fpu.arith(op, src or [t] * len(vals), vals)
    if op in ("EQL", "LSS", "LEQ", "EQZ", "PTV", "NTV"):
        return int(fpu.compare(op, t, vals))
    top = 1 << (8 * SIZE[t] - 1)
    if op in ("NEG", "ABS") and classify(t, vals[0]) == "invalid":
        raise Fault(DOMAIN)
    if op in ("MOV", "ZRO", "NEG", "ABS"):
        return {"MOV": lambda: vals[0], "ZRO": lambda: 0, "NEG": lambda: vals[0] ^ top,
                "ABS": lambda: vals[0] & (top - 1)}[op]()
    raise Unsupported(mnemonic)
