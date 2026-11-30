#!/usr/bin/env python3
"""Am29027 transaction-level oracle and vector generator.

Contract: Am29027 datasheet, Publication # 09114 Rev. C Amendment /0
(October 1989), in the 1990 29K Family Data Book (PDF pages 117-193 of
the archive copy). All arithmetic is exact (Fraction); rounding is
implemented per datasheet Appendix B.

Deterministic vector generation only: the random streams use a fixed
seeded LCG so the vectors are reproducible bit-for-bit.
"""
import argparse
import sys
from fractions import Fraction

MASK64 = (1 << 64) - 1
MASK32 = (1 << 32) - 1

# ---------------------------------------------------------------- formats
FMT_IEEE_SP, FMT_IEEE_DP, FMT_DEC_F, FMT_DEC_D, FMT_DEC_G, FMT_IBM_SP, FMT_IBM_DP = range(7)
PFF_DECODING = {0: FMT_IEEE_SP, 1: FMT_DEC_F, 2: FMT_DEC_F, 3: FMT_IBM_SP}
PFF_DBL = {FMT_IEEE_SP: FMT_IEEE_DP, FMT_DEC_F: FMT_DEC_D, FMT_DEC_G: FMT_DEC_G, FMT_IBM_SP: FMT_IBM_DP}

# rounding modes (mode register RMS)
RM_NEAREST_EVEN, RM_MINUS_INF, RM_PLUS_INF, RM_ZERO, RM_NEAREST_DEC, RM_AWAY = range(6)


class FPVal:
    """Exact floating-point value: sign (0/1), kind, exp (unbiased,
    base `radix`), mant (Fraction in [1, radix) for normals; <1 for
    IEEE denormals; for a NaN the payload as 1.f). kind: 'num', 'zero',
    'inf', 'nan_q', 'nan_s', 'res' (DEC reserved operand).
    ef is the stored biased exponent field of an IBM operand, which a
    BS=High cancellation leaves unchanged."""
    __slots__ = ('sign', 'kind', 'exp', 'mant', 'radix', 'ef')

    def __init__(self, sign, kind, exp=0, mant=Fraction(0), radix=2,
                 ef=None):
        self.sign = sign
        self.kind = kind
        self.exp = exp
        self.mant = mant
        self.radix = radix
        self.ef = ef

    def with_sign(self, sign):
        """The same value with another sign bit."""
        return FPVal(sign, self.kind, self.exp, self.mant, self.radix,
                     self.ef)

    def exact(self):
        """Exact rational value (0 for specials)."""
        if self.kind == 'zero':
            return Fraction(0)
        if self.kind == 'num':
            v = self.mant * (Fraction(self.radix) ** self.exp)
            return -v if self.sign else v
        return None  # inf/nan/res


SPECIALS = ('inf', 'nan_q', 'nan_s', 'res')


def fp_is_ieee(fmt):
    return fmt in (FMT_IEEE_SP, FMT_IEEE_DP)


def fp_is_dec(fmt):
    return fmt in (FMT_DEC_F, FMT_DEC_D, FMT_DEC_G)


def fp_is_ibm(fmt):
    return fmt in (FMT_IBM_SP, FMT_IBM_DP)


def fmt_radix(fmt):
    return 16 if fp_is_ibm(fmt) else 2


def fmt_is_single(fmt):
    return fmt in (FMT_IEEE_SP, FMT_DEC_F, FMT_IBM_SP)


def fmt_bias(fmt):
    if fmt == FMT_IEEE_SP:
        return 127
    if fmt == FMT_IEEE_DP:
        return 1023
    if fmt in (FMT_DEC_F, FMT_DEC_D):
        return 128
    if fmt == FMT_DEC_G:
        return 1024
    return 64  # IBM


def fmt_expbits(fmt):
    if fmt == FMT_IEEE_SP:
        return 8
    if fmt == FMT_IEEE_DP:
        return 11
    if fmt == FMT_DEC_G:
        return 11
    if fmt in (FMT_DEC_F, FMT_DEC_D):
        return 8
    return 7  # IBM


def fmt_fracbits(fmt):
    if fmt == FMT_IEEE_SP:
        return 23
    if fmt == FMT_IEEE_DP:
        return 52
    if fmt == FMT_DEC_F:
        return 23
    if fmt == FMT_DEC_D:
        return 55
    if fmt == FMT_DEC_G:
        return 52
    if fmt == FMT_IBM_SP:
        return 24
    return 56  # IBM DP


def fmt_min_exp(fmt):
    """Minimum unbiased scientific exponent of a normal number
    (mantissa in [1, radix))."""
    b = fmt_bias(fmt)
    if fp_is_ieee(fmt):
        return 1 - b
    if fp_is_dec(fmt):
        return -b          # min normal = 0.5 * 2^(1-bias) -> sci 2^(1-bias-1)
    return -65             # IBM: min normal = 0.1 x 16^0 = 16^-65


def fmt_max_exp(fmt):
    """Maximum unbiased scientific exponent of a finite number (mantissa
    in [1, radix)). DEC loses one more power of the radix than the field
    count suggests: the field form holds mant/2 (0.1f), so the largest
    finite value sits at field max - 1."""
    b = fmt_bias(fmt)
    if fp_is_ieee(fmt):
        ebits = fmt_expbits(fmt)
        return (1 << ebits) - 2 - b  # e_max field minus bias
    if fp_is_dec(fmt):
        return (1 << fmt_expbits(fmt)) - 2 - b
    return 62   # IBM: characteristic 127 -> value < 16^63


def fmt_max_trap_shift(fmt):
    """IEEE trapped operation exponent adjustment."""
    return 192 if fmt == FMT_IEEE_SP else 1536


# ------------------------------------------------------------- decode/encode
def decode_fp(fmt, word):
    """Decode a 64-bit register word (FP in the high bits) into FPVal.
    For single-precision formats the 32-bit field word is passed (it is
    kept in the high half of the register)."""
    if fmt_is_single(fmt):
        sign = (word >> 31) & 1
        word = (word & MASK32) << 32
    else:
        sign = (word >> 63) & 1
    if fp_is_ieee(fmt):
        base = 32 if fmt_is_single(fmt) else 0
        eb = fmt_expbits(fmt)
        fb = fmt_fracbits(fmt)
        e = (word >> (base + fb)) & ((1 << eb) - 1)
        f = (word >> base) & ((1 << fb) - 1)
        emax = (1 << eb) - 1
        if e == emax:
            if f:
                kind = 'nan_q' if (f >> (fb - 1)) & 1 else 'nan_s'
                # the payload rides in mant as 1.f, so it survives a
                # precision conversion (the top fraction bits are kept)
                return FPVal(sign, kind,
                             mant=Fraction((1 << fb) | f, 1 << fb))
            return FPVal(sign, 'inf')
        if e == 0:
            if f == 0:
                return FPVal(sign, 'zero')
            # denormal: value = (-1)^s * 2^(1-bias) * 0.f
            mant = Fraction(f, 1 << fb)
            return FPVal(sign, 'num', 1 - fmt_bias(fmt), mant)
        mant = Fraction(1 << fb) + f
        mant /= (1 << fb)
        return FPVal(sign, 'num', e - fmt_bias(fmt), mant)
    if fp_is_dec(fmt):
        base = 32 if fmt_is_single(fmt) else 0
        eb = fmt_expbits(fmt)
        fb = fmt_fracbits(fmt)
        e = (word >> (base + fb)) & ((1 << eb) - 1)
        f = (word >> base) & ((1 << fb) - 1)
        if e == 0:
            if sign:
                return FPVal(sign, 'res')
            return FPVal(sign, 'zero')
        # value = (-1)^s * 2^(e-bias) * 0.1f ; scientific mant = 1.f with
        # exp_sci = e - bias - 1 (0.1f == 1.f/2)
        mant = Fraction((1 << fb) + f, 1 << fb)  # 1.f
        return FPVal(sign, 'num', e - fmt_bias(fmt) - 1, mant)
    # IBM
    base = 32 if fmt_is_single(fmt) else 0
    eb = 7
    fb = fmt_fracbits(fmt)
    e = (word >> (base + fb)) & ((1 << eb) - 1)
    f = (word >> base) & ((1 << fb) - 1)
    if f == 0:
        # true zero (sign and exponent zero) or floating-point zero
        return FPVal(sign, 'zero', ef=e)
    # value = (-1)^s * 16^(e-64) * 0.f ; scientific mant = 0.f * 16 with
    # exp_sci = e - 64 - 1
    mant = Fraction(f, 1 << fb) * 16
    exp = e - 64 - 1
    # normalize mant into [1, 16)
    while mant >= 16:
        mant /= 16
        exp += 1
    while mant < 1:
        mant *= 16
        exp -= 1
    return FPVal(sign, 'num', exp, mant, radix=16, ef=e)


def decode_int(word, single):
    """64-bit register word as integer (LSB-aligned)."""
    if single:
        v = word & MASK32
        v = word & MASK32
        if v & 0x80000000:
            v -= 1 << 32
        return v
    v = word & MASK64
    if v & (1 << 63):
        v -= 1 << 64
    return v


def round_fraction(x, rm, sign):
    """Round exact Fraction x (magnitude, >=0) to an integer per RMS.
    Returns (integer magnitude >= 0, inexact bool)."""
    if x.denominator == 1:
        return x.numerator, False
    n = x.numerator // x.denominator  # floor
    rem = x - n
    inexact = True
    if rm == RM_NEAREST_EVEN or rm == RM_NEAREST_DEC:
        if rem > Fraction(1, 2):
            n += 1
        elif rem == Fraction(1, 2):
            if rm == RM_NEAREST_DEC:
                n += 1  # ties away (greater magnitude)
            else:
                if n & 1:
                    n += 1  # ties to even
        else:
            pass  # floor
    elif rm == RM_MINUS_INF:
        if sign == 1:
            n += 1  # toward minus infinity: magnitudes round UP for negatives
    elif rm == RM_PLUS_INF:
        if sign == 0:
            n += 1  # toward plus infinity: magnitudes round UP for positives
    elif rm == RM_ZERO:
        pass  # floor
    elif rm == RM_AWAY:
        n += 1
    return n, inexact


def encode_fp(fmt, sign, exp, mant, rms, mode, flags_in=None):
    """Encode exact (sign, exp, mant>=0) into fmt. mant may be Fraction.
    Returns (word64, flags dict with keys X V U R Z set 0/1). The word
    is the 64-bit register word: single-precision field words occupy the
    high half (bits 63-32).

    mode: dict with keys SU, TRP, SAT (IEEE) and generic conventions.
    """
    fl = {'X': 0, 'V': 0, 'U': 0, 'R': 0, 'Z': 0}
    if flags_in:
        fl.update(flags_in)
    radix = fmt_radix(fmt)

    def place(eb, fb, sign, e_field, f):
        w32 = (sign << (eb + fb)) | (e_field << fb) | f
        return (w32 << 32) if fmt_is_single(fmt) else w32

    if mant == 0:
        # zero result: DEC zero has positive sign; IEEE/IBM keep the sign
        if fp_is_dec(fmt):
            return 0, fl
        return place(fmt_expbits(fmt), fmt_fracbits(fmt), sign, 0, 0), fl
    if mant < 0:
        sign ^= 1
        mant = -mant
    # normalize mant into [1, radix)
    exp_sci = exp
    while mant >= radix:
        mant /= radix
        exp_sci += 1
    while mant < 1:
        mant *= radix
        exp_sci -= 1
    fb = fmt_fracbits(fmt)
    eb = fmt_expbits(fmt)
    bias = fmt_bias(fmt)

    if fp_is_ieee(fmt):
        # scientific mant in [1,2); normal if min_exp <= exp_sci <= max_exp
        emax = fmt_max_exp(fmt)
        emin = fmt_min_exp(fmt)
        if exp_sci > emax:
            # overflow
            if mode.get('TRP') and fmt in (FMT_IEEE_SP, FMT_IEEE_DP):
                # trapped: biased exponent reduced, significand rounded
                # to the destination precision (Appendix C example)
                q = mant * (1 << fb)  # scaled significand
                n, inx = round_fraction(q, rms, sign)
                if inx:
                    fl['X'] = 1
                fl['V'] = 1
                # round the significand; handle carry to 2.0
                if n >= (1 << (fb + 1)):
                    n >>= 1
                f = n - (1 << fb)
                e_field = exp_sci + bias - fmt_max_trap_shift(fmt)
                w = place(eb, fb, sign, e_field & ((1 << eb) - 1),
                          f & ((1 << fb) - 1))
                return w, fl
            if mode.get('SAT'):
                # largest finite same sign (mode register SAT description)
                f = (1 << fb) - 1
                e_field = (1 << eb) - 2
                w = place(eb, fb, sign, e_field, f)
                fl['V'] = 1
                fl['X'] = 1
                return w, fl
            w = place(eb, fb, sign, (1 << eb) - 1, 0)  # infinity
            fl['V'] = 1
            fl['X'] = 1
            return w, fl
        if exp_sci < emin or (exp_sci == emin - fb - 1 and False):
            # underflow region: result < min normal
            if mode.get('TRP') and fmt in (FMT_IEEE_SP, FMT_IEEE_DP):
                q = mant * (1 << fb)
                n, inx = round_fraction(q, rms, sign)
                if inx:
                    fl['X'] = 1
                fl['U'] = 1
                if n >= (1 << (fb + 1)):
                    n >>= 1
                f = n - (1 << fb)
                e_field = exp_sci + bias + fmt_max_trap_shift(fmt)
                w = place(eb, fb, sign, e_field & ((1 << eb) - 1),
                          f & ((1 << fb) - 1))
                return w, fl
            # gradual underflow: round mant to fb bits at exponent emin-fb
            shift = emin - exp_sci  # >= 1
            q = mant * (1 << fb) / (Fraction(2) ** shift)
            n, inx = round_fraction(q, rms, sign)
            if inx:
                fl['X'] = 1
            fl['U'] = 1
            if n == 0:
                w = place(eb, fb, sign, 0, 0)
                fl['Z'] = 1
                return w, fl
            if mode.get('SU'):
                # sudden underflow: denormal results replaced by signed zero
                w = place(eb, fb, sign, 0, 0)
                fl['Z'] = 1
                return w, fl
            f = n & ((1 << fb) - 1)
            w = place(eb, fb, sign, 0, f)  # e=0 denormal
            return w, fl
        # normal
        q = mant * (1 << fb) - (1 << fb)
        f, inx = round_fraction(q, rms, sign)
        if inx:
            fl['X'] = 1
        e_field = exp_sci + bias
        if f >= (1 << fb):
            f -= (1 << fb)
            e_field += 1
            if e_field >= (1 << eb) - 1:
                # rounding pushed to overflow
                return encode_fp(fmt, sign, exp_sci + 1, Fraction(1), rms, mode, fl)
        w = place(eb, fb, sign, e_field, f)
        return w, fl
    if fp_is_dec(fmt):
        # scientific mant in [1,2) == 0.1f form scaled: value = mant * 2^exp_sci
        # DEC field form: value = 0.1f * 2^(e-bias) with 0.1f in [0.5,1)
        # => f field mantissa = mant/2 at exponent e = exp_sci - 1 + bias
        emax = fmt_max_exp(fmt)

        def dec_overflow(fl):
            fl['V'] = 1
            fl['X'] = 1
            if mode.get('SAT'):
                # largest finite value of the result's sign
                return place(eb, fb, sign, emax + 1 + bias, (1 << fb) - 1), fl
            # overflow -> DEC reserved operand (s=1, e=0)
            fl['R'] = 1
            return place(eb, fb, 1, 0, 0), fl

        if exp_sci > emax:
            return dec_overflow(fl)
        if exp_sci < fmt_min_exp(fmt):
            # DEC underflow: flush to zero (VAX convention; assumption)
            fl['U'] = 1
            fl['X'] = 1
            fl['Z'] = 1
            return 0, fl
        # mantissa: f field = (mant-1) * 2^fb (0.1f field form)
        q = (mant - 1) * (1 << fb)
        n, inx = round_fraction(q, rms, sign)
        if inx:
            fl['X'] = 1
        # n in [0, 2^fb); the exponent carries when rounding overflows
        if n >= (1 << fb):
            n = 0
            exp_sci += 1
            if exp_sci > emax:
                return dec_overflow(fl)
        e_field = exp_sci + 1 + bias
        return place(eb, fb, sign, e_field, n & ((1 << fb) - 1)), fl
    # IBM: value = mant * 16^exp_sci, mant in [1,16); field: 0.f * 16^(e-64)
    # 0.f = mant/16 at e = exp_sci + 1 + bias
    emax = fmt_max_exp(fmt)

    def ibm_overflow(fl):
        fl['V'] = 1
        fl['X'] = 1
        if mode.get('SAT'):
            # largest finite value of the result's sign
            return place(eb, fb, sign, emax + 1 + bias, (1 << fb) - 1), fl
        # IBM overflow convention (assumption): true zero (S/370 has no inf)
        return 0, fl

    if exp_sci > emax:
        return ibm_overflow(fl)
    if exp_sci < fmt_min_exp(fmt):
        fl['U'] = 1
        q = (mant / 16) * (1 << fb)
        n, inx = round_fraction(q, rms, sign)
        if inx:
            fl['X'] = 1
        if mode.get('BU'):
            # normalized result with biased exponent increased by 128
            e_field = exp_sci + 1 + bias + 128
            if n >= (1 << fb):
                n = 1 << (fb - 4)
                e_field += 1
            return place(eb, fb, sign, e_field, n & ((1 << fb) - 1)), fl
        fl['X'] = 1
        fl['Z'] = 1
        return 0, fl                  # true zero (assumption)
    q = (mant / 16) * (1 << fb)
    n, inx = round_fraction(q, rms, sign)
    if inx:
        fl['X'] = 1
    e_field = exp_sci + 1 + bias
    if n >= (1 << fb):
        n = 1 << (fb - 4)  # 0.f = 1/16 after carry (mantissa 1.0)
        e_field += 1
        if e_field > emax + 1 + bias:
            return ibm_overflow(fl)
    f = n & ((1 << fb) - 1)
    return place(eb, fb, sign, e_field, f), fl


# ------------------------------------------------------------- constants
CONST_NAMES = ('ZERO', 'HALF', 'ONE', 'TWO', 'THREE', 'PI')
CONST_HEX = {
    'ieee': {'ZERO': 0x0000000000000000, 'HALF': 0x3FE0000000000000,
             'ONE': 0x3FF0000000000000, 'TWO': 0x4000000000000000,
             'THREE': 0x4008000000000000, 'PI': 0x400921FB54442D18},
    'dec_d': {'ZERO': 0x0000000000000000, 'HALF': 0x4000000000000000,
              'ONE': 0x4080000000000000, 'TWO': 0x4100000000000000,
              'THREE': 0x4140000000000000, 'PI': 0x41490FDAA22168C2},
    'dec_g': {'ZERO': 0x0000000000000000, 'HALF': 0x4000000000000000,
              'ONE': 0x4010000000000000, 'TWO': 0x4020000000000000,
              'THREE': 0x4028000000000000, 'PI': 0x402921FB54442D18},
    'ibm': {'ZERO': 0x0000000000000000, 'HALF': 0x4080000000000000,
            'ONE': 0x4110000000000000, 'TWO': 0x4120000000000000,
            'THREE': 0x4130000000000000, 'PI': 0x413243F6A8885A31},
    'int': {'ZERO': 0x0000000000000000, 'NEG_ONE': 0xFFFFFFFFFFFFFFFF,
            'ONE': 0x0000000000000001, 'TWO': 0x0000000000000002,
            'THREE': 0x0000000000000003, 'NEG_2_63': 0x8000000000000000},
}


def const_family(fmt):
    if fp_is_ieee(fmt):
        return 'ieee'
    if fmt in (FMT_DEC_F, FMT_DEC_D):
        return 'dec_d'
    if fmt == FMT_DEC_G:
        return 'dec_g'
    return 'ibm'


def fp_const(fmt, sel):
    """Mux select 0010..0111 -> constant FPVal in fmt (double precision)."""
    if sel == 0b0010:
        return FPVal(0, 'zero')
    name = {0b0011: 'HALF', 0b0100: 'ONE', 0b0101: 'TWO',
            0b0110: 'THREE', 0b0111: 'PI'}[sel]
    word = CONST_HEX[const_family(fmt)][name]
    return decode_fp(fmt, word)


def int_const(sel):
    if sel == 0b0010:
        return 0
    return {0b0011: -1, 0b0100: 1, 0b0101: 2, 0b0110: 3,
            0b0111: -(1 << 63)}[sel]


# ------------------------------------------------------------- sign change
def sign_change_fp(v: FPVal, sel):
    """Tables 3-5: 00 keep, 01 invert, 10 set 0, 11 set 1. The sign bit
    of NaNs is changed like any other operand's (the sign-change block
    sits in front of the ALU core); a DEC reserved operand keeps a High
    sign only as long as the select leaves it there."""
    if sel == 0b00:
        return v
    if sel == 0b01:
        return v.with_sign(v.sign ^ 1)
    if sel == 0b10:
        return v.with_sign(0)
    return v.with_sign(1)


def sign_change_int(v: int, sel):
    """Integer equivalent: 00 keep, 01 negate, 10 absolute value,
    11 negative absolute value (assumption ledger)."""
    if sel == 0b00:
        return v
    if sel == 0b01:
        return -v
    if sel == 0b10:
        return abs(v)
    return -abs(v)


def sign_block_select(co, siq, sif):
    """Table 6 output sign-change block. Returns 'keep' | 'invert' |
    'zero' | 'one' | 'signp' | 'signt'.

    IN11/IN10 are the SIQ bits and IN7/IN6 the SIF bits. The SIQ path
    (SIGN(P') for IN11 IN10 = 10, SIGN(T') for 11) is wired only to the
    F=P, Maximum and Minimum base operations; every other base operation
    is controlled by SIF alone (00 keep, 01 invert, 10 zero, 11 one)."""
    if co in (0, 4, 5) and (siq >> 1) & 1:
        return 'signt' if siq & 1 else 'signp'
    return ('keep', 'invert', 'zero', 'one')[sif]


# ------------------------------------------------------------- ALU core
def fp_add(a: FPVal, b: FPVal, fmt, rms):
    """Exact addition of two finite values ('num' or 'zero').

    Returns (FPVal, zero_exp): zero_exp is the IBM biased exponent a
    cancelled result keeps when BS is High (None otherwise). IEEE 754
    gives an exact zero sum +0 except toward -infinity in
    round-toward--infinity mode; DEC and IBM zero results are positive."""
    def cancelled():
        if fp_is_ieee(fmt):
            sign = 1 if ((a.sign & b.sign) or
                         (a.sign != b.sign and rms == RM_MINUS_INF)) else 0
        else:
            sign = 0
        zexp = max(a.ef or 0, b.ef or 0) if fp_is_ibm(fmt) else None
        return FPVal(sign, 'zero', ef=zexp), zexp

    if a.kind == 'zero' and b.kind == 'zero':
        return cancelled()
    if a.kind == 'zero':
        return b, None
    if b.kind == 'zero':
        return a, None
    va = a.exact()
    vb = b.exact()
    s = va + vb
    if s == 0:
        return cancelled()
    sign = 1 if s < 0 else 0
    m = -s if s < 0 else s
    exp = 0
    radix = fmt_radix(fmt)
    while m >= radix:
        m /= radix
        exp += 1
    while m < 1:
        m *= radix
        exp -= 1
    return FPVal(sign, 'num', exp, m, radix=radix), None


def fp_neg(v: FPVal):
    return v.with_sign(v.sign ^ 1)


def normalize_exact(x, radix):
    """(exp, mant) of an exact positive value x, mant in [1, radix)."""
    exp = 0
    m = x
    while m >= radix:
        m /= radix
        exp += 1
    while m < 1:
        m *= radix
        exp -= 1
    return exp, m


def family_of(fmt):
    """Table 11 row family of a format: 'ieee', 'dec' or 'ibm'."""
    if fp_is_ieee(fmt):
        return 'ieee'
    if fp_is_dec(fmt):
        return 'dec'
    return 'ibm'


def fp_mul(a: FPVal, b: FPVal, fmt):
    if a.kind == 'zero' or b.kind == 'zero':
        return FPVal(a.sign ^ b.sign, 'zero')
    m = a.mant * b.mant
    e = a.exp + b.exp
    radix = fmt_radix(fmt)
    while m >= radix:
        m /= radix
        e += 1
    while m < 1:
        m *= radix
        e -= 1
    return FPVal(a.sign ^ b.sign, 'num', e, m, radix=radix)


def fmt_of(mode):
    pff = mode['PFF']
    return PFF_DECODING[pff] if pff != 2 else FMT_DEC_G


def fmt_for(pff, single):
    """Effective format for a mode-register PFF/AFF code at a given
    precision (00 IEEE F/D, 01 DEC F/D, 10 DEC F/G, 11 IBM H/D)."""
    if pff == 0:
        return FMT_IEEE_SP if single else FMT_IEEE_DP
    if pff == 1:
        return FMT_DEC_F if single else FMT_DEC_D
    if pff == 2:
        return FMT_DEC_F if single else FMT_DEC_G
    return FMT_IBM_SP if single else FMT_IBM_DP


def fmt_alt_of(mode):
    aff = mode['AFF']
    return PFF_DECODING[aff] if aff != 2 else FMT_DEC_G


def operand_fp(word, fmt_is_single, fmt):
    """Word from a 64-bit register interpreted in fmt at given precision."""
    w = (word >> 32) if fmt_is_single else word
    if fmt_is_single and fp_is_dec(fmt):
        pass
    return decode_fp(fmt, w)


# ------------------------------------------------------------- execute
# flag placement table (Table 11): flag_name -> position within F6..F0
FLAG_POS = {'S': 6, 'Z': 5, 'X': 4, 'U': 3, 'V': 2, 'R': 1, 'I': 0,
            'C': 0, 'W': 3, '=': 5, '>': 4, '<': 3, '#': 2}

# per (family, CO): ordered flag letters for F6..F0 (None = Low)
# family: 'ieee', 'dec', 'ibm', 'int'
FLAGS11 = {
    'ieee': {
        0b00000: 'SZXUVRI', 0b00001: 'SZXUVRI', 0b00010: 'SZXUVRI',
        0b00011: 'S=><#RI', 0b00100: 'SZ.W.RI', 0b00101: 'SZ.W.RI',
        0b00110: 'SZX.VRI', 0b00111: 'SZX.VRI', 0b01000: 'SZXUVRI',
        0b01001: 'SZX.VRI', 0b01010: 'SZ.UVRI', 0b01011: 'SZXUVRI',
        0b01100: 'SZXUVRI',
    },
    'dec': {
        0b00000: 'SZXUVR-', 0b00001: 'SZXUVR-', 0b00010: 'SZXUVR-',
        0b00011: 'S=><#R-', 0b00100: 'SZ.W.R-', 0b00101: 'SZ.W.R-',
        0b00110: 'SZX.VRI', 0b00111: 'SZX.VRI', 0b01000: 'SZXUVR-',
        0b01001: 'SZX.VR-', 0b01010: 'SZ.UVRI', 0b01011: 'SZXUVRI',
        0b01100: 'SZXUVRI',
    },
    'ibm': {
        0b00000: 'SZX.V--', 0b00001: 'SZXUV--', 0b00010: 'SZXUV--',
        0b00011: 'S=><---', 0b00100: 'SZ.W---', 0b00101: 'SZ.W---',
        0b00110: 'SZX.V--', 0b00111: 'SZX.V--', 0b01000: 'SZXUV--',
        0b01001: 'SZX.V--', 0b01010: 'SZ..V-I', 0b01011: 'SZXUVR-',
        0b01100: 'SZXUVRI',
    },
    'int': {
        0b00000: 'SZ..V--', 0b00001: 'SZ..V-C', 0b00010: 'SZ..V--',
        0b00011: 'S=><V-C', 0b00100: 'SZ.W---', 0b00101: 'SZ.W---',
        0b00110: 'SZX----', 0b00111: 'SZXUVR-', 0b10000: 'SZ-----',
        0b10001: 'SZ-----', 0b10010: 'SZ-----', 0b10011: 'SZ-----',
        0b10100: 'SZ..V--', 0b10101: 'SZ-----', 0b11000: 'S------',
    },
}


def assemble_flags(family, co, flagvals):
    """flagvals: dict letter->bool. Returns 7-bit flag word F6..F0."""
    pat = FLAGS11[family][co]
    w = 0
    for i, ch in enumerate(pat):
        if ch == '-' or ch == '.':
            continue
        if flagvals.get(ch, False):
            w |= 1 << (6 - i)
    return w


STATUS_OF_FLAG = {'I': 'IEX', 'R': 'REX', 'V': 'VEX', 'U': 'UEX',
                  'X': 'XEX', 'Z': 'ZEX'}


class Instr:
    def __init__(self, word):
        if isinstance(word, Instr):
            src = word
            word = src.word
        self.word = word & MASK32
        self.RF = (word >> 31) & 1
        self.RFS = (word >> 28) & 7
        self.PMS = (word >> 24) & 15
        self.QMS = (word >> 20) & 15
        self.TMS = (word >> 16) & 15
        self.IPR = (word >> 15) & 1
        self.RPR = (word >> 14) & 1
        self.SIP = (word >> 12) & 3
        self.SIQ = (word >> 10) & 3
        self.SIT = (word >> 8) & 3
        self.SIF = (word >> 6) & 3
        self.IF = (word >> 5) & 1
        self.CO = word & 31


def is_mac(co):
    return co == 0b01000


def is_movep(co):
    return co == 0b11000


def mux_needs_r(inst):
    return inst.PMS == 0 or inst.QMS == 1 or inst.TMS == 0


def mux_needs_s(inst):
    return inst.PMS == 1 or inst.QMS == 0 or inst.TMS == 1


class Accelerator:
    """Cycle-accurate transaction-level model of the Am29027."""

    def __init__(self):
        self.reset_state()

    def reset_state(self):
        self.R = 0
        self.S = 0
        self.RT = 0
        self.ST = 0
        self.F = 0
        self.RF = [0] * 8
        self.I = 0
        self.IT = 0
        self.mode = {'EX': 0, 'HE': 0, 'AD': 0, 'MVTC': 3, 'MATC': 3,
                     'PLTC': 3, 'ZMSK': 0, 'XMSK': 0, 'UMSK': 0,
                     'VMSK': 0, 'RMSK': 0, 'IMSK': 0, 'PL': 0,
                     'RMS': 0, 'MF': 0, 'MS': 0, 'BU': 0, 'BS': 0,
                     'SU': 0, 'TRP': 0, 'AP': 0, 'SAT': 0, 'AFF': 0,
                     'PFF': 0}
        self.status = 0  # OPP IVA SVA RVA ES ZEX XEX UEX VEX REX IEX
        self.flags_q = 0
        self.prec = (0x01 << 24)  # ARL identification in bits 31-24
        self.prec |= 0x00  # ARL value (read-only; 0 until proven otherwise)
        # operation state
        self.op_active = 0
        self.op_cycles_left = 0
        self.op_kind = None       # 'normal' | 'mac' | 'move' | 'dummy'
        self.op_instr = None      # Instr snapshot for the running op
        self.op_mac_T = None      # pending T source for pipeline MAC
        # pipeline: list of dicts {instr, stage, valid, mac}
        self.pipe = []
        self.pipe_start_pending = None  # spec waiting to enter stage 1
        # pending (parked) operation
        self.pend_complete = False
        self.halted = 0
        self.save_ptr = 0
        self.save_active = 0
        # read sequencing
        self.read_pend = None    # 'msb'|'lsb'|'flags'|'status'|'save'
        self.read_wait = 0       # waiting for result availability
        self.lsb_read_armed = 0  # LSBs responded; MSBs request may follow
        self.read_outstanding = None  # held read request (opt code)
        self.last_req = None     # request identity for DERR edge detection
        self.drdy_hold = 0       # DRDY Low held across LSB->MSB pair
        self.pending_direct_R = None
        self.pending_direct_S = None
        self.pending_direct_I = None
        self.op_start_deferred = False
        self.prev_PL = 0
        self.dummy_op = 0
        self.save_word_idx = None
        # outputs (registered)
        self.cda_q = 1
        self.drdy_q = 1
        self.derr_q = 1
        self.f_q = 0
        self.f_oe_q = 0
        self.excp_q = 1

    # ---------------- helpers
    def unmasked_es(self):
        masks = {'ZEX': 'ZMSK', 'XEX': 'XMSK', 'UEX': 'UMSK',
                 'VEX': 'VMSK', 'REX': 'RMSK', 'IEX': 'IMSK'}
        for bit, msk in (('ZEX', 5), ('XEX', 4), ('UEX', 3), ('VEX', 2),
                         ('REX', 1), ('IEX', 0)):
            pass
        es = 0
        pairs = [(1 << 5, 1 << 27), (1 << 4, 1 << 26), (1 << 3, 1 << 25),
                 (1 << 2, 1 << 24), (1 << 1, 1 << 23), (1 << 0, 1 << 22)]
        for exbit, mskbit in pairs:
            if (self.status & exbit) and not (self.mode_word() & mskbit):
                es = 1
        return es

    def mode_word(self):
        m = self.mode
        w = 0
        w |= m['EX'] << 46
        w |= m['HE'] << 45
        w |= m['AD'] << 44
        w |= (m['MVTC'] & 15) << 40
        w |= (m['MATC'] & 15) << 36
        w |= (m['PLTC'] & 15) << 32
        w |= m['ZMSK'] << 27
        w |= m['XMSK'] << 26
        w |= m['UMSK'] << 25
        w |= m['VMSK'] << 24
        w |= m['RMSK'] << 23
        w |= m['IMSK'] << 22
        w |= m['PL'] << 20
        w |= (m['RMS'] & 7) << 14
        w |= (m['MF'] & 3) << 12
        w |= m['MS'] << 11
        w |= m['BU'] << 9
        w |= m['BS'] << 8
        w |= m['SU'] << 7
        w |= m['TRP'] << 6
        w |= m['AP'] << 5
        w |= m['SAT'] << 4
        w |= (m['AFF'] & 3) << 2
        w |= m['PFF'] & 3
        return w

    def set_mode_word(self, w):
        m = self.mode
        m['EX'] = (w >> 46) & 1
        m['HE'] = (w >> 45) & 1
        m['AD'] = (w >> 44) & 1
        m['MVTC'] = (w >> 40) & 15
        m['MATC'] = (w >> 36) & 15
        m['PLTC'] = (w >> 32) & 15
        m['ZMSK'] = (w >> 27) & 1
        m['XMSK'] = (w >> 26) & 1
        m['UMSK'] = (w >> 25) & 1
        m['VMSK'] = (w >> 24) & 1
        m['RMSK'] = (w >> 23) & 1
        m['IMSK'] = (w >> 22) & 1
        m['PL'] = (w >> 20) & 1
        m['RMS'] = (w >> 14) & 7
        m['MF'] = (w >> 12) & 3
        m['MS'] = (w >> 11) & 1
        m['BU'] = (w >> 9) & 1
        m['BS'] = (w >> 8) & 1
        m['SU'] = (w >> 7) & 1
        m['TRP'] = (w >> 6) & 1
        m['AP'] = (w >> 5) & 1
        m['SAT'] = (w >> 4) & 1
        m['AFF'] = (w >> 2) & 3
        m['PFF'] = w & 3

    def status_bits(self):
        s = self.status
        return {'OPP': (s >> 10) & 1, 'IVA': (s >> 9) & 1,
                'SVA': (s >> 8) & 1, 'RVA': (s >> 7) & 1,
                'ES': (s >> 6) & 1, 'ZEX': (s >> 5) & 1,
                'XEX': (s >> 4) & 1, 'UEX': (s >> 3) & 1,
                'VEX': (s >> 2) & 1, 'REX': (s >> 1) & 1,
                'IEX': s & 1}

    def pending_instr(self):
        """The instruction that the pending spec will run: I-Temp if IVA
        else the working instruction register."""
        sb = self.status_bits()
        if sb['IVA']:
            return Instr(self.IT)
        return Instr(self.I)

    def spec_complete(self):
        """Completely specified pending operation (see spec.md): OPP set
        and every temp-sourced operand the pending instruction needs is
        valid."""
        sb = self.status_bits()
        if not sb['OPP']:
            return False
        inst = self.pending_instr()
        if sb['IVA'] and mux_needs_r(inst) and not sb['RVA']:
            return False
        if sb['IVA'] and mux_needs_s(inst) and not sb['SVA']:
            return False
        if not sb['IVA']:
            # instruction comes from the working register; operands parked
            if mux_needs_r(inst) and not sb['RVA']:
                return False
            if mux_needs_s(inst) and not sb['SVA']:
                return False
        return True

    def op_in_progress(self):
        return self.op_active

    def timer_for(self, inst):
        if is_movep(inst.CO):
            return self.mode['MVTC']
        if is_mac(inst.CO):
            return self.mode['MATC']
        return self.mode['PLTC']

    def fmt(self):
        return fmt_of(self.mode)

    # ---------------- operand fetch and execution
    def operand_value(self, word, prec_single, fmt):
        if fmt is None:  # integer
            return decode_int(word, prec_single)
        return decode_fp(fmt, word)

    def sign_change_operand(self, val, sel, fmt):
        if fmt is None:
            return sign_change_int(val, sel)
        return sign_change_fp(val, sel)

    def run_operation(self, inst, t_override_word=None, t_override_prec=None):
        """Execute the ALU operation. Returns (result_word64,
        result_prec_single, flag_word7). The result word is the 64-bit
        register content (FP high-aligned, int LSB-aligned)."""
        self.cur_instr = inst
        fmt = None if inst.IF == 1 else self.fmt()
        pms, qms, tms = inst.PMS, inst.QMS, inst.TMS

        def get(sel, prec_ipr, fp_operand=False):
            if sel == 0b0000:
                return self.R, prec_ipr
            if sel == 0b0001:
                return self.S, prec_ipr
            if 0b1000 <= sel <= 0b1111:
                return self.RF[sel - 8], (self.prec >> (sel - 8)) & 1
            # Q of "Scale T to Floating-Point by Q" is a floating-point
            # operand even though the instruction is an integer one
            return (self.const_word(sel, inst.IF == 1 and not fp_operand), 0)

        pw, pp = get(pms, inst.IPR)
        qw, qp = get(qms, inst.IPR,
                     inst.IF == 1 and inst.CO == 0b00111)
        if t_override_word is not None:
            tw, tp = t_override_word, t_override_prec
        else:
            tw, tp = get(tms, inst.IPR)

        co = inst.CO
        if is_movep(co):
            # MOVE P: pass the 64-bit P operand through unchanged
            return pw & MASK64, pp, assemble_flags(
                self.flag_family(inst), co, {'S': bool((pw >> 63) & 1)})

        if inst.IF == 1:
            return self.run_int_op(inst, pw, pp, qw, qp, tw, tp)
        return self.run_fp_op(inst, pw, pp, qw, qp, tw, tp)

    def const_word(self, sel, is_int):
        """Operand-mux constant (Tables 7-8). On-chip constants are
        double-precision numbers "independent of the precisions specified
        for other input and result operands": FP ops take 0, 0.5, 1, 2, 3
        and pi in the PFF double format, integer ops take 0, -1, 1, 2, 3
        and -2^63 as 64-bit integers. The Table 8 hex is returned as is."""
        if is_int:
            return int_const(sel) & MASK64
        fmt = PFF_DBL[fmt_of(self.mode)]
        if sel == 0b0010:
            return CONST_HEX[const_family(fmt)]['ZERO']
        name = {0b0011: 'HALF', 0b0100: 'ONE', 0b0101: 'TWO',
                0b0110: 'THREE', 0b0111: 'PI'}[sel]
        return CONST_HEX[const_family(fmt)][name]

    def flag_family(self, inst):
        if is_movep(inst.CO):
            return 'int'
        if inst.IF == 1:
            return 'int'
        fmt = self.fmt()
        if fp_is_ieee(fmt):
            return 'ieee'
        if fp_is_dec(fmt):
            return 'dec'
        return 'ibm'

    def run_int_op(self, inst, pw, pp, qw, qp, tw, tp):
        """Integer base operations (IF=1). Operands are LSB-aligned
        two's-complement values; a single-precision operand is its
        register's low 32 bits. Single inputs are converted to double
        (sign-extended) at the start of the operation and a single result
        takes the low 32 bits of the internal result ("Operation
        Precision", datasheet p. 1-146).

        Sign-change controls follow Tables 9-10: an operand block performs
        its value operation (01 negate, 10 absolute, 11 -absolute) on the
        operands the operation uses, Don't-care fields never reach the
        datapath, and the output block (Table 6) acts on F=P, F=P+T, Max
        and Min. S reports the sign of the internal 64-bit result; carry,
        overflow and Z pertain to the destination precision."""
        co = inst.CO
        P = decode_int(pw, pp)
        Q = decode_int(qw, qp)
        T = decode_int(tw, tp)
        flags = {}
        single_res = inst.RPR
        bits_r = 32 if single_res else 64
        mask_r = (1 << bits_r) - 1

        def changed(v, sel, single):
            """Input sign-change block: the value operation at the
            operand's own precision, re-extended to the internal width."""
            if sel == 0:
                return v
            return decode_int(sign_change_int(v, sel) & MASK64, single)

        # operands the base operation routes through the sign-change blocks
        P2 = changed(P, inst.SIP, pp) if co in (0, 1, 3, 4, 5) else P
        T2 = changed(T, inst.SIT, tp) if co in (1, 3, 4, 5) else T

        def finish(v):
            """Output sign-change block (Table 6), then the result word
            and the internal result sign."""
            if co in (0, 1, 4, 5):
                sel = sign_block_select(co, inst.SIQ, inst.SIF)
                if sel == 'invert':
                    v = -v
                elif sel == 'zero':
                    v = abs(v)
                elif sel == 'one':
                    v = -abs(v)
                elif sel in ('signp', 'signt'):
                    ref = P2 if sel == 'signp' else T2
                    v = abs(v) if ref >= 0 else -abs(v)
            return v & mask_r, (v >> 63) & 1

        if co == 0b00000:                              # F = P
            res, sgn = finish(P2)
        elif co in (0b00001, 0b00011):                 # F = P + T / Compare
            s = P2 + T2
            res, sgn = finish(s)
            flags['C'] = (P2 & mask_r) + (T2 & mask_r) >= (1 << bits_r)
            flags['V'] = not (-(1 << (bits_r - 1)) <= s < (1 << (bits_r - 1)))
            if co == 0b00011:
                flags['='] = (P == T)
                flags['>'] = (P > T)
                flags['<'] = (P < T)
        elif co == 0b00010:                            # F = P x Q
            # 32x32 when both operands are single, else 64x64. MS selects
            # two's complement (sign-extended) or unsigned (zero-extended)
            # operands; MF selects the LSBs or MSBs of the product window,
            # optionally shifted left one place (format-adjusted).
            if self.mode['MS']:
                a, b = P, Q
            else:
                a = P & (MASK32 if pp else MASK64)
                b = Q & (MASK32 if qp else MASK64)
            prod = a * b
            mf = self.mode['MF']
            v = prod << (mf & 1)                     # format-adjust
            if mf < 0b10:                            # LSBs of the window
                res = v & MASK64
            elif pp and qp:
                # MSBs of a 32x32 product: the upper half of the window is
                # empty for a double result (assumption ledger)
                res = (v >> 32) & MASK32 if single_res else 0
            else:                                    # MSBs, 64x64 product
                res = (v >> 64) & MASK64
            res &= mask_r
            sgn = (res >> (bits_r - 1)) & 1
            flags['V'] = False
        elif co in (0b00100, 0b00101):                 # Max / Min P, T
            # Table 9 feeds Max as (P', -T') and Min as (-P', T'): the core
            # reports the greater of P' and -T' (the lesser of -P' and T');
            # the Winner flag is High when the T operand is reported
            if co == 0b00100:
                pick_t = -T2 > P2
                res, sgn = finish(-T2 if pick_t else P2)
            else:
                pick_t = T2 < -P2
                res, sgn = finish(T2 if pick_t else -P2)
            flags['W'] = pick_t
        elif co == 0b00110:                           # Convert T to F.P.
            return self.int_to_fp(inst, T, 0)
        elif co == 0b00111:                           # Scale T to F.P. by Q
            # Q is a floating-point operand in PFF format at its own
            # precision (a single field sits in the register high half);
            # its unbiased exponent scales the converted result
            qf = fmt_for(self.mode['PFF'], qp)
            qv = decode_fp(qf, (qw >> 32) if qp else qw)
            return self.int_to_fp(inst, T, qv.exp if qv.kind == 'num' else 0)
        elif co in (0b10000, 0b10001, 0b10010):       # OR / AND / XOR
            # 32-bit inputs are sign-extended to 64 bits first
            core = (P & MASK64, T & MASK64)
            k = co - 0b10000
            v = (core[0] | core[1], core[0] & core[1], core[0] ^ core[1])[k]
            res, sgn = v & mask_r, (v >> 63) & 1
        elif co in (0b10011, 0b10100, 0b10101):       # shifts / funnel
            # not performable in mixed precision: the shift length is a
            # two's-complement value in the LSBs of Q (7 bits double,
            # 6 bits single) and the result takes the precision of P
            bits = 32 if pp else 64
            sbits = 6 if pp else 7
            sh = Q & ((1 << sbits) - 1)
            if sh >= (1 << (sbits - 1)):
                sh -= (1 << sbits)
            mask = (1 << bits) - 1
            pm = P & mask
            if co == 0b10011:                          # logical
                res = (pm >> sh) if sh >= 0 else (pm << (-sh))
            elif co == 0b10100:                        # arithmetic
                res = (P >> sh) if sh >= 0 else (P << (-sh))
            else:                                      # funnel P-T-P
                wide = (pm << (2 * bits)) | ((T & mask) << bits) | pm
                res = (wide >> sh) if sh >= 0 else (wide << (-sh))
            res &= mask
            single_res = pp
            sgn = (res >> (bits - 1)) & 1
            flags['V'] = False
        else:
            raise ValueError('bad int CO %x' % co)

        flags['S'] = bool(sgn)
        flags['Z'] = (res == 0)
        return self.pack_int_result(res, single_res, inst, flags)

    def pack_int_result(self, res, single, inst, flags):
        """Narrow an integer result to its precision and place the flags
        in the Table 11 integer row."""
        word = res & (MASK32 if single else MASK64)
        flags.setdefault('S', bool((word >> (31 if single else 63)) & 1))
        flags.setdefault('Z', (word == 0))
        fw = assemble_flags('int', inst.CO, flags)
        return word, single, fw

    def int_to_fp(self, inst, iv, scale_exp):
        """Convert T to Floating-Point / Scale T to Floating-Point by Q
        (integer CO 00110/00111). scale_exp adds to the exponent (a hex
        digit for IBM). The result precision is RPR: "If the output
        precision is specified as single, the result is a 32-bit
        floating-point operand. If ... double, the result is a 64-bit
        floating-point operand." S reports the sign of the result word;
        the other flags come from the encode."""
        fmt = fmt_for(self.mode['PFF'], inst.RPR)
        if iv == 0:
            v = FPVal(0, 'zero')
        else:
            e, m = normalize_exact(Fraction(-iv if iv < 0 else iv),
                                   fmt_radix(fmt))
            v = FPVal(1 if iv < 0 else 0, 'num', e + scale_exp, m,
                      radix=fmt_radix(fmt))
        word, flags = self.encode_val(v, fmt)
        flags['S'] = (word >> 63) & 1
        return word, inst.RPR, assemble_flags('int', inst.CO, flags)

    # ------------------------------------------------ FP operations
    def widen_operand(self, word, prec_single, fmt):
        """Decode operand register word in fmt; single precision values
        live in the high 32 bits. Returns FPVal."""
        w = (word >> 32) if prec_single else word
        return decode_fp(fmt, w)

    def run_fp_op(self, inst, pw, pp, qw, qp, tw, tp):
        """Floating-point base operations (IF=0).

        Operands decode in the primary format at their own precisions and
        pass the input sign-change blocks only where Table 10 does not
        mark the field Don't-care. Every operation runs exactly (double
        internal precision) and is encoded once, in the destination
        format; the Table 6 output sign-change block then sets the sign
        bit for F'=P, F'=P'+T', F'=P'xQ', Max, Min and the
        multiply-accumulate.

        Special operands follow the standards the datasheet cites
        (ANSI/IEEE 754-1985, the VAX architecture, S/370) and the
        status-register definitions: R -- a reserved operand appeared as
        an input or was generated as a result; I -- the input operands
        are unsuitable (a signaling NaN, 0 x inf, inf - inf)."""
        co = inst.CO
        mode = self.mode
        rms = mode['RMS']
        single_res = inst.RPR
        fmt = fmt_for(mode['PFF'], single_res)         # destination format
        ieee = fp_is_ieee(fmt)

        P = decode_fp(fmt_for(mode['PFF'], pp), (pw >> 32) if pp else pw)
        Q = decode_fp(fmt_for(mode['PFF'], qp), (qw >> 32) if qp else qw)
        T = decode_fp(fmt_for(mode['PFF'], tp), (tw >> 32) if tp else tw)

        # input sign-change blocks per Table 10's Don't-care marking:
        # P is X for the T-only operations and the reciprocal seed row
        # keeps an accurate sign (the block applies everywhere else); Q
        # is X where unused; T is X where unused AND for the scale /
        # convert / round / seed operations that consume T directly
        P2 = P if co in (0b00110, 0b00111, 0b01001, 0b01011,
                         0b01100) else sign_change_fp(P, inst.SIP)
        Q2 = Q if co in (0b00000, 0b00001, 0b00011, 0b00110, 0b00111,
                         0b01001, 0b01010, 0b01011,
                         0b01100) else sign_change_fp(Q, inst.SIQ)
        T2 = T if co in (0b00000, 0b00010, 0b00110, 0b00111, 0b01001,
                         0b01010, 0b01011, 0b01100) else \
            sign_change_fp(T, inst.SIT)

        def special_of(vals):
            """The first NaN / infinity / reserved operand among vals."""
            for v in vals:
                if v.kind in SPECIALS:
                    return v
            return None

        def reserved(vals):
            """A NaN (IEEE) or reserved operand (DEC) among vals: the
            quieted NaN keeps its payload, the DEC operand is regenerated
            canonically; I is raised only for a signaling NaN."""
            sp = special_of(vals)
            fl = {'R': 1}
            if ieee:
                fl['I'] = 1 if any(v.kind == 'nan_s' for v in vals) else 0
                return FPVal(sp.sign, 'nan_q', mant=sp.mant), fl
            return FPVal(1, 'res'), fl

        def invalid():
            """IEEE invalid operation (0 x inf, inf - inf): the default
            quiet NaN with flags I and R."""
            return FPVal(0, 'nan_q', mant=Fraction(1)), {'R': 1, 'I': 1}

        def add_core(a, b):
            """a + b for any operand kinds: (value, flags, zero_exp)."""
            if special_of([a, b]) is None:
                v, zexp = fp_add(a, b, fmt, rms)
                return v, {}, zexp
            if ieee and 'inf' in (a.kind, b.kind):
                other = b if a.kind == 'inf' else a
                if other.kind == 'inf':
                    # affine mode admits like-sign infinities; unlike-sign
                    # infinities, and any two infinities in projective
                    # mode, are invalid operations
                    if mode['AP'] and a.sign == b.sign:
                        return FPVal(a.sign, 'inf'), {}, None
                    return invalid() + (None,)
                if other.kind in ('num', 'zero'):
                    return FPVal(a.sign if a.kind == 'inf' else b.sign,
                                 'inf'), {}, None
            return reserved([a, b]) + (None,)

        def mul_core(a, b):
            """a x b for any operand kinds: (value, flags)."""
            if special_of([a, b]) is None:
                return fp_mul(a, b, fmt), {}
            if ieee and 'inf' in (a.kind, b.kind):
                other = b if a.kind == 'inf' else a
                if other.kind == 'zero':
                    return invalid()
                if other.kind == 'inf':
                    return FPVal(a.sign ^ b.sign, 'inf'), {}
            return reserved([a, b])

        def key(v):
            """Ordering key of a non-NaN value (zeros equal, infinities
            beyond every finite value)."""
            if v.kind == 'inf':
                return float('-inf') if v.sign else float('inf')
            return v.exact() or Fraction(0)

        def emit(v, fl, zexp=None, extra=None):
            """Encode the value in the destination format, apply the
            Table 6 output sign-change block and assemble the flags."""
            if v.kind == 'zero' and zexp is not None and not mode['BS']:
                zexp = None                      # IBM BS Low: true zero
            w, flags = self.encode_val(v, fmt, zexp)
            flags.update(fl)
            if extra:
                flags.update(extra)
            if v.kind == 'zero':
                flags.setdefault('Z', 1)
            sign = (w >> 63) & 1
            if co in (0, 1, 2, 4, 5, 8):
                sel = sign_block_select(co, inst.SIQ, inst.SIF)
                if sel == 'invert':
                    sign ^= 1
                elif sel == 'zero':
                    sign = 0
                elif sel == 'one':
                    sign = 1
                elif sel == 'signp':
                    sign = P2.sign
                elif sel == 'signt':
                    sign = T2.sign
                w = (w & ((1 << 63) - 1)) | (sign << 63)
            flags['S'] = sign
            for k in ('Z', 'X', 'U', 'V', 'R', 'I'):
                flags.setdefault(k, 0)
            fw = assemble_flags(self.flag_family(inst), co, flags)
            return w & MASK64, single_res, fw

        if co == 0b00000:                              # F' = P
            if special_of([P2]) is not None:
                return emit(*reserved([P2]))
            return emit(P2, {})

        if co == 0b00001:                              # F' = P' + T'
            return emit(*add_core(P2, T2))

        if co == 0b00010:                              # F' = P' x Q'
            return emit(*mul_core(P2, Q2))

        if co == 0b00011:                              # Compare P, T
            # The output is the subtraction P - T (T' = -T). Exactly one
            # comparison flag is set, or Unordered for a NaN / reserved
            # operand (the IEEE and DEC rows carry the # flag).
            v, fl, zexp = add_core(P2, T2)
            if special_of([P, T]) is None:
                pa, ta = key(P), key(T)
                fl = {'=': pa == ta, '>': pa > ta, '<': pa < ta}
            elif ieee and P.kind == 'inf' and T.kind == 'inf':
                # The infinities subtract to a NaN, but the comparison
                # itself is valid (projective mode has one unsigned
                # infinity); affine mode orders them by sign. Exactly one
                # comparison flag is active.
                if mode['AP']:
                    fl = {'=': P.sign == T.sign,
                          '>': (not P.sign) and bool(T.sign),
                          '<': bool(P.sign) and (not T.sign), 'R': 1}
                else:
                    fl = {'=': True, '>': False, '<': False, 'R': 1}
            else:
                v, fl = reserved([P, T])
                if not fp_is_ibm(fmt):
                    fl['#'] = True
            return emit(v, fl, zexp)

        if co in (0b00100, 0b00101):                   # Max / Min P, T
            # Table 9 feeds Max as (P', -T') and Min as (-P', T'): the
            # core reports the greater of P' and -T' (the lesser of -P'
            # and T'); W is High when the T operand is reported
            if special_of([P2, T2]) is not None:
                v, fl = reserved([P2, T2])
                return emit(v, fl, None, {'W': 0})
            if co == 0b00100:
                pick_t = key(fp_neg(T2)) > key(P2)
                v = fp_neg(T2) if pick_t else P2
            else:
                pick_t = key(T2) < key(fp_neg(P2))
                v = T2 if pick_t else fp_neg(P2)
            return emit(v, {}, None, {'W': 1 if pick_t else 0})

        if co == 0b00110:                              # Convert T to Integer
            return self.fp_to_int(inst, T, 0)

        if co == 0b00111:                              # Scale T to Integer by Q
            # Q is a floating-point operand in PFF format at its own
            # precision (a single field sits in the register high half)
            qf = fmt_for(mode['PFF'], qp)
            qv = decode_fp(qf, (qw >> 32) if qp else qw)
            if qv.kind in SPECIALS:
                # a NaN / reserved or infinite scale factor leaves the
                # operands unsuitable: nothing is converted
                fl = {'I': 1}
                if qv.kind in ('nan_q', 'nan_s', 'res'):
                    fl['R'] = 1
                return self.fp_to_int(inst, FPVal(0, 'zero'), 0, fl)
            return self.fp_to_int(inst, T, qv.exp)

        if co == 0b01000:                              # (P' x Q') + T'
            if ieee and any(v.kind in ('nan_q', 'nan_s')
                            for v in (P2, Q2, T2)):
                return emit(*reserved([P2, Q2, T2]))
            prod, pfl = mul_core(P2, Q2)
            v, fl, zexp = add_core(prod, T2)
            pfl.update(fl)
            return emit(v, pfl, zexp)

        if co == 0b01001:                              # Round T to Integral
            if T.kind == 'inf' and ieee:
                return emit(T, {})
            if T.kind in SPECIALS:
                return emit(*reserved([T]))
            v, fl = self.round_integral(T, rms, fmt)
            return emit(v, fl)

        if co == 0b01010:                              # Reciprocal Seed of P
            if P2.kind in ('nan_q', 'nan_s', 'res'):
                return emit(*reserved([P2]))
            return emit(*self.recip_seed(P2, fmt))

        if co == 0b01011:                              # Conv T to Alt format
            return self.convert_fp(inst, T, fmt_for(mode['PFF'], tp),
                                   fmt_for(mode['AFF'], single_res))

        if co == 0b01100:                              # Conv T from Alt
            # T is re-read in the alternate format at its own precision
            src = fmt_for(mode['AFF'], tp)
            return self.convert_fp(inst, decode_fp(src, (tw >> 32) if tp else tw),
                                   src, fmt)

        raise ValueError('bad fp CO %x' % co)

    def encode_val(self, v, fmt, zero_exp=None):
        """Encode an FPVal as a register word in fmt (a single-precision
        field occupies the high half). Numbers and zeroes go through
        encode_fp; the special kinds follow the destination format's
        conventions: IEEE quiet NaN (payload kept, quiet bit forced) and
        infinity, DEC reserved operand. Returns (word, flags)."""
        eb, fb = fmt_expbits(fmt), fmt_fracbits(fmt)
        emax = (1 << eb) - 1

        def place(sign, e, f):
            w = (sign << (eb + fb)) | (e << fb) | f
            return (w << 32) if fmt_is_single(fmt) else w

        if v.kind == 'num':
            w, flags = encode_fp(fmt, v.sign, v.exp, v.mant, self.mode['RMS'],
                                 self.mode)
            if fp_is_dec(fmt) and flags.get('V'):
                flags['R'] = 1      # the overflowed result is a reserved operand
            return w, flags
        if v.kind == 'zero':
            if zero_exp is not None:     # IBM BS High: biased exponent kept
                return place(0, zero_exp & emax, 0), {'Z': 1}
            # IEEE keeps the sign of a zero result; DEC and IBM zeroes
            # carry a positive sign
            w, fl = encode_fp(fmt, v.sign if fp_is_ieee(fmt) else 0, 0,
                              Fraction(0), self.mode['RMS'], self.mode)
            fl['Z'] = 1
            return w, fl
        if fp_is_ieee(fmt):
            if v.kind == 'inf':
                return place(v.sign, emax, 0), {}
            # quiet NaN: the top fraction bits of the payload, quiet bit set
            f = 0
            if v.mant >= 1:
                f = (int(v.mant * (1 << fb)) - (1 << fb)) & ((1 << fb) - 1)
            return place(v.sign, emax, f | (1 << (fb - 1))), {'R': 1}
        if fp_is_dec(fmt):
            # DEC has neither NaNs nor infinities
            if v.kind == 'inf':
                return place(1, 0, 0), {'R': 1, 'V': 1, 'X': 1}
            return place(1, 0, 0), {'R': 1}
        # IBM has no special operands: an infinity reaching an IBM
        # destination overflows to true zero
        if v.kind == 'inf':
            return 0, {'V': 1, 'X': 1}
        return 0, {}

    def finish_fp(self, inst, w, single_res, flags, family):
        """Assemble a finished floating-point result: the flags in the
        Table 11 row of `family` ('ieee', 'dec' or 'ibm')."""
        fw = assemble_flags(family, inst.CO, flags)
        return w & MASK64, single_res, fw

    def round_integral(self, v, rms, fmt):
        """Round T to Integral Value: the nearest integer per the rounding
        mode, as a floating-point value. Returns (FPVal, flags); X is set
        when the operand was not already an integer (assumption ledger)."""
        x = v.exact()
        n, inx = round_fraction(abs(x), rms, v.sign)
        if n == 0:
            return FPVal(v.sign if fp_is_ieee(fmt) else 0, 'zero'), \
                {'X': 1 if inx else 0}
        m = Fraction(n)
        exp = 0
        radix = fmt_radix(fmt)
        while m >= radix:
            m /= radix
            exp += 1
        return FPVal(v.sign, 'num', exp, m, radix=radix),             {'X': 1 if inx else 0}

    def recip_seed(self, P, fmt):
        """Reciprocal Seed of P: an accurate sign, a fully accurate
        exponent and a mantissa accurate to one place (assumption ledger:
        the datasheet does not define the seed mantissa). With P = m x r^E
        the seed is 2^-E for the binary formats and s x 16^(-E-1), with
        s = floor(16 / ceil(m)), for IBM, so that seed x P always lies in
        (0, 1] -- inside the Newton-Raphson range 0 < x0 B < 2. Returns
        (FPVal, flags); NaN and reserved operands are handled by the
        caller."""
        if P.kind == 'inf':
            return FPVal(P.sign, 'zero'), {'Z': 1}
        if P.kind == 'zero':
            # a zero operand is unsuitable (I): IEEE returns an infinity of
            # the operand's sign, DEC a reserved operand, IBM a zero
            if fp_is_ieee(fmt):
                return FPVal(P.sign, 'inf'), {'I': 1}
            if fp_is_dec(fmt):
                return FPVal(1, 'res'), {'I': 1, 'R': 1}
            return FPVal(P.sign, 'zero'), {'I': 1}
        if fp_is_ibm(fmt):
            k = -(-P.mant.numerator // P.mant.denominator)     # ceil(m)
            return FPVal(P.sign, 'num', -P.exp - 1, Fraction(16 // k)), {}
        return FPVal(P.sign, 'num', -P.exp, Fraction(1)), {}

    def fp_to_int(self, inst, T, scale_exp, extra=None):
        """Convert T to Integer / Scale T to Integer by Q: a two's-complex
        integer of the result precision (32 bits single, 64 double).

        The Table 11 row follows the operand format (the IEEE/DEC/IBM
        rows of CO 00110/00111 carry V, R and I): a conversion whose
        magnitude overflows the destination integer reports V and
        delivers the limit of the range; a NaN, infinity or reserved
        operand reports I (R additionally for a NaN or reserved
        operand) and delivers 0. The rounding is inexact (X) when the
        scaled magnitude was not an integer (assumption ledger)."""
        mode = dict(self.mode)
        rms = mode['RMS']
        fmt = self.fmt()
        single_res = inst.RPR
        flags = dict(extra) if extra else {}
        if T.kind in SPECIALS:
            # a NaN, infinity or reserved operand cannot be converted
            flags.update({'S': 0, 'Z': 1})
            if T.kind != 'inf':
                flags['R'] = 1
            flags['I'] = 1
            return self.finish_fp(inst, 0, single_res, flags,
                                  family_of(fmt))
        if T.kind == 'zero':
            flags.update({'S': 0, 'Z': 1})
            return self.finish_fp(inst, 0, single_res, flags,
                                  family_of(fmt))
        x = T.exact()
        if scale_exp:
            x = x * (Fraction(fmt_radix(fmt)) ** scale_exp)
        sign = 1 if x < 0 else 0
        n, inx = round_fraction(abs(x), rms, sign)
        flags.update({'S': sign, 'Z': n == 0, 'X': 1 if inx else 0})
        lim = 1 << (31 if single_res else 63)
        if n >= lim:
            flags['V'] = 1
            res = -lim if sign else lim - 1
        else:
            res = -n if sign else n
        return self.finish_fp(inst, res, single_res, flags, family_of(fmt))
    def convert_fp(self, inst, v, src_fmt, dst_fmt):
        """Convert T between the primary and the alternate format, taking
        account of the operand (source) and result (destination)
        precisions. The exact value is re-normalized in the destination
        radix (Appendix C: the internal format carries more guard bits);
        the flags follow the Table 11 row of the destination format."""
        single_res = inst.RPR
        if v.kind == 'num':
            e, m = normalize_exact(abs(v.exact()), fmt_radix(dst_fmt))
            w, flags = encode_fp(dst_fmt, v.sign, e, m, self.mode['RMS'],
                                 self.mode)
        else:
            w, flags = self.encode_val(v, dst_fmt)
            if v.kind == 'nan_s':
                flags['I'] = 1
            if v.kind == 'zero':
                flags['Z'] = 1
        flags['S'] = (w >> 63) & 1
        return self.finish_fp(inst, w, single_res, flags,
                              family_of(dst_fmt))

    # ------------------------------------------------ status update
    def apply_status(self, flags):
        """Update latching exception bits from the operation flags
        (flag letter -> status bit), then ES."""
        m = self.mode
        bit_of = {'Z': 5, 'X': 4, 'U': 3, 'V': 2, 'R': 1, 'I': 0}
        mask_of = {'Z': 27, 'X': 26, 'U': 25, 'V': 24, 'R': 23, 'I': 22}
        mw = self.mode_word()
        for letter, bit in bit_of.items():
            if flags.get(letter, False):
                self.status |= 1 << bit
        # exception status
        es = 0
        for letter, bit in bit_of.items():
            if (self.status >> bit) & 1 and not (mw >> mask_of[letter]) & 1:
                es = 1
        if es:
            self.status |= 1 << 6
        # halt on error
        if m['HE'] and es:
            self.halted = 1

    def start_operation(self, inst, direct_write=None):
        """Begin an operation: temps transfer (valid bits) + optional
        direct write of the accompanying datum."""
        sb = self.status_bits()
        # temps transfer for valid temps
        if sb['IVA']:
            self.I = self.IT
            self.status &= ~(1 << 9)  # IVA=0
        if sb['RVA']:
            self.R = self.RT
            self.status &= ~(1 << 7)
        if sb['SVA']:
            self.S = self.ST
            self.status &= ~(1 << 8)
        self.status &= ~(1 << 10)  # OPP=0
        if direct_write == 'R':
            self.R = self.pending_direct_R
        elif direct_write == 'S':
            self.S = self.pending_direct_S
        elif direct_write == 'I':
            self.I = self.pending_direct_I
        self.op_active = 1
        self.op_instr = inst
        if self.mode['PL']:
            self.op_cycles_left = self.mode['PLTC']  # stage 1 traversal
            self.pipe.append({'instr': inst, 'valid': True})
        else:
            self.op_cycles_left = self.timer_for(inst)

    def complete_operation(self):
        """Finish the running flow-through operation: compute result,
        update flags/status/register file."""
        inst = self.op_instr
        word, single, fw = self.run_operation(inst)
        self.F = word
        self.flags_q = fw
        if self.dummy_op:
            # retimed operation: results not written to status or RF
            self.op_active = 0
            self.op_cycles_left = 0
            self.op_instr = None
            self.dummy_op = 0
            return
        if inst.RF and not (self.mode['HE'] and self.unmasked_es()):
            self.RF[inst.RFS] = word
            bit = 1 << inst.RFS
            self.prec = (self.prec & ~bit) | (bit if single else 0)
        self.apply_status(self.flags_of_word(fw, inst))
        self.op_active = 0
        self.op_cycles_left = 0
        self.op_instr = None

    def flags_of_word(self, fw, inst):
        """Reverse-assemble the 7-bit flag word into letters for status
        mapping (only exception letters matter)."""
        out = {}
        pat = FLAGS11[self.flag_family(inst)][inst.CO]
        for i, ch in enumerate(pat):
            if ch in ('-', '.'):
                continue
            out[ch] = (fw >> (6 - i)) & 1
        return out

    # ------------------------------------------------ pipeline helpers
    def entry_delivery(self):
        """Deliver results for entries reaching their final stage at this
        operation start. Deepest first. Returns True if any entry was
        removed."""
        delivered = False
        while self.pipe:
            e = self.pipe[-1]
            if e['stage'] < e['depth'] + 1:
                break
            # this entry delivers now (or produces no update if invalid)
            if e['valid']:
                word, single, fw = self.run_operation(
                    Instr(e['instr']),
                    t_override_word=e.get('t_word'),
                    t_override_prec=e.get('t_prec'))
                self.F = word
                self.flags_q = fw
                di = Instr(e['instr'])
                if di.RF:
                    self.RF[di.RFS] = word
                    bit = 1 << di.RFS
                    self.prec = (self.prec & ~bit) | (bit if single else 0)
                self.apply_status(self.flags_of_word(fw, di))
            self.pipe.pop()
            delivered = True
            break
        return delivered

    def pipeline_start(self, inst, direct_write=None):
        """Start a pipelined operation at this edge: advance the pipe,
        deliver matured entries, capture the new op into stage 1."""
        sb = self.status_bits()
        if sb['IVA']:
            self.I = self.IT
            self.status &= ~(1 << 9)
        if sb['RVA']:
            self.R = self.RT
            self.status &= ~(1 << 7)
        if sb['SVA']:
            self.S = self.ST
            self.status &= ~(1 << 8)
        self.status &= ~(1 << 10)
        if direct_write == 'R':
            self.R = self.pending_direct_R
        elif direct_write == 'S':
            self.S = self.pending_direct_S
        elif direct_write == 'I':
            self.I = self.pending_direct_I
        self.pending_direct_R = self.pending_direct_S = None
        self.pending_direct_I = None
        mac = is_mac(inst.CO)
        # resolve T for the deepest MAC that still needs it (the T source
        # is the FOLLOWING instruction's TMS — i.e. this instruction's)
        for e in self.pipe:
            if e.get('needs_t'):
                tw, tp = self.fetch_t_for(inst)
                e['t_word'] = tw
                e['t_prec'] = tp
                e['needs_t'] = False
                break
        # age every entry
        for e in self.pipe:
            e['stage'] += 1
        self.entry_delivery()
        self.pipe.insert(0, {'instr': inst.word, 'stage': 1,
                             'valid': True,
                             'depth': 3 if mac else 2,
                             'mac': mac,
                             'needs_t': mac})
        self.op_active = 1
        self.op_instr = inst
        self.op_cycles_left = self.mode['PLTC']

    def fetch_t_for(self, inst):
        sel = inst.TMS
        if sel == 0b0000:
            return self.R, inst.IPR
        if sel == 0b0001:
            return self.S, inst.IPR
        if 0b1000 <= sel <= 0b1111:
            return self.RF[sel - 8], (self.prec >> (sel - 8)) & 1
            return self.const_word(sel, inst.IF == 1), 0

    def invalidate_pipeline(self):
        for e in self.pipe:
            e['valid'] = False

    # ------------------------------------------------ main cycle
    def step(self, rw, opt, dreqt1, dreqt0, dreq, binv, slave, oe,
             reset_n, rbus, sbus, ibus):
        """One clock cycle: inputs sampled at the rising edge; outputs
        are the registered outputs valid during THIS cycle (i.e. the
        result of the previous edge). Returns (outputs dict).

        Inputs: rw/opt = transaction encoding; rbus/sbus/ibus = 32-bit
        bus values; async reset_n; slave/oe."""
        out = {'cda': self.cda_q, 'drdy': self.drdy_q, 'derr': self.derr_q,
               'excp': self.excp_q, 'f': self.f_q, 'f_oe': self.f_oe_q}

        # ---- asynchronous reset dominance
        if not reset_n:
            self.reset_state()
            self.cda_q = 0  # CDA active during reset
            self.drdy_q = 1
            self.derr_q = 1
            self.excp_q = 1
            self.f_oe_q = 0
            self.mserr_q = 0
            return {'cda': 0, 'drdy': 1, 'derr': 1, 'excp': 1,
                    'f': 0, 'f_oe': 0, 'mserr': 0}

        valid = dreqt1 and binv and (not dreq) and (not slave)

        # ---------------- operation timers and completions (first, so
        # that request handling sees post-edge state)
        if self.op_active and not self.mode['PL']:
            self.op_cycles_left -= 1
            if self.op_cycles_left <= 0:
                self.complete_operation()
        if self.op_active and self.mode['PL']:
            # stage 1 traversal completes; entries age at the next start
            self.op_active = 0
            self.op_cycles_left = 0

        # pending op start (temps -> working) when nothing runs
        if (not self.op_active) and (self.status & (1 << 10)) and \
                self.spec_complete() and not self.halted:
            if self.mode['PL']:
                self.pipeline_start(self.pending_instr())
            else:
                self.start_operation(self.pending_instr())

        # ---------------- next-state outputs
        nx_cda = 1
        nx_drdy = 1
        nx_derr = 1
        nx_f = 0
        nx_foe = 0

        req = None
        if valid:
            if rw == 0:
                req = ('w', opt)
            elif opt <= 0b100:
                req = ('r', opt)
        halted = self.halted

        # ---- CDA next state
        if halted:
            nx_cda = 1
        elif self.op_active and self.spec_complete():
            nx_cda = 1
        else:
            nx_cda = 0

        # ---- write handling
        accept = None
        if req and req[0] == 'w':
            if halted:
                if req != self.last_req:
                    nx_derr = 0  # one cycle after the request
            elif self.cda_q == 0:
                accept = req[1]
        self.last_req = req

        # ---- apply accepted write
        start_now = None
        if accept is not None:
            optw = accept
            pl_before = self.mode['PL']
            if optw == 0b000:  # Write Operand R
                word64 = ((rbus & MASK32) << 32) | (sbus & MASK32)
                self.RT = word64
                self.status |= 1 << 7
                if dreqt0:
                    self.pending_direct_R = word64
                    if self.op_active:
                        self.status |= 1 << 10
                    else:
                        start_now = 'R'
            elif optw == 0b001:  # Write Operand S
                word64 = ((rbus & MASK32) << 32) | (sbus & MASK32)
                self.ST = word64
                self.status |= 1 << 8
                if dreqt0:
                    self.pending_direct_S = word64
                    if self.op_active:
                        self.status |= 1 << 10
                    else:
                        start_now = 'S'
            elif optw == 0b010:  # Write Operands R, S
                self.RT = ((rbus & MASK32) << 32) | (rbus & MASK32)
                self.ST = ((sbus & MASK32) << 32) | (sbus & MASK32)
                self.status |= (1 << 7) | (1 << 8)
                if dreqt0:
                    self.pending_direct_R = self.RT
                    self.pending_direct_S = self.ST
                    if self.op_active:
                        self.status |= 1 << 10
                    else:
                        start_now = 'RS'
            elif optw == 0b011:  # Write Mode
                self.set_mode_word(((sbus & MASK32) << 32) | (rbus & MASK32))
                if self.mode['PL'] and not pl_before:
                    self.invalidate_pipeline()
            elif optw == 0b100:  # Write Status
                self.status = (rbus & MASK32) & 0x7FF
                if dreqt0:
                    if self.mode['PL']:
                        self.invalidate_pipeline()
                    else:
                        # retime the instruction-register operation with
                        # results suppressed
                        self.op_active = 1
                        self.op_cycles_left = self.timer_for(Instr(self.I))
                        self.op_instr = Instr(self.I)
                        self.dummy_op = 1
            elif optw == 0b101:  # Write RF Precisions
                self.prec = (self.prec & 0xFF000000) | (rbus & 0xFF)
            elif optw == 0b110:  # Write Instruction
                self.IT = ibus & MASK32
                self.status |= 1 << 9
                if dreqt0:
                    self.pending_direct_I = ibus & MASK32
                    if self.op_active:
                        self.status |= 1 << 10
                    else:
                        start_now = 'I'
            elif optw == 0b111:  # Advance Temp Registers
                sb = self.status_bits()
                if sb['IVA']:
                    self.I = self.IT
                    self.status &= ~(1 << 9)
                if sb['RVA']:
                    self.R = self.RT
                    self.status &= ~(1 << 7)
                if sb['SVA']:
                    self.S = self.ST
                    self.status &= ~(1 << 8)
                self.status &= ~(1 << 10)

        # ---- DREQT0 operation start (no op in progress next cycle)
        if start_now is not None:
            if self.mode['PL']:
                self.pipeline_start(self.pending_instr(),
                                    direct_write=start_now)
            else:
                self.start_operation(self.pending_instr(),
                                     direct_write=start_now)

        # ---- read handling: an outstanding (held) read responds when
        # the result is available; the response outputs are computed at
        # this edge and registered into the following cycle
        responded = False
        if req and req[0] == 'r':
            self.read_outstanding = req[1]
        if self.read_outstanding is not None and not req:
            pass  # request released without response: drop it
        if req and req[0] == 'r' and self.read_outstanding == req[1]:
            hold = (self.spec_complete() if self.mode['PL']
                    else (self.op_active or self.spec_complete()))
            if not hold:
                optb = self.read_outstanding
                word, oeb = self.read_word(optb)
                nx_f = word
                nx_foe = oeb
                nx_drdy = 0
                if not dreqt0 and self.unmasked_es():
                    nx_derr = 0
                if optb == 0b001:
                    self.lsb_read_armed = 1
                else:
                    self.lsb_read_armed = 0
                if self.save_active and optb == 0b100:
                    pass  # save_word advanced the pointer already
                responded = True
                if optb != 0b100:
                    self.read_outstanding = None
                else:
                    # save state: keep the sequence armed for the next
                    # identical request
                    pass
        if req != ('r', 0b100):
            if req is None or req != ('r', 0b100):
                if not (req and req[0] == 'r' and req[1] == 0b100):
                    self.save_active = 0
                    self.save_word_idx = 0

        # EXCP level output
        nx_excp = 0 if (self.unmasked_es() and self.mode['EX']) else 1

        # ---- slave/oe three-state control
        if slave or oe:
            nx_cda = 1
            nx_drdy = 1
            nx_derr = 1
            nx_excp = 1
            nx_foe = 0

        # ---- register outputs (MSERR tied Low; never three-stated)
        self.cda_q = nx_cda
        self.drdy_q = nx_drdy
        self.derr_q = nx_derr
        self.f_q = nx_f
        self.f_oe_q = nx_foe
        self.excp_q = nx_excp
        self.mserr_q = 0

        out = {'cda': self.cda_q, 'drdy': self.drdy_q, 'derr': self.derr_q,
               'excp': self.excp_q, 'f': self.f_q, 'f_oe': self.f_oe_q,
               'mserr': 0}
        return out

    def read_word(self, optb):
        """F-bus word + drive for a read response (datasheet: LSBs/MSBs/
        flags/status one word per request; save state walks the 30-word
        sequence)."""
        if optb == 0b000:
            return (self.F >> 32) & MASK32, 1
        if optb == 0b001:
            return self.F & MASK32, 1
        if optb == 0b010:
            return self.flags_q & 0x7F, 1
        if optb == 0b011:
            return self.status & 0x7FF, 1
        if optb == 0b100:
            if not self.save_active:
                self.save_active = 1
                self.save_word_idx = 0
            w = self.save_seq_word(self.save_word_idx)
            self.save_word_idx = min(30, self.save_word_idx + 1)
            return w, 1
        raise ValueError(optb)

    def save_seq_word(self, idx):
        if idx == 0:
            return self.I & MASK32
        if idx == 1:
            return self.IT & MASK32
        if idx == 2:
            return self.R & MASK32
        if idx == 3:
            return (self.R >> 32) & MASK32
        if idx == 4:
            return self.S & MASK32
        if idx == 5:
            return (self.S >> 32) & MASK32
        if idx == 6:
            return self.RT & MASK32
        if idx == 7:
            return (self.RT >> 32) & MASK32
        if idx == 8:
            return self.ST & MASK32
        if idx == 9:
            return (self.ST >> 32) & MASK32
        if idx == 10:
            return self.status & 0x7FF
        if idx == 11:
            return self.prec & MASK32
        if 12 <= idx <= 27:
            rf = (idx - 12) // 2
            if (idx - 12) % 2 == 0:
                return self.RF[rf] & MASK32
            return (self.RF[rf] >> 32) & MASK32
        if idx == 28:
            return self.mode_word() & MASK32
        return (self.mode_word() >> 32) & MASK32


# ============================================================== check table
def check_table():
    """Transcription guard: pin the model against documented values."""
    fails = []

    def chk(name, got, want):
        if got != want:
            fails.append('%s: got %r want %r' % (name, got, want))
            print('FAIL %s: got %r want %r' % (name, got, want))
        else:
            print('ok  ', name)

    # --- Table 8 constants through fp_const -> encode round trip
    fam_fmt = {'ieee': FMT_IEEE_DP, 'dec_d': FMT_DEC_D,
               'dec_g': FMT_DEC_G, 'ibm': FMT_IBM_DP}
    mode0 = {'TRP': 0, 'SAT': 0, 'SU': 0, 'AP': 1, 'RMS': 0, 'BU': 0, 'BS': 0}
    for fam, fmt in fam_fmt.items():
        selmap = {'ZERO': 2, 'HALF': 3, 'ONE': 4, 'TWO': 5, 'THREE': 6,
                  'PI': 7}
        for cname, sel in selmap.items():
            v = fp_const(fmt, sel)
            if v.kind == 'zero':
                chk('const %s/%s' % (fam, cname), 0, CONST_HEX[fam][cname])
            else:
                w, _ = encode_fp(fmt, v.sign, v.exp, v.mant, RM_NEAREST_EVEN,
                                 mode0)
                chk('const %s/%s' % (fam, cname), w & MASK64,
                    CONST_HEX[fam][cname])

    # --- decode checks (single-precision words passed unshifted; the
    # register convention keeps them in the high half)
    v = decode_fp(FMT_IEEE_SP, 0x3FC00000)
    chk('ieee sp 1.5', float(v.exact()), 1.5)
    v = decode_fp(FMT_IEEE_SP, 0x00000001)
    chk('ieee sp min denormal', float(v.exact()), 2.0 ** -149)
    v = decode_fp(FMT_IEEE_DP, 0x400C000000000000)
    chk('ieee dp 3.5', float(v.exact()), 3.5)
    v = decode_fp(FMT_DEC_F, 0x43008000)
    chk('dec f 0x43008000', float(v.exact()),
        (1 + 0x008000 / float(1 << 23)) * 2.0 ** (134 - 128 - 1))

    # --- Appendix C trapped-overflow example:
    # DP 0x52B123456789ABCD -> SP with TRP=1, nearest -> 0x75891A2B, V and X
    acc = Accelerator()
    acc.set_mode_word(1 << 6)  # TRP
    acc.R = 0x52B123456789ABCD
    inst = Instr((0b0000 << 24) | (1 << 14))
    word, single, fw = acc.run_operation(inst)
    chk('appendixC trapped overflow result', (word >> 32) & MASK32, 0x75891A2B)
    fl = acc.flags_of_word(fw, inst)
    chk('appendixC flags V', fl.get('V', 0), 1)
    chk('appendixC flags X', fl.get('X', 0), 1)

    # --- rounding modes on the halfway case 1 + 2^-53 (DP)
    for rms, wantf in [(RM_NEAREST_EVEN, 0x3FF0000000000000),
                       (RM_MINUS_INF, 0x3FF0000000000000),
                       (RM_PLUS_INF, 0x3FF0000000000001),
                       (RM_ZERO, 0x3FF0000000000000),
                       (RM_NEAREST_DEC, 0x3FF0000000000001),
                       (RM_AWAY, 0x3FF0000000000001)]:
        x = Fraction(1) + Fraction(1, 2 ** 53)
        w, _ = encode_fp(FMT_IEEE_DP, 0, 0, x, rms, mode0)
        chk('rounding rms=%d' % rms, w, wantf)

    # --- directed rows through run_operation
    def mkinst(co, if_=0, sip=0, siq=0, sit=0, sif=0, pms=0, qms=1, tms=0,
               ipr=0, rpr=0, rf=0, rfs=0):
        return Instr((rf << 31) | (rfs << 28) | (pms << 24) | (qms << 20) |
                     (tms << 16) | (ipr << 15) | (rpr << 14) |
                     (sip << 12) | (siq << 10) | (sit << 8) | (sif << 6) |
                     (if_ << 5) | co)

    acc2 = Accelerator()
    acc2.set_mode_word(0)
    acc2.R = 0x4000000000000000
    acc2.S = 0x4008000000000000
    word, single, fw = acc2.run_operation(mkinst(0b00001, 0, pms=0, tms=1))
    chk('fp add 2+3', word, 0x4014000000000000)
    word, single, fw = acc2.run_operation(mkinst(0b00010, 0, pms=0, qms=1))
    chk('fp mul 2x3', word, 0x4018000000000000)
    acc2.R = 5
    acc2.S = (-3) & MASK64
    word, single, fw = acc2.run_operation(mkinst(0b00001, 1, pms=0, tms=1))
    chk('int add 5-3', word & MASK64, 2)
    acc2.mode['MS'] = 1
    acc2.mode['MF'] = 0
    acc2.R = 7
    acc2.S = 6
    word, single, fw = acc2.run_operation(
        mkinst(0b00010, 1, pms=0, qms=1, ipr=1, rpr=1))
    chk('int mul 7x6 LSBs', word & MASK32, 42)
    acc2.S = (-1) & MASK64
    acc2.R = 0x0F0F0F0F0F0F0F0F
    word, single, fw = acc2.run_operation(mkinst(0b10010, 1, pms=0, tms=1))
    chk('int xor not', word & MASK64, (~0x0F0F0F0F0F0F0F0F) & MASK64)

    # --- Table 11 flag placement
    rows = [
        ('ieee', 0b00000, {'S': 1, 'Z': 1, 'X': 1, 'U': 1, 'V': 1,
                           'R': 1, 'I': 1}, 0x7F),
        ('ieee', 0b00011, {'S': 1, '=': 1, '>': 0, '<': 0, '#': 1,
                           'R': 1, 'I': 1}, 0b1100111),
        ('ibm', 0b00011, {'S': 1, '=': 1, '>': 1, '<': 1}, 0b1111000),
        ('int', 0b00001, {'S': 1, 'Z': 0, 'V': 0, 'C': 1}, 0b1000001),
        ('int', 0b11000, {'S': 1}, 0b1000000),
    ]
    for fam, co, fv, want in rows:
        chk('flags11 %s/%s' % (fam, format(co, '05b')),
            assemble_flags(fam, co, fv), want)

    # --- transaction write tables via step()
    acc3 = Accelerator()
    acc3.cda_q = 0
    acc3.step(0, 0, 1, 0, 0, 1, 0, 0, 1, 0xAABBCCDD, 0x11223344, 0)
    chk('wopR cda', acc3.cda_q, 0)
    chk('wopR rtemp', acc3.RT, (0xAABBCCDD << 32) | 0x11223344)
    chk('wopR rva', (acc3.status >> 7) & 1, 1)
    chk('wopR opp', (acc3.status >> 10) & 1, 0)
    acc3b = Accelerator()
    acc3b.cda_q = 0
    acc3b.step(0, 2, 1, 0, 0, 1, 0, 0, 1, 0xDEADBEEF, 0xCAFEBABE, 0)
    chk('wopsR rtemp', acc3b.RT, (0xDEADBEEF << 32) | 0xDEADBEEF)
    chk('wopsS stemp', acc3b.ST, (0xCAFEBABE << 32) | 0xCAFEBABE)

    # --- save-state sequence
    acc4 = Accelerator()
    acc4.I = 0x12345678
    acc4.IT = 0x9ABCDEF0
    acc4.R = (0xDEADBEEF << 32) | 0x01020304
    acc4.RF[7] = 0x5555555555555555
    acc4.set_mode_word(0x4000000000000003)
    words = []
    acc4.cda_q = 0
    for i in range(31):
        o = acc4.step(1, 4, 1, 0, 0, 1, 0, 0, 1, 0, 0, 0)
        words.append(o['f'])
        acc4.cda_q = 0
    chk('save[0] I', words[0], 0x12345678)
    chk('save[1] IT', words[1], 0x9ABCDEF0)
    chk('save[2] R lsb', words[2], 0x01020304)
    chk('save[3] R msb', words[3], 0xDEADBEEF)
    chk('save[27] RF7 lsb', words[27], 0x55555555)

    print('check-table: %d failures' % len(fails))
    return fails


# ============================================================ vector gen
def gen_vectors(n_steps=4000, seed=0x29027):
    """Protocol-aware transaction stream: the generator replays the
    model cycle by cycle, holding write requests while CDA is High and
    backing off after DERR, mixing directed phases with seeded-random
    transactions (deterministic LCG so vectors are reproducible)."""
    acc = Accelerator()
    rng_state = seed

    def rnd(n):
        nonlocal rng_state
        rng_state = (rng_state * 6364136223846793005 +
                     1442695040888963407) & ((1 << 64) - 1)
        return (rng_state >> 33) % n

    vectors = []

    def emit(*args):
        rw, opt, dt1, dt0, dreq, binv, slave, oe, rst, r, s, i = args
        out = acc.step(rw, opt, dt1, dt0, dreq, binv, slave, oe, rst,
                       r, s, i)
        vectors.append((*args,
                        out['cda'], out['drdy'], out['derr'], out['excp'],
                        out['mserr'], out['f_oe'], out['f']))
        return out

    def idle(n):
        for _ in range(n):
            emit(0, 0, 0, 0, 1, 0, 0, 0, 1, 0, 0, 0)

    def write_mode(w):
        while True:
            o = emit(0, 0b011, 1, 0, 0, 1, 0, 0, 1,
                     w & MASK32, (w >> 32) & 0x7FFFFFFF, 0)
            if o['cda'] == 0:
                return

    def write_operand_r(word64, dt0=0):
        while True:
            o = emit(0, 0b000, 1, dt0, 0, 1, 0, 0, 1,
                     (word64 >> 32) & MASK32, word64 & MASK32, 0)
            if o['cda'] == 0:
                return o

    def write_operand_s(word64, dt0=0):
        while True:
            o = emit(0, 0b001, 1, dt0, 0, 1, 0, 0, 1,
                     (word64 >> 32) & MASK32, word64 & MASK32, 0)
            if o['cda'] == 0:
                return o

    def write_operands_rs(rw32, sw32, dt0=0):
        while True:
            o = emit(0, 0b010, 1, dt0, 0, 1, 0, 0, 1, rw32, sw32, 0)
            if o['cda'] == 0:
                return o

    def write_instr(word32, dt0=0):
        while True:
            o = emit(0, 0b110, 1, dt0, 0, 1, 0, 0, 1, 0, 0, word32)
            if o['cda'] == 0:
                return o

    def read_msbs():
        for _ in range(300):
            o = emit(1, 0b000, 1, 0, 0, 1, 0, 0, 1, 0, 0, 0)
            if o['drdy'] == 0:
                return o
        return None

    def read_lsbs_then_msbs():
        for _ in range(300):
            o = emit(1, 0b001, 1, 0, 0, 1, 0, 0, 1, 0, 0, 0)
            if o['drdy'] == 0:
                break
        else:
            return None
        for _ in range(300):
            o = emit(1, 0b000, 1, 0, 0, 1, 0, 0, 1, 0, 0, 0)
            if o['drdy'] == 0:
                return o
        return None

    def read_flags():
        for _ in range(300):
            o = emit(1, 0b010, 1, 0, 0, 1, 0, 0, 1, 0, 0, 0)
            if o['drdy'] == 0:
                return o
        return None

    def read_status():
        for _ in range(300):
            o = emit(1, 0b011, 1, 0, 0, 1, 0, 0, 1, 0, 0, 0)
            if o['drdy'] == 0:
                return o
        return None

    def do_op(instr_word, r=None, s=None, dt0_on_s=True):
        write_instr(instr_word)
        if r is not None:
            write_operand_r(r)
        if s is not None:
            write_operand_s(s, dt0=1 if dt0_on_s else 0)
        idle(9)
        read_lsbs_then_msbs()
        read_flags()

    # ---------------- directed phases
    for _ in range(4):
        emit(0, 0, 0, 0, 1, 0, 0, 0, 0, 0, 0, 0)  # reset
    emit(0, 0, 0, 0, 1, 0, 0, 0, 1, 0, 0, 0)
    write_mode(0)  # IEEE, flow-through, PLTC/MATC/MVTC = 3

    fmt_pairs = [(0, 0), (1, 1), (2, 2), (3, 3)]
    for pff, aff in fmt_pairs:
        write_mode(pff | (aff << 2))
        r = 0x4000000000000000
        s = 0x4008000000000000
        for co in (0b00000, 0b00001, 0b00010, 0b00011, 0b00100, 0b00101,
                   0b00110, 0b00111, 0b01000, 0b01001, 0b01010, 0b01011,
                   0b01100):
            inst = (0b00 << 12) | (0b00 << 10) | (0b00 << 8) | (0b00 << 6) | \
                   (0 << 5) | co
            do_op(inst, r=r, s=s)
            inst_t = (0b00 << 12) | (0b00 << 10) | (0b01 << 8) | (0b00 << 6) | \
                     (0 << 5) | co
            do_op(inst_t, r=r, s=s)

    # save-state burst (31 requests: 30 words + one extra)
    for i in range(31):
        emit(1, 0b100, 1, 0, 0, 1, 0, 0, 1, 0, 0, 0)

    # pipeline mode sequences
    write_mode(1 << 20)  # PL=1
    inst_add = 0b00001 | (0 << 5)
    inst_mul = 0b00010 | (0 << 5)
    inst_mac = 0b01000 | (0 << 5)
    for k in range(6):
        write_instr(inst_add if k % 2 == 0 else inst_mul)
        write_operand_r(0x4000000000000000 + k, dt0=0)
        write_operand_s(0x4008000000000000 + k, dt0=1)
        idle(2)
    for k in range(6):
        write_instr(inst_mac)
        write_operand_r(0x4000000000000000 + k, dt0=0)
        write_operand_s(0x4008000000000000 + k, dt0=1)
        idle(2)
    idle(10)

    # ---------------- random phase (deterministic LCG)
    for step_i in range(n_steps):
        pick = rnd(100)
        if pick < 25:
            if_ = rnd(2)
            if if_ == 0:
                co = rnd(13)  # FP base ops 00000..01100
            else:
                # integer base ops: 00000..00111 and 10000..10101
                if rnd(2):
                    co = rnd(8)
                else:
                    co = 16 + rnd(6)
            inst = (rnd(4) << 12) | (rnd(4) << 10) | (rnd(4) << 8) | \
                   (rnd(4) << 6) | (if_ << 5) | co
            write_instr(inst, dt0=rnd(2))
            if rnd(2):
                write_operand_r(rnd(1 << 64), dt0=0)
            if rnd(2):
                write_operand_s(rnd(1 << 64), dt0=1)
            idle(rnd(3))
            rr = rnd(3)
            if rr == 0:
                read_lsbs_then_msbs()
            elif rr == 1:
                read_flags()
            elif rr == 2:
                read_status()
        elif pick < 30:
            read_msbs()
        elif pick < 35:
            write_mode(rnd(16) | (rnd(4) << 12) | (rnd(2) << 11) |
                       (rnd(2) << 20) | (rnd(6) << 14))
        elif pick < 40:
            write_operand_r(rnd(1 << 64), dt0=rnd(2))
        elif pick < 45:
            write_operand_s(rnd(1 << 64), dt0=rnd(2))
        elif pick < 50:
            write_operands_rs(rnd(1 << 32), rnd(1 << 32), dt0=rnd(2))
        elif pick < 55:
            for i in range(rnd(6) + 1):
                emit(1, 0b100, 1, 0, 0, 1, 0, 0, 1, 0, 0, 0)
        elif pick < 60:
            idle(rnd(4) + 1)
        elif pick < 65:
            st = 0 if rnd(2) else rnd(1 << 11)
            o = emit(0, 0b100, 1, rnd(2), 0, 1, 0, 0, 1, st, 0, 0)
            while o['cda'] == 1:
                o = emit(0, 0b100, 1, 0, 0, 1, 0, 0, 1, st, 0, 0)
        elif pick < 70:
            pw = rnd(256)
            o = emit(0, 0b101, 1, 0, 0, 1, 0, 0, 1, pw, 0, 0)
            while o['cda'] == 1:
                o = emit(0, 0b101, 1, 0, 0, 1, 0, 0, 1, pw, 0, 0)
        else:
            idle(rnd(2))

    return vectors


def write_vectors(vectors):
    """Vectors go to stdout; the run script redirects into the testbench
    directory (no file handling inside this script)."""
    print('# rw opt dt1 dt0 dreq binv slave oe rst rbus sbus ibus '
          '| cda drdy derr excp mserr f_oe f')
    for v in vectors:
        print(' '.join(str(x) for x in v))


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('--check-table', action='store_true')
    ap.add_argument('--vectors', action='store_true')
    ap.add_argument('--steps', type=int, default=4000)
    ap.add_argument('--seed', type=int, default=0x29027)
    args = ap.parse_args()
    if args.check_table:
        fails = check_table()
        sys.exit(1 if fails else 0)
    if args.vectors:
        vecs = gen_vectors(args.steps, args.seed)
        write_vectors(vecs)
        return
    print('nothing to do; use --check-table or --vectors')


if __name__ == '__main__':
    main()
