"""Host-independent model of the libm calls in QEMU's x87 helpers.

QEMU 5.0 (Unicorn 2.1.4) computes FSIN, FCOS, FSINCOS, FPTAN, FPATAN,
F2XM1, FYL2X and FYL2XP1 by converting ST0/ST1 to double, calling the host
C library (sin, cos, tan, atan2, pow, log) and converting back
(target/i386/fpu_helper.c). Those library results depend on the host's
glibc build and CPU (glibc 2.34 here rounds about 0.2% of sin results
differently from the correctly rounded value, measured with mpmath).

The oracle therefore replaces each libm result by the correctly rounded
double (mpmath at 320 bits, round to nearest even). Everything else in the
helpers stays as QEMU does it: the floatx80 to double conversion in the
current rounding mode, the MAXTAN range check, the double arithmetic
around the call (pow(2, x) - 1.0, log(x) / log(2.0) * y) and the stack
updates. ASSUMPTION (spec.md): a correctly rounded libm is the reference
for these instructions.
"""
from fractions import Fraction
import math
import struct

import mpmath

MAXTAN = 9223372036854775808.0
LOG2 = float.fromhex("0x1.62e42fefa39efp-1")      # glibc log(2.0), correctly rounded


def split80(v):
    return v >> 79, (v >> 64) & 0x7fff, v & ((1 << 64) - 1)


def x80_from_parts(mant, exp):
    return (exp << 64) | mant


def round_to_double(q, mode=0):
    """Round a nonzero Fraction to an IEEE double: 0 nearest even, 1 down,
    2 up, 3 toward zero (FCW.RC encoding). Returns the bit pattern."""
    sign = 1 if q < 0 else 0
    a = -q if sign else q
    # exponent e with 2^e <= a < 2^(e+1)
    e = a.numerator.bit_length() - a.denominator.bit_length()
    if Fraction(2) ** e > a:
        e -= 1
    e = max(e, -1022)
    scale = Fraction(2) ** (52 - e)
    m = a * scale                      # significand in units of the last place
    n = m.numerator // m.denominator
    rem = m - n
    inc = False
    if rem:
        if mode == 0:
            inc = rem > Fraction(1, 2) or (rem == Fraction(1, 2) and n & 1)
        elif mode == 1:
            inc = sign == 1
        elif mode == 2:
            inc = sign == 0
    n += inc
    if n >= 1 << 53:
        n >>= 1
        e += 1
    if e > 1023:
        if mode == 3 or (mode == 1 and not sign) or (mode == 2 and sign):
            return (sign << 63) | 0x7fefffffffffffff
        return (sign << 63) | 0x7ff0000000000000
    if n < 1 << 52:                    # subnormal (e == -1022)
        return (sign << 63) | n
    return (sign << 63) | ((e + 1023) << 52) | (n - (1 << 52))


def x80_to_double_bits(v, mode):
    """floatx80_to_float64 for valid encodings (zero, normal, denormal, inf, NaN)."""
    s, e, m = split80(v)
    if e and not m >> 63:
        return 0xfff8000000000000                       # invalid encoding: default NaN
    if e == 0x7fff:
        if m & ((1 << 63) - 1):
            frac = (m >> 11) & ((1 << 52) - 1)
            return (s << 63) | 0x7ff0000000000000 | frac if frac else 0xfff8000000000000
        return (s << 63) | 0x7ff0000000000000
    if m == 0:
        return s << 63
    q = Fraction(m, 1 << 63) * Fraction(2) ** (max(e, 1) - 16383)
    return round_to_double(-q if s else q, mode)


def double_bits_to_x80(b):
    """float64_to_floatx80 (exact)."""
    s = b >> 63
    e = (b >> 52) & 0x7ff
    f = b & ((1 << 52) - 1)
    if e == 0x7ff:
        if f:
            return (s << 79) | (0x7fff << 64) | (1 << 63) | (f << 11)
        return (s << 79) | (0x7fff << 64) | (1 << 63)
    if e == 0:
        if f == 0:
            return s << 79
        shift = 53 - f.bit_length()
        f <<= shift
        e = 1 - shift
        return (s << 79) | ((e + 0x3c00) << 64) | (f << 11)
    return (s << 79) | ((e + 0x3c00) << 64) | (((1 << 52) | f) << 11)


def bits(d):
    return struct.unpack("<Q", struct.pack("<d", d))[0]


def flt(b):
    return struct.unpack("<d", struct.pack("<Q", b))[0]


def _cr(fn, *args):
    """Correctly rounded fn(args) as a double bit pattern (None if not finite)."""
    with mpmath.workprec(320):
        r = fn(*[mpmath.mpf(a) for a in args])
        if not mpmath.isfinite(r) or r == 0:
            return None
        # _mpf_ = (sign, mantissa, exponent, bit count); man_exp drops the sign.
        sign, man, exp, _ = mpmath.mpf(r)._mpf_
        q = Fraction(int(man)) * Fraction(2) ** int(exp)
        return round_to_double(-q if sign else q, 0)


def cr_sin(x):
    return _cr(mpmath.sin, x)


def cr_cos(x):
    return _cr(mpmath.cos, x)


def cr_tan(x):
    return _cr(mpmath.tan, x)


def cr_atan2(y, x):
    return _cr(mpmath.atan2, y, x)


def cr_log(x):
    return _cr(mpmath.log, x)


def cr_exp2(x):
    # Outside +-1100 the double result is +inf or +0, which glibc returns
    # exactly; mpmath would build the huge power itself.
    if abs(x) > 1100:
        return None
    return _cr(lambda t: mpmath.power(2, t), x)


TRANSCENDENTAL = {0xf0: "f2xm1", 0xf1: "fyl2x", 0xf2: "fptan", 0xf3: "fpatan",
                  0xf9: "fyl2xp1", 0xfb: "fsincos", 0xfe: "fsin", 0xff: "fcos"}


def model(modrm, cw, st0, st1):
    """Results of a QEMU transcendental helper with a correctly rounded libm.

    Returns {ST index after the instruction: 80-bit value} for the values
    that come from a libm call, or {} when QEMU takes a path without one
    (out-of-range argument, C2 set) or the call has an exact special result
    (NaN, infinity or zero arguments), which glibc already returns
    correctly.
    """
    mode = (cw >> 10) & 3
    d0b = x80_to_double_bits(st0, mode)
    d0 = flt(d0b)
    name = TRANSCENDENTAL[modrm]
    if name in ("fsin", "fcos", "fsincos", "fptan"):
        if d0 > MAXTAN or d0 < -MAXTAN or not math.isfinite(d0) or d0 == 0:
            return {}
        if name == "fsin":
            r = cr_sin(d0)
            return {0: double_bits_to_x80(r)} if r is not None else {}
        if name == "fcos":
            r = cr_cos(d0)
            return {0: double_bits_to_x80(r)} if r is not None else {}
        if name == "fsincos":
            # ST(1) = sin, then push cos
            s, c = cr_sin(d0), cr_cos(d0)
            out = {}
            if s is not None:
                out[1] = double_bits_to_x80(s)
            if c is not None:
                out[0] = double_bits_to_x80(c)
            return out
        r = cr_tan(d0)                             # ST(1) = tan, ST(0) = 1.0
        return {1: double_bits_to_x80(r)} if r is not None else {}
    d1 = flt(x80_to_double_bits(st1, mode))
    if name == "fpatan":
        if not (math.isfinite(d0) and math.isfinite(d1)) or d1 == 0:
            return {}
        r = cr_atan2(d1, d0)
        return {0: double_bits_to_x80(r)} if r is not None else {}
    if name == "f2xm1":
        if not math.isfinite(d0) or d0 == 0:
            return {}
        p = cr_exp2(d0)
        if p is None:
            return {}
        return {0: double_bits_to_x80(bits(flt(p) - 1.0))}
    if name == "fyl2x":
        if not (d0 > 0.0 and math.isfinite(d0)) or not math.isfinite(d1):
            return {}
        lg = cr_log(d0)
        v = (flt(lg) if lg is not None else 0.0) / LOG2 * d1
        return {0: double_bits_to_x80(bits(v))}
    # fyl2xp1
    t = d0 + 1.0
    if not (t > 0.0 and math.isfinite(t)) or not math.isfinite(d1):
        return {}
    lg = cr_log(t)
    v = (flt(lg) if lg is not None else 0.0) / LOG2 * d1
    return {0: double_bits_to_x80(bits(v))}
