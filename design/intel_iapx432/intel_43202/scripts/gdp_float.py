"""Exact floating point of the iAPX 432 GDP in Python integers.

Written from 171860-004 pp.8-6 to 8-25, 10-45 to 10-62 and 12-17 to 12-28 without the RTL. The
host's x87 unit (gdp_model.Float) knows neither the exceptional results of faults, nor
unnormal numbers below its range, nor a remainder that is not finished; this model does.
check_float.py compares the two wherever both have an answer.

A magnitude is (m, e, more): m * 2**e, and a little above it if more is set.
"""
import math

import gdp_model as model

BIAS = 16383
WRAP = 32767                                           # C3


class Exact(model.Float):
    """Takes the place of gdp_model.Float. A Fault has the exceptional result, if there is one,
    and says if that was inexact."""

    def __init__(self, status=0, inexact_fault=False):
        self.trap = inexact_fault
        self.bits = {0: 64, 1: 53, 2: 24, 3: 64}[status >> 12 & 3]        # 3 is not defined: B38
        self.rounding = status >> 14 & 3               # 0 nearest, 1 up, 2 down, 3 toward zero

    def fault(self, kind, result, inexact=True):
        f = model.Fault(kind)
        f.result, f.inexact = result, inexact
        return f

    def cut(self, m, e, more, negative, low):
        """Round to a multiple of 2**low. Returns (multiple, was it inexact)."""
        if low <= e:
            whole, rest, half = m << e - low, 0, 1
        else:
            s = low - e
            whole, rest, half = m >> s, m & (1 << s) - 1, 1 << s - 1
        inexact = bool(rest or more)
        if self.rounding == 0:
            up = rest > half or rest == half and (more or whole & 1)
        else:
            up = inexact and self.rounding == (2 if negative else 1)
        return whole + up, inexact

    def pack(self, negative, m, e, more, bits):
        """A temporary real with this number of significant bits."""
        sign = negative << 79
        if m == 0:
            assert not more
            return sign
        if m.bit_length() < 66:                        # so that a cut never needs lost bits
            assert not more
        true = m.bit_length() - 1 + e
        n, inexact = self.cut(m, e, more, negative, true + 1 - bits)
        after = true + (n >> bits)
        fraction = n << 64 - bits >> (n >> bits)
        kind = model.OVERFLOW if after > BIAS else model.UNDERFLOW if true < 1 - BIAS else None        # B37
        if kind:
            exp = after + BIAS + (-WRAP if kind == model.OVERFLOW else WRAP) & 0x7FFF         # field of 15 bits
            raise self.fault(kind, sign | exp << 64 | fraction, inexact)
        if inexact and self.trap:                      # C4: the result before rounding, B39
            s = true - 63 - e
            raise self.fault(model.INEXACT, sign | true + BIAS << 64 | (m >> s if s >= 0 else m << -s))
        return sign | after + BIAS << 64 | fraction

    @staticmethod
    def parts(t, v):
        """Sign and magnitude of an operand of any type."""
        m, e = model.number(model.widen(t, v))
        return bool(v >> 8 * model.SIZE[t] - 1), abs(m), e

    def arith(self, op, types, vals):
        self.valid(op, types, vals)
        sa, ma, ea = self.parts(types[0], vals[0])
        if op == "SQT":
            if ma and sa:
                raise model.Fault(model.DOMAIN)
            s = 140 + (ea & 1)
            root = math.isqrt(ma << s)
            return self.pack(sa, root, (ea - s) // 2, root * root != ma << s, self.bits)
        sb, mb, eb = self.parts(types[1], vals[1])
        if op in ("DIV", "REM") and ma == 0:
            raise model.Fault(model.DOMAIN)
        if op == "MUL":
            return self.pack(sa != sb, ma * mb, ea + eb, False, self.bits)
        if op == "DIV":
            q, r = divmod(mb << 140, ma)
            return self.pack(sa != sb, q, eb - ea - 140, r != 0, self.bits)
        if op == "REM":
            return self.remainder((ma, ea), (sb, mb, eb))
        if op == "SUB":
            sa = not sa
        if ma == 0 or mb == 0:
            low = eb if ma == 0 else ea
        else:
            low = min(ea, eb)
        total = (-1) ** sa * (ma << ea - low if ma else 0) + (-1) ** sb * (mb << eb - low if mb else 0)
        negative = total < 0 if total else (sa if sa == sb else self.rounding == 2)       # Table 8-6
        return self.pack(negative, abs(total), low, False, self.bits)

    def remainder(self, divisor, dividend):
        """One step: up to 64 digits of the quotient, from its first digit that is not 0 (B27)."""
        (a, ea), (negative, b, eb) = divisor, dividend
        places = eb - ea                               # b * 2**places / a is the quotient
        if b == 0 or places < 0 and b < a << -places:
            return self.pack(negative, b, eb, False, 64)
        n, d = b << max(places, 0), a << max(-places, 0)
        digits = (n // d).bit_length()
        left = max(digits - 64, 0)                     # digits for later steps
        r = n % (d << left)
        return self.pack(negative, r, eb - max(places, 0), False, 64)

    def narrow(self, dst, v):
        self.valid("CVT", ("TR",), (v,))
        negative, m, e = self.parts("TR", v)
        if dst in model.FLOAT:
            bits, field = (24, 8) if dst == "SR" else (53, 11)
            sign = negative << bits + field - 1
            if m == 0:
                return sign
            top = (1 << field - 1) - 1
            true = m.bit_length() - 1 + e
            n, inexact = self.cut(m, e, False, negative, true + 1 - bits)
            after = true + (n >> bits)
            if after > top:
                raise self.fault(model.OVERFLOW, v, inexact)
            if true < 1 - top:
                raise self.fault(model.UNDERFLOW, v, inexact)   # B37
            if inexact and self.trap:
                raise self.fault(model.INEXACT, v)
            return sign | after + top << bits - 1 | n >> (n >> bits) & (1 << bits - 1) - 1
        if dst == "O" and negative and m:
            raise model.Fault(model.DOMAIN)            # B28
        n, inexact = self.cut(m, e, False, negative, 0)
        if n > ((1 << 32) - 1 if dst == "O" else (1 << 31) - (not negative)):
            raise self.fault(model.OVERFLOW, v, inexact)
        if inexact and self.trap:
            raise self.fault(model.INEXACT, v)
        return (-n if negative else n) & 0xFFFFFFFF
