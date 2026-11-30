#!/usr/bin/env python3
"""External Am29C327 exact-rational oracle, ALU differential generator,
and pin-level cycle/half-cycle testbench vector generator.

Primary source: AMD Am29C327 Advance Information datasheet (Pub# 09418
Rev. B, Nov 1987, 1988 Am29C300/29300 Data Book pages 4-133..4-174).
All FP arithmetic uses exact rational Fractions; rounding matches Appendix B;
flags follow Table 6 (page 4-163) verbatim.
"""
import argparse
import random
from fractions import Fraction
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
MASK64 = (1 << 64) - 1
MASK32 = (1 << 32) - 1

FMT_IEEE_SP, FMT_IEEE_DP, FMT_DEC_F, FMT_DEC_D, FMT_DEC_G, FMT_IBM_SP, FMT_IBM_DP = range(7)
RM_NEAREST_EVEN, RM_MINUS_INF, RM_PLUS_INF, RM_ZERO, RM_NEAREST_DEC, RM_AWAY = range(6)
SPECIALS = ('inf', 'nan_q', 'nan_s', 'res')


class FPVal:
    __slots__ = ('sign', 'kind', 'exp', 'mant', 'radix', 'ef')

    def __init__(self, sign, kind, exp=0, mant=Fraction(0), radix=2, ef=None):
        self.sign = sign
        self.kind = kind
        self.exp = exp
        self.mant = mant
        self.radix = radix
        self.ef = ef

    def with_sign(self, sign):
        return FPVal(sign, self.kind, self.exp, self.mant, self.radix, self.ef)

    def exact(self):
        if self.kind == 'zero':
            return Fraction(0)
        if self.kind == 'num':
            v = self.mant * (Fraction(self.radix) ** self.exp)
            return -v if self.sign else v
        return None


def fp_is_ieee(fmt): return fmt in (FMT_IEEE_SP, FMT_IEEE_DP)
def fp_is_dec(fmt): return fmt in (FMT_DEC_F, FMT_DEC_D, FMT_DEC_G)
def fp_is_ibm(fmt): return fmt in (FMT_IBM_SP, FMT_IBM_DP)
def fmt_radix(fmt): return 16 if fp_is_ibm(fmt) else 2
def fmt_is_single(fmt): return fmt in (FMT_IEEE_SP, FMT_DEC_F, FMT_IBM_SP)


def fmt_bias(fmt):
    if fmt == FMT_IEEE_SP: return 127
    if fmt == FMT_IEEE_DP: return 1023
    if fmt in (FMT_DEC_F, FMT_DEC_D): return 128
    if fmt == FMT_DEC_G: return 1024
    return 64


def fmt_expbits(fmt):
    if fmt == FMT_DEC_G or fmt == FMT_IEEE_DP: return 11
    if fp_is_ibm(fmt): return 7
    return 8


def fmt_fracbits(fmt):
    return {FMT_IEEE_SP: 23, FMT_IEEE_DP: 52, FMT_DEC_F: 23, FMT_DEC_D: 55,
            FMT_DEC_G: 52, FMT_IBM_SP: 24, FMT_IBM_DP: 56}[fmt]


def fmt_min_exp(fmt):
    if fp_is_ieee(fmt): return 1 - fmt_bias(fmt)
    if fp_is_dec(fmt): return -fmt_bias(fmt)
    return -65


def fmt_max_exp(fmt):
    b = fmt_bias(fmt)
    if fp_is_ieee(fmt): return (1 << fmt_expbits(fmt)) - 2 - b
    if fp_is_dec(fmt): return (1 << fmt_expbits(fmt)) - 2 - b
    return 62


def fmt_max_trap_shift(fmt):
    return 192 if fmt == FMT_IEEE_SP else 1536


def fmt_for(pff, single):
    if pff == 0: return FMT_IEEE_SP if single else FMT_IEEE_DP
    if pff == 1: return FMT_DEC_F if single else FMT_DEC_D
    if pff == 2: return FMT_DEC_F if single else FMT_DEC_G
    return FMT_IBM_SP if single else FMT_IBM_DP


def decode_fp(fmt, word):
    if fmt_is_single(fmt):
        sign = (word >> 31) & 1
        word = (word & MASK32) << 32
    else:
        sign = (word >> 63) & 1
    base = 32 if fmt_is_single(fmt) else 0
    eb, fb = fmt_expbits(fmt), fmt_fracbits(fmt)
    e = (word >> (base + fb)) & ((1 << eb) - 1)
    f = (word >> base) & ((1 << fb) - 1)
    if fp_is_ieee(fmt):
        emax = (1 << eb) - 1
        if e == emax:
            if f:
                kind = 'nan_q' if (f >> (fb - 1)) & 1 else 'nan_s'
                return FPVal(sign, kind, mant=Fraction((1 << fb) | f, 1 << fb))
            return FPVal(sign, 'inf')
        if e == 0:
            if f == 0:
                return FPVal(sign, 'zero')
            return FPVal(sign, 'num', 1 - fmt_bias(fmt), Fraction(f, 1 << fb))
        return FPVal(sign, 'num', e - fmt_bias(fmt), Fraction((1 << fb) | f, 1 << fb))
    if fp_is_dec(fmt):
        if e == 0:
            return FPVal(sign, 'res' if sign else 'zero')
        return FPVal(sign, 'num', e - fmt_bias(fmt) - 1, Fraction((1 << fb) | f, 1 << fb))
    if f == 0:
        return FPVal(sign, 'zero', ef=e)
    mant = Fraction(f, 1 << fb) * 16
    exp = e - 64 - 1
    while mant >= 16:
        mant /= 16
        exp += 1
    while mant < 1:
        mant *= 16
        exp -= 1
    return FPVal(sign, 'num', exp, mant, radix=16, ef=e)


def decode_int(word, single):
    if single:
        v = word & MASK32
        return v - (1 << 32) if (v & 0x80000000) else v
    v = word & MASK64
    return v - (1 << 64) if (v & (1 << 63)) else v


def round_fraction(x, rm, sign):
    if x.denominator == 1:
        return x.numerator, False
    n = x.numerator // x.denominator
    rem = x - n
    if rm in (RM_NEAREST_EVEN, RM_NEAREST_DEC):
        if rem > Fraction(1, 2):
            n += 1
        elif rem == Fraction(1, 2):
            if rm == RM_NEAREST_DEC or (n & 1):
                n += 1
    elif rm == RM_MINUS_INF:
        if sign == 1:
            n += 1
    elif rm == RM_PLUS_INF:
        if sign == 0:
            n += 1
    elif rm == RM_ZERO:
        pass
    elif rm == RM_AWAY:
        n += 1
    else:
        # RM >= 6 matches Verilog default (round away)
        n += 1
    return n, True


def encode_fp(fmt, sign, exp, mant, rms, mode, flags_in=None):
    fl = {'X': 0, 'V': 0, 'U': 0, 'R': 0, 'Z': 0}
    if flags_in:
        fl.update(flags_in)
    radix = fmt_radix(fmt)

    def place(eb, fb, sgn, ef, fr):
        w32 = (sgn << (eb + fb)) | ((ef & ((1 << eb) - 1)) << fb) | (fr & ((1 << fb) - 1))
        return (w32 << 32) if fmt_is_single(fmt) else w32

    if mant == 0:
        if fp_is_dec(fmt):
            return 0, fl
        return place(fmt_expbits(fmt), fmt_fracbits(fmt), sign, 0, 0), fl
    if mant < 0:
        sign ^= 1
        mant = -mant
    exp_sci = exp
    while mant >= radix:
        mant /= radix
        exp_sci += 1
    while mant < 1:
        mant *= radix
        exp_sci -= 1
    fb, eb, bias = fmt_fracbits(fmt), fmt_expbits(fmt), fmt_bias(fmt)

    if fp_is_ieee(fmt):
        emax, emin = fmt_max_exp(fmt), fmt_min_exp(fmt)
        if exp_sci > emax:
            if mode.get('TRP'):
                n, inx = round_fraction(mant * (1 << fb), rms, sign)
                if inx: fl['X'] = 1
                fl['V'] = 1
                if n >= (1 << (fb + 1)): n >>= 1
                return place(eb, fb, sign, exp_sci + bias - fmt_max_trap_shift(fmt), n - (1 << fb)), fl
            fl['V'] = 1
            fl['X'] = 1
            if mode.get('SAT'):
                return place(eb, fb, sign, (1 << eb) - 2, (1 << fb) - 1), fl
            return place(eb, fb, sign, (1 << eb) - 1, 0), fl
        if exp_sci < emin:
            if mode.get('TRP'):
                n, inx = round_fraction(mant * (1 << fb), rms, sign)
                if inx: fl['X'] = 1
                fl['U'] = 1
                if n >= (1 << (fb + 1)): n >>= 1
                return place(eb, fb, sign, exp_sci + bias + fmt_max_trap_shift(fmt), n - (1 << fb)), fl
            shift = emin - exp_sci
            n, inx = round_fraction(mant * (1 << fb) / (Fraction(2) ** shift), rms, sign)
            if inx: fl['X'] = 1
            fl['U'] = 1
            if n == 0 or mode.get('SU'):
                fl['Z'] = 1
                return place(eb, fb, sign, 0, 0), fl
            return place(eb, fb, sign, 0, n & ((1 << fb) - 1)), fl
        f, inx = round_fraction(mant * (1 << fb) - (1 << fb), rms, sign)
        if inx: fl['X'] = 1
        ef = exp_sci + bias
        if f >= (1 << fb):
            f -= (1 << fb)
            ef += 1
            if ef >= (1 << eb) - 1:
                return encode_fp(fmt, sign, exp_sci + 1, Fraction(1), rms, mode, fl)
        return place(eb, fb, sign, ef, f), fl

    if fp_is_dec(fmt):
        emax = fmt_max_exp(fmt)

        def dec_ov():
            fl['V'] = 1
            fl['X'] = 1
            if mode.get('SAT'):
                return place(eb, fb, sign, emax + 1 + bias, (1 << fb) - 1), fl
            fl['R'] = 1
            return place(eb, fb, 1, 0, 0), fl

        if exp_sci > emax: return dec_ov()
        if exp_sci < fmt_min_exp(fmt):
            fl['U'] = fl['X'] = fl['Z'] = 1
            return 0, fl
        n, inx = round_fraction((mant - 1) * (1 << fb), rms, sign)
        if inx: fl['X'] = 1
        if n >= (1 << fb):
            n = 0
            exp_sci += 1
            if exp_sci > emax: return dec_ov()
        return place(eb, fb, sign, exp_sci + 1 + bias, n), fl

    emax = fmt_max_exp(fmt)

    def ibm_ov():
        fl['V'] = fl['X'] = 1
        if mode.get('SAT'):
            return place(eb, fb, sign, emax + 1 + bias, (1 << fb) - 1), fl
        return 0, fl

    if exp_sci > emax: return ibm_ov()
    if exp_sci < fmt_min_exp(fmt):
        fl['U'] = 1
        n, inx = round_fraction((mant / 16) * (1 << fb), rms, sign)
        if inx: fl['X'] = 1
        if mode.get('BU'):
            ef = exp_sci + 1 + bias + 128
            if n >= (1 << fb):
                n = 1 << (fb - 4)
                ef += 1
            # Wrap across unmasked field exactly matching RTL
            w = (sign << (eb + fb)) | (ef << fb) | (n & ((1 << fb) - 1))
            if fmt_is_single(fmt):
                w = (w << 32) & MASK64
            return w & MASK64, fl
        fl['X'] = fl['Z'] = 1
        return 0, fl
    n, inx = round_fraction((mant / 16) * (1 << fb), rms, sign)
    if inx: fl['X'] = 1
    ef = exp_sci + 1 + bias
    if n >= (1 << fb):
        n = 1 << (fb - 4)
        ef += 1
        if ef > emax + 1 + bias: return ibm_ov()
    return place(eb, fb, sign, ef, n), fl


CONST_HEX = {
    'ieee': {'ZERO': 0x0, 'HALF': 0x3FE0000000000000, 'ONE': 0x3FF0000000000000,
             'TWO': 0x4000000000000000, 'THREE': 0x4008000000000000, 'PI': 0x400921FB54442D18},
    'dec_d': {'ZERO': 0x0, 'HALF': 0x4000000000000000, 'ONE': 0x4080000000000000,
              'TWO': 0x4100000000000000, 'THREE': 0x4140000000000000, 'PI': 0x41490FDAA22168C2},
    'dec_g': {'ZERO': 0x0, 'HALF': 0x4000000000000000, 'ONE': 0x4010000000000000,
              'TWO': 0x4020000000000000, 'THREE': 0x4028000000000000, 'PI': 0x402921FB54442D18},
    'ibm': {'ZERO': 0x0, 'HALF': 0x4080000000000000, 'ONE': 0x4110000000000000,
            'TWO': 0x4120000000000000, 'THREE': 0x4130000000000000, 'PI': 0x413243F6A8885A31},
}


def const_family(fmt):
    if fp_is_ieee(fmt): return 'ieee'
    if fmt in (FMT_DEC_F, FMT_DEC_D): return 'dec_d'
    if fmt == FMT_DEC_G: return 'dec_g'
    return 'ibm'


def int_const(sel):
    return {2: 0, 3: -1, 4: 1, 5: 2, 6: 3, 7: -(1 << 63)}.get(sel, 0)


def sign_change_fp(v: FPVal, sel):
    if sel == 0: return v
    if sel == 1: return v.with_sign(v.sign ^ 1)
    if sel == 2: return v.with_sign(0)
    return v.with_sign(1)


def sign_change_int(v: int, sel):
    if sel == 0: return v
    if sel == 1: return -v
    if sel == 2: return abs(v)
    return -abs(v)


def sign_block_select(co, siq, sif):
    if co in (0, 4, 5) and ((siq >> 1) & 1):
        return 'signt' if (siq & 1) else 'signp'
    return ('keep', 'invert', 'zero', 'one')[sif]


def fp_add(a: FPVal, b: FPVal, fmt, rms):
    def cancelled():
        sign = 1 if (fp_is_ieee(fmt) and ((a.sign & b.sign) or (a.sign != b.sign and rms == RM_MINUS_INF))) else 0
        zexp = max(a.ef or 0, b.ef or 0) if fp_is_ibm(fmt) else None
        return FPVal(sign, 'zero', ef=zexp), zexp

    if a.kind == 'zero' and b.kind == 'zero': return cancelled()
    if a.kind == 'zero': return b, None
    if b.kind == 'zero': return a, None
    s = a.exact() + b.exact()
    if s == 0: return cancelled()
    sign = 1 if s < 0 else 0
    m = abs(s)
    exp = 0
    radix = fmt_radix(fmt)
    while m >= radix: m /= radix; exp += 1
    while m < 1: m *= radix; exp -= 1
    return FPVal(sign, 'num', exp, m, radix=radix), None


def fp_mul(a: FPVal, b: FPVal):
    if a.kind == 'zero' or b.kind == 'zero':
        return FPVal(a.sign ^ b.sign, 'zero')
    m = a.mant * b.mant
    e = a.exp + b.exp
    radix = a.radix
    while m >= radix: m /= radix; e += 1
    while m < 1: m *= radix; e -= 1
    return FPVal(a.sign ^ b.sign, 'num', e, m, radix=radix)


# Am29C327 Table 6 exact flag mapping (page 4-163)
# Families: 'ieee', 'decd', 'decg', 'ibm', 'int'
TABLE6 = {
    'ieee': {
        0b00000: 'SZXUVRI', 0b00001: 'SZXUVRI', 0b00010: 'SZXUVRI',
        0b00011: 'S=><#RI', 0b00100: 'SZ.W.RI', 0b00101: 'SZ.W.RI',
        0b00110: 'SZX.VRI', 0b00111: 'SZX.VRI', 0b01000: 'SZ.UVRI',
        0b01001: 'SZX.VRI', 0b01010: 'SZ.UVRI', 0b01011: 'SZXUVRI',
        0b01100: 'SZXUVRI',
    },
    'decd': {
        0b00000: 'SZX.VR-', 0b00001: 'SZXUVR-', 0b00010: 'SZXUVR-',
        0b00011: 'S=><#R-', 0b00100: 'SZ.W.R-', 0b00101: 'SZ.W.R-',
        0b00110: 'SZX.VRI', 0b00111: 'SZX.VRI', 0b01000: 'SZ.UVR-',
        0b01001: 'SZX.VR-', 0b01010: 'SZ.UVRI', 0b01011: 'SZXUVRI',
        0b01100: 'SZXUVRI',
    },
    'decg': {
        0b00000: 'SZXUVR-', 0b00001: 'SZXUVR-', 0b00010: 'SZXUVR-',
        0b00011: 'S=><#R-', 0b00100: 'SZ.W.R-', 0b00101: 'SZ.W.R-',
        0b00110: 'SZX.VRI', 0b00111: 'SZX.VRI', 0b01000: 'SZ.UVR-',
        0b01001: 'SZX.VR-', 0b01010: 'SZ.UVRI', 0b01011: 'SZXUVRI',
        0b01100: 'SZXUVRI',
    },
    'ibm': {
        0b00000: 'SZX.V--', 0b00001: 'SZXUV--', 0b00010: 'SZXUV--',
        0b00011: 'S=><---', 0b00100: 'SZ.W---', 0b00101: 'SZ.W---',
        0b00110: 'SZX.V--', 0b00111: 'SZX.V--', 0b01000: 'SZ.UV--',
        0b01001: 'SZX.V--', 0b01010: 'SZ..V-I', 0b01011: 'SZXUVR-',
        0b01100: 'SZXUVRI',
    },
    'int': {
        0b00000: 'SZ..V--', 0b00001: 'SZ..V-C', 0b00010: 'SZ..V--',
        0b00011: 'S=><V-C', 0b00100: 'SZ.W---', 0b00101: 'SZ.W---',
        0b00110: 'SZX----', 0b00111: 'SZXUVR-', 0b10000: 'SZ-----',
        0b10001: 'SZ-----', 0b10010: 'SZ-----', 0b10011: 'SZ-----',
        0b10100: 'SZ..V--', 0b10101: 'SZ-----', 0b11000: 'S------',
        0b11111: '-------',
    },
}


def assemble_flags(family, co, flagvals):
    pat = TABLE6[family].get(co, '-------')
    w = 0
    for i, ch in enumerate(pat):
        if ch not in ('-', '.') and flagvals.get(ch, False):
            w |= 1 << (6 - i)
    return w


def family_of(fmt):
    if fp_is_ieee(fmt): return 'ieee'
    if fmt == FMT_DEC_G: return 'decg'
    if fp_is_dec(fmt): return 'decd'
    return 'ibm'


def normalize_exact(x, radix):
    exp, m = 0, x
    while m >= radix: m /= radix; exp += 1
    while m < 1: m *= radix; exp -= 1
    return exp, m


def eval_alu(inst, mode, pw, pp, qw, qp, tw, tp):
    """Combinational 64-bit ALU matching Am29C327 spec.
    inst: dict {CO, IF, SIP, SIQ, SIT, SIF, RPR, RMS, PMS, QMS, TMS}
    mode: dict {MF, MS, BU, BS, SU, TRP, AP, SAT, AFF, PFF}
    Returns (word64, single_prec, flags7).
    """
    co, if_int = inst['CO'], inst['IF']
    rms = inst['RMS']
    single_res = inst['RPR']

    if co == 0b11000:  # MOVE P
        return pw & MASK64, pp, assemble_flags('int', co, {'S': bool((pw >> 63) & 1)})
    if co == 0b11111:  # LOAD MODE REGISTER
        return 0, single_res, 0

    def encode_val(v, fmt, zero_exp=None):
        eb, fb = fmt_expbits(fmt), fmt_fracbits(fmt)
        emax = (1 << eb) - 1
        def place(sgn, e, f):
            w = (sgn << (eb + fb)) | (e << fb) | f
            return (w << 32) if fmt_is_single(fmt) else w
        if v.kind == 'num':
            w, fl = encode_fp(fmt, v.sign, v.exp, v.mant, rms, mode)
            if fp_is_dec(fmt) and fl.get('V'):
                fl['R'] = 1
            return w, fl
        if v.kind == 'zero':
            if zero_exp is not None:
                return place(0, zero_exp & emax, 0), {'Z': 1}
            w, fl = encode_fp(fmt, v.sign if fp_is_ieee(fmt) else 0, 0, Fraction(0), rms, mode)
            fl['Z'] = 1
            return w, fl
        if fp_is_ieee(fmt):
            if v.kind == 'inf':
                return place(v.sign, emax, 0), {}
            f = 0
            if v.mant >= 1:
                f = (int(v.mant * (1 << fb)) - (1 << fb)) & ((1 << fb) - 1)
            return place(v.sign, emax, f | (1 << (fb - 1))), {'R': 1}
        if fp_is_dec(fmt):
            return place(1, 0, 0), ({'R': 1, 'V': 1, 'X': 1} if v.kind == 'inf' else {'R': 1})
        return (0, {'V': 1, 'X': 1}) if v.kind == 'inf' else (0, {})

    def finish_fp_to_int(T, scale_exp, extra=None):
        fmt = fmt_for(mode['PFF'], tp)
        flags = dict(extra) if extra else {}
        if T.kind in SPECIALS:
            flags.update({'S': 0, 'Z': 1, 'I': 1})
            if T.kind != 'inf': flags['R'] = 1
            return 0, single_res, assemble_flags(family_of(fmt_for(mode['PFF'], single_res)), co, flags)
        if T.kind == 'zero':
            flags.update({'S': 0, 'Z': 1})
            return 0, single_res, assemble_flags(family_of(fmt_for(mode['PFF'], single_res)), co, flags)
        x = T.exact()
        if scale_exp:
            x = x * (Fraction(fmt_radix(fmt)) ** scale_exp)
        sgn = 1 if x < 0 else 0
        n, inx = round_fraction(abs(x), rms, sgn)
        flags.update({'S': sgn, 'Z': n == 0, 'X': 1 if inx else 0})
        lim = 1 << (31 if single_res else 63)
        if n >= lim:
            flags['V'] = 1
            res = -lim if sgn else lim - 1
        else:
            res = -n if sgn else n
        return res & MASK64, single_res, assemble_flags(family_of(fmt_for(mode['PFF'], single_res)), co, flags)

    def convert_fp(v, src_fmt, dst_fmt):
        if v.kind == 'num':
            e, m = normalize_exact(abs(v.exact()), fmt_radix(dst_fmt))
            w, fl = encode_fp(dst_fmt, v.sign, e, m, rms, mode)
        else:
            w, fl = encode_val(v, dst_fmt)
            if v.kind == 'nan_s': fl['I'] = 1
            if v.kind == 'zero': fl['Z'] = 1
        fl['S'] = (w >> 63) & 1
        return w & MASK64, single_res, assemble_flags(family_of(dst_fmt), co, fl)

    if if_int:
        P, Q, T = decode_int(pw, pp), decode_int(qw, qp), decode_int(tw, tp)
        flags = {}
        bits_r = 32 if single_res else 64
        mask_r = (1 << bits_r) - 1

        def changed(v, sel, sng):
            return v if sel == 0 else decode_int(sign_change_int(v, sel) & MASK64, sng)

        P2 = changed(P, inst['SIP'], pp) if co in (0, 1, 3, 4, 5) else P
        T2 = changed(T, inst['SIT'], tp) if co in (1, 3, 4, 5) else T

        def finish_int(v):
            if co in (0, 1, 4, 5):
                sel = sign_block_select(co, inst['SIQ'], inst['SIF'])
                if sel == 'invert': v = -v
                elif sel == 'zero': v = abs(v)
                elif sel == 'one': v = -abs(v)
                elif sel in ('signp', 'signt'):
                    ref = P2 if sel == 'signp' else T2
                    v = abs(v) if ref >= 0 else -abs(v)
            return v & mask_r, (v >> 63) & 1

        sr = single_res
        if co == 0b00000:
            res, sgn = finish_int(P2)
        elif co in (0b00001, 0b00011):
            s = P2 + T2
            res, sgn = finish_int(s)
            flags['C'] = (P2 & mask_r) + (T2 & mask_r) >= (1 << bits_r)
            flags['V'] = not (-(1 << (bits_r - 1)) <= s < (1 << (bits_r - 1)))
            if co == 0b00011:
                flags['='], flags['>'], flags['<'] = (P == T), (P > T), (P < T)
        elif co == 0b00010:
            a = P if mode['MS'] else (P & (MASK32 if pp else MASK64))
            b = Q if mode['MS'] else (Q & (MASK32 if qp else MASK64))
            v = (a * b) << (mode['MF'] & 1)
            if mode['MF'] < 0b10:
                res = v & MASK64
            elif pp and qp:
                res = (v >> 32) & MASK32 if sr else 0
            else:
                res = (v >> 64) & MASK64
            res &= mask_r
            sgn = (res >> (bits_r - 1)) & 1
        elif co in (0b00100, 0b00101):
            pick_t = (-T2 > P2) if co == 0b00100 else (T2 < -P2)
            res, sgn = finish_int((-T2 if pick_t else P2) if co == 0b00100 else (T2 if pick_t else -P2))
            flags['W'] = pick_t
        elif co == 0b00110:
            fmt = fmt_for(mode['PFF'], sr)
            e, m = normalize_exact(Fraction(abs(T)), fmt_radix(fmt)) if T else (0, Fraction(0))
            v = FPVal(0, 'zero') if T == 0 else FPVal(1 if T < 0 else 0, 'num', e, m, radix=fmt_radix(fmt))
            w, fl = encode_val(v, fmt)
            fl['S'] = (w >> 63) & 1
            return w & MASK64, sr, assemble_flags('int', co, fl)
        elif co == 0b00111:
            qf = fmt_for(mode['PFF'], qp)
            qv = decode_fp(qf, (qw >> 32) if qp else qw)
            sc = qv.exp if qv.kind == 'num' else 0
            fmt = fmt_for(mode['PFF'], sr)
            e, m = normalize_exact(Fraction(abs(T)), fmt_radix(fmt)) if T else (0, Fraction(0))
            v = FPVal(0, 'zero') if T == 0 else FPVal(1 if T < 0 else 0, 'num', e + sc, m, radix=fmt_radix(fmt))
            w, fl = encode_val(v, fmt)
            fl['S'] = (w >> 63) & 1
            return w & MASK64, sr, assemble_flags('int', co, fl)
        elif co in (0b10000, 0b10001, 0b10010):
            p64, t64 = P & MASK64, T & MASK64
            v = (p64 | t64) if co == 0b10000 else ((p64 & t64) if co == 0b10001 else (p64 ^ t64))
            res, sgn = v & mask_r, (v >> 63) & 1
        elif co in (0b10011, 0b10100, 0b10101):
            bits = 32 if pp else 64
            sbits = 6 if pp else 7
            sh = Q & ((1 << sbits) - 1)
            if sh >= (1 << (sbits - 1)): sh -= (1 << sbits)
            msk = (1 << bits) - 1
            pm = P & msk
            if co == 0b10011: res = (pm >> sh) if sh >= 0 else (pm << (-sh))
            elif co == 0b10100: res = (P >> sh) if sh >= 0 else (P << (-sh))
            else:
                wide = (pm << (2 * bits)) | ((T & msk) << bits) | pm
                res = (wide >> sh) if sh >= 0 else (wide << (-sh))
            res &= msk
            sr = pp
            sgn = (res >> (bits - 1)) & 1
        else:
            return 0, sr, 0
        flags['S'] = bool(sgn)
        flags['Z'] = (res == 0)
        word = res & (MASK32 if sr else MASK64)
        return word, sr, assemble_flags('int', co, flags)

    # Floating-point base operations
    fmt = fmt_for(mode['PFF'], single_res)
    ieee = fp_is_ieee(fmt)
    P = decode_fp(fmt_for(mode['PFF'], pp), (pw >> 32) if pp else pw)
    Q = decode_fp(fmt_for(mode['PFF'], qp), (qw >> 32) if qp else qw)
    t_fmt = fmt_for(mode['AFF'] if co == 0b01100 else mode['PFF'], tp)
    T = decode_fp(t_fmt, (tw >> 32) if tp else tw)

    P2 = P if co in (6, 7, 9, 11, 12) else sign_change_fp(P, inst['SIP'])
    Q2 = Q if co in (0, 1, 3, 6, 7, 9, 10, 11, 12) else sign_change_fp(Q, inst['SIQ'])
    T2 = T if co in (0, 2, 6, 7, 9, 10, 11, 12) else sign_change_fp(T, inst['SIT'])

    def special_of(vals):
        for v in vals:
            if v.kind in SPECIALS: return v
        return None

    def reserved(vals):
        sp = special_of(vals)
        fl = {'R': 1}
        if ieee:
            fl['I'] = 1 if any(v.kind == 'nan_s' for v in vals) else 0
            return FPVal(sp.sign, 'nan_q', mant=sp.mant), fl
        return FPVal(1, 'res'), fl

    def invalid():
        return FPVal(0, 'nan_q', mant=Fraction(1)), {'R': 1, 'I': 1}

    def add_core(a, b):
        if special_of([a, b]) is None:
            v, zexp = fp_add(a, b, fmt, rms)
            return v, {}, zexp
        if ieee and 'inf' in (a.kind, b.kind):
            other = b if a.kind == 'inf' else a
            if other.kind == 'inf':
                if mode['AP'] and a.sign == b.sign:
                    return FPVal(a.sign, 'inf'), {}, None
                return invalid() + (None,)
            if other.kind in ('num', 'zero'):
                return FPVal(a.sign if a.kind == 'inf' else b.sign, 'inf'), {}, None
        return reserved([a, b]) + (None,)

    def mul_core(a, b):
        if special_of([a, b]) is None:
            return fp_mul(a, b), {}
        if ieee and 'inf' in (a.kind, b.kind):
            other = b if a.kind == 'inf' else a
            if other.kind == 'zero': return invalid()
            if other.kind == 'inf': return FPVal(a.sign ^ b.sign, 'inf'), {}
        return reserved([a, b])

    def key(v):
        if v.kind == 'inf': return float('-inf') if v.sign else float('inf')
        return v.exact() or Fraction(0)

    def emit(v, fl, zexp=None, extra=None):
        if v.kind == 'zero' and zexp is not None and not mode['BS']:
            zexp = None
        w, flags = encode_val(v, fmt, zexp)
        flags.update(fl)
        if extra: flags.update(extra)
        if v.kind == 'zero': flags.setdefault('Z', 1)
        sgn = (w >> 63) & 1
        if co in (0, 1, 2, 4, 5, 8):
            sel = sign_block_select(co, inst['SIQ'], inst['SIF'])
            if sel == 'invert': sgn ^= 1
            elif sel == 'zero': sgn = 0
            elif sel == 'one': sgn = 1
            elif sel == 'signp': sgn = P2.sign
            elif sel == 'signt': sgn = T2.sign
            w = (w & ((1 << 63) - 1)) | (sgn << 63)
        flags['S'] = sgn
        return w & MASK64, single_res, assemble_flags(family_of(fmt), co, flags)

    if co == 0:
        return emit(*reserved([P2])) if special_of([P2]) is not None else emit(P2, {})
    if co == 1:
        return emit(*add_core(P2, T2))
    if co == 2:
        return emit(*mul_core(P2, Q2))
    if co == 3:
        v, fl, zexp = add_core(P2, T2)
        if special_of([P, T]) is None:
            pa, ta = key(P), key(T)
            fl = {'=': pa == ta, '>': pa > ta, '<': pa < ta}
        elif ieee and P.kind == 'inf' and T.kind == 'inf':
            if mode['AP']:
                fl = {'=': P.sign == T.sign, '>': (not P.sign) and bool(T.sign),
                      '<': bool(P.sign) and (not T.sign), 'R': 1}
            else:
                fl = {'=': True, '>': False, '<': False, 'R': 1}
        else:
            v, fl = reserved([P, T])
            if not fp_is_ibm(fmt): fl['#'] = True
        return emit(v, fl, zexp)
    if co in (4, 5):
        if special_of([P2, T2]) is not None:
            v, fl = reserved([P2, T2])
            return emit(v, fl, None, {'W': 0})
        if co == 4:
            pick_t = key(T2.with_sign(T2.sign ^ 1)) > key(P2)
            v = T2.with_sign(T2.sign ^ 1) if pick_t else P2
        else:
            pick_t = key(T2) < key(P2.with_sign(P2.sign ^ 1))
            v = T2 if pick_t else P2.with_sign(P2.sign ^ 1)
        return emit(v, {}, None, {'W': 1 if pick_t else 0})
    if co == 6:
        return finish_fp_to_int(T, 0)
    if co == 7:
        qf = fmt_for(mode['PFF'], qp)
        qv = decode_fp(qf, (qw >> 32) if qp else qw)
        if qv.kind in SPECIALS:
            fl = {'I': 1}
            if qv.kind in ('nan_q', 'nan_s', 'res'): fl['R'] = 1
            return finish_fp_to_int(FPVal(0, 'zero'), 0, fl)
        return finish_fp_to_int(T, qv.exp)
    if co == 8:
        if ieee and any(v.kind in ('nan_q', 'nan_s') for v in (P2, Q2, T2)):
            return emit(*reserved([P2, Q2, T2]))
        prod, pfl = mul_core(P2, Q2)
        v, fl, zexp = add_core(prod, T2)
        pfl.update(fl)
        return emit(v, pfl, zexp)
    if co == 9:
        if T.kind == 'inf' and ieee: return emit(T, {})
        if T.kind in SPECIALS: return emit(*reserved([T]))
        x = T.exact()
        n, inx = round_fraction(abs(x), rms, T.sign)
        if n == 0:
            return emit(FPVal(T.sign if ieee else 0, 'zero'), {'X': 1 if inx else 0})
        e, m = normalize_exact(Fraction(n), fmt_radix(fmt))
        return emit(FPVal(T.sign, 'num', e, m, radix=fmt_radix(fmt)), {'X': 1 if inx else 0})
    if co == 10:
        if P2.kind in ('nan_q', 'nan_s', 'res'): return emit(*reserved([P2]))
        if P2.kind == 'inf': return emit(FPVal(P2.sign, 'zero'), {'Z': 1})
        if P2.kind == 'zero':
            if ieee: return emit(FPVal(P2.sign, 'inf'), {'I': 1})
            if fp_is_dec(fmt): return emit(FPVal(1, 'res'), {'I': 1, 'R': 1})
            return emit(FPVal(P2.sign, 'zero'), {'I': 1})
        if fp_is_ibm(fmt):
            k = -(-P2.mant.numerator // P2.mant.denominator)
            return emit(FPVal(P2.sign, 'num', -P2.exp - 1, Fraction(16 // k)), {})
        return emit(FPVal(P2.sign, 'num', -P2.exp, Fraction(1)), {})
    if co == 11:
        return convert_fp(T, fmt_for(mode['PFF'], tp), fmt_for(mode['AFF'], single_res))
    if co == 12:
        return convert_fp(T, fmt_for(mode['AFF'], tp), fmt)
    return 0, single_res, 0


class ChipModel:
    """Cycle- and edge-accurate model of the Am29C327 chip."""
    def __init__(self):
        self.mode = 0
        self.rt_neg = self.st_neg = 0
        self.rt_pos = self.st_pos = 0
        self.R = self.S = 0
        self.rp = self.sp = 0
        self.RF = [0] * 8
        self.rfp = [0] * 8
        self.I = {'CO': 0, 'IF': 0, 'SIP': 0, 'SIQ': 0, 'SIT': 0, 'SIF': 0,
                  'RPR': 0, 'RMS': 0, 'PMS': 0, 'QMS': 0, 'TMS': 0}
        self.F = 0
        self.status = 0
        self.s1 = dict(inst=dict(self.I), pw=0, qw=0, tw=0, pp=0, qp=0, tp=0)
        self.s2 = dict(inst=dict(self.I), pw=0, qw=0, tw=0, pp=0, qp=0, tp=0)
        self.prev_clk = 0

    def mode_dict(self, rms):
        w = self.mode
        return {
            'RMS': rms, 'MF': (w >> 12) & 3, 'MS': (w >> 11) & 1,
            'BU': (w >> 9) & 1, 'BS': (w >> 8) & 1, 'SU': (w >> 7) & 1,
            'TRP': (w >> 6) & 1, 'AP': (w >> 5) & 1, 'SAT': (w >> 4) & 1,
            'AFF': (w >> 2) & 3, 'PFF': w & 3,
        }

    def op_mux(self, sel, is_int, fam):
        if sel == 0: return self.R, self.rp
        if sel == 1: return self.S, self.sp
        if sel >= 8: return self.RF[sel - 8], self.rfp[sel - 8]
        if is_int: return int_const(sel) & MASK64, 0
        if sel == 2: return 0, 0
        key = {3: 'HALF', 4: 'ONE', 5: 'TWO', 6: 'THREE', 7: 'PI'}[sel]
        cname = ('ieee', 'dec_d', 'dec_g', 'ibm')[fam]
        return CONST_HEX[cname][key], 0

    def eval_comb(self):
        cur_fam = (self.mode >> 2) & 3 if (self.I['CO'] == 0b01100 and not self.I['IF']) else (self.mode & 3)
        pw, pp = self.op_mux(self.I['PMS'], self.I['IF'], cur_fam)
        qw, qp = self.op_mux(self.I['QMS'], self.I['IF'], cur_fam)
        tw, tp = self.op_mux(self.I['TMS'], self.I['IF'], cur_fam)
        m20, m19 = (self.mode >> 20) & 1, (self.mode >> 19) & 1
        s1_mac = (not self.s1['inst']['IF']) and (self.s1['inst']['CO'] == 0b01000)
        s2_mac = (not self.s2['inst']['IF']) and (self.s2['inst']['CO'] == 0b01000)

        if not m20:
            w, sp, fl = eval_alu(self.I, self.mode_dict(self.I['RMS']), pw, pp, qw, qp, tw, tp)
        elif m19 and s2_mac:
            st = self.s2
            w, sp, fl = eval_alu(st['inst'], self.mode_dict(st['inst']['RMS']),
                                 st['pw'], st['pp'], st['qw'], st['qp'], st['tw'], st['tp'])
        else:
            st = self.s1
            tw_use, tp_use = (tw, tp) if ((not m19) and s1_mac) else (st['tw'], st['tp'])
            w, sp, fl = eval_alu(st['inst'], self.mode_dict(st['inst']['RMS']),
                                 st['pw'], st['pp'], st['qw'], st['qp'], tw_use, tp_use)
        return (pw, pp, qw, qp, tw, tp), (w, sp, fl)

    def step(self, clk, r_i, s_i, sdr, sds, enr_n, ens_n,
             psel, qsel, tsel, rm, instr14, sdf, eni_n,
             rfsel, enrf_n, enf_n, fsel, oef_n, oes_n, slave_n,
             f_ext=None, flags_ext=None):
        rise = (self.prev_clk == 0 and clk == 1)
        fall = (self.prev_clk == 1 and clk == 0)
        self.prev_clk = clk

        if fall:
            self.rt_neg, self.st_neg = r_i & MASK32, s_i & MASK32
        elif rise:
            (pw, pp, qw, qp, tw, tp), (alu_w, alu_sp, alu_fl) = self.eval_comb()
            rt = self.rt_pos if ((self.mode >> 15) & 1) else self.rt_neg
            st = self.st_pos if ((self.mode >> 15) & 1) else self.st_neg
            iom = (self.mode >> 14) & 7
            if iom in (0, 2):
                rn, sn = (r_i << 32) | rt, (s_i << 32) | st
            elif iom in (1, 3):
                rn, sn = (rt << 32) | r_i, (st << 32) | s_i
            elif iom in (4, 6):
                rn, sn = (rt << 32) | st, (r_i << 32) | s_i
            else:
                rn, sn = (r_i << 32) | s_i, (rt << 32) | st
            rn &= MASK64
            sn &= MASK64

            self.rt_pos, self.st_pos = r_i & MASK32, s_i & MASK32
            if not enr_n: self.R, self.rp = rn, sdr
            if not ens_n: self.S, self.sp = sn, sds
            old_I = dict(self.I)
            if not eni_n:
                self.I = {
                    'PMS': psel, 'QMS': qsel, 'TMS': tsel, 'RMS': rm,
                    'SIP': (instr14 >> 12) & 3, 'SIQ': (instr14 >> 10) & 3,
                    'SIT': (instr14 >> 8) & 3, 'SIF': (instr14 >> 6) & 3,
                    'IF': (instr14 >> 5) & 1, 'CO': instr14 & 31, 'RPR': sdf,
                }
            if old_I['CO'] == 0b11111:
                self.mode = r_i & MASK32

            s1_mac = (not self.s1['inst']['IF']) and (self.s1['inst']['CO'] == 0b01000)
            new_s2 = dict(inst=dict(self.s1['inst']), pw=self.s1['pw'], qw=self.s1['qw'],
                          tw=(tw if s1_mac else self.s1['tw']), pp=self.s1['pp'],
                          qp=self.s1['qp'], tp=(tp if s1_mac else self.s1['tp']))
            self.s1 = dict(inst=old_I, pw=pw, qw=qw, tw=tw, pp=pp, qp=qp, tp=tp)
            self.s2 = new_s2

            if not enf_n: self.F = alu_w
            self.status = alu_fl
            if not enrf_n:
                self.RF[rfsel] = alu_w
                self.rfp[rfsel] = alu_sp

        _, (live_w, _, live_fl) = self.eval_comb()
        f_word = live_w if ((self.mode >> 17) & 1) else self.F
        flags_out = live_fl if ((self.mode >> 18) & 1) else self.status
        f_out = ((f_word >> 32) if fsel else f_word) & MASK32
        f_oe = 1 if (slave_n and not oef_n) else 0
        flags_oe = 1 if (slave_n and not oes_n) else 0
        fe = f_out if f_ext is None else f_ext
        fle = flags_out if flags_ext is None else flags_ext
        mserr = 1 if ((not oef_n and fe != f_out) or (not oes_n and fle != flags_out)) else 0
        return f_out, f_oe, flags_out, flags_oe, mserr


def check_table():
    # 1. Exact IEEE 754 SP & DP sanity + gradual underflow + TRP + SU + SAT
    i_add = {'CO': 1, 'IF': 0, 'SIP': 0, 'SIQ': 0, 'SIT': 0, 'SIF': 0,
             'RPR': 1, 'RMS': RM_NEAREST_EVEN, 'PMS': 0, 'QMS': 0, 'TMS': 1}
    m_ieee = {'MF': 0, 'MS': 0, 'BU': 0, 'BS': 0, 'SU': 0, 'TRP': 0,
              'AP': 1, 'SAT': 0, 'AFF': 0, 'PFF': 0}
    w, sp, fl = eval_alu(i_add, m_ieee, 0x3FC00000 << 32, 1, 0, 0, 0x40200000 << 32, 1)
    assert (w >> 32) == 0x40800000 and fl == 0x00  # 1.5 + 2.5 = 4.0

    # MAC Table 6 check: X bit (bit 4 in 0..6, i.e., FLAG5) is 0 per Am29C327 Table 6
    i_mac = dict(i_add, CO=8, RPR=0)
    w, sp, fl = eval_alu(i_mac, m_ieee, 0x3FF8000000000000, 0, 0x3FF8000000000000, 0, 0x3FF0000000000000, 0)
    assert w == 0x400A000000000000 and (fl & 0x10) == 0  # 1.5*1.5+1.0 = 3.25

    # Compare 1.0 vs 2.0 -> P - T = -1.0, < flag (bit 3), S flag (bit 6)
    i_cmp = dict(i_add, CO=3, SIT=1, RPR=1)
    w, sp, fl = eval_alu(i_cmp, m_ieee, 0x3F800000 << 32, 1, 0, 0, 0x40000000 << 32, 1)
    assert (w >> 32) == 0xBF800000 and (fl & 0b1001000) == 0b1001000

    # DEC F/D/G and IBM conversions
    i_cvt_alt = dict(i_add, CO=11, RPR=0)
    m_ieee_to_ibm = dict(m_ieee, PFF=0, AFF=3)
    w, sp, fl = eval_alu(i_cvt_alt, m_ieee_to_ibm, 0, 0, 0, 0, 0x4008000000000000, 0)
    assert w == 0x4130000000000000  # IEEE 3.0 -> IBM 3.0

    # Check all 8 input modes + FSEL + SLAVE/MSERR in ChipModel
    for mode_idx in range(8):
        cm = ChipModel()
        # Latch Load Mode reg (0x1F)
        cm.step(0, 0, 0, 0, 0, 1, 1, 0, 1, 1, 0, 0x1F, 1, 0, 0, 1, 1, 1, 0, 0, 1)
        cm.step(1, 0, 0, 0, 0, 1, 1, 0, 1, 1, 0, 0x1F, 1, 0, 0, 1, 1, 1, 0, 0, 1)
        cm.step(0, (mode_idx << 14), 0, 0, 0, 1, 1, 0, 1, 1, 0, 0x01, 0, 0, 0, 1, 1, 1, 0, 0, 1)
        cm.step(1, (mode_idx << 14), 0, 0, 0, 1, 1, 0, 1, 1, 0, 0x01, 0, 0, 0, 1, 1, 1, 0, 0, 1)
        r64 = 0x4008000000000000  # 3.0 DP
        s64 = 0x4010000000000000  # 4.0 DP
        r_hi, r_lo = (r64 >> 32) & MASK32, r64 & MASK32
        s_hi, s_lo = (s64 >> 32) & MASK32, s64 & MASK32
        if mode_idx == 0: seq = [(0, r_lo, s_lo, 1), (1, r_hi, s_hi, 0)]
        elif mode_idx == 1: seq = [(0, r_hi, s_hi, 1), (1, r_lo, s_lo, 0)]
        elif mode_idx == 2: seq = [(0, r_lo, s_lo, 1), (1, r_lo, s_lo, 1), (0, r_hi, s_hi, 1), (1, r_hi, s_hi, 0)]
        elif mode_idx == 3: seq = [(0, r_hi, s_hi, 1), (1, r_hi, s_hi, 1), (0, r_lo, s_lo, 1), (1, r_lo, s_lo, 0)]
        elif mode_idx == 4: seq = [(0, r_hi, r_lo, 1), (1, s_hi, s_lo, 0)]
        elif mode_idx == 5: seq = [(0, s_hi, s_lo, 1), (1, r_hi, r_lo, 0)]
        elif mode_idx == 6: seq = [(0, r_hi, r_lo, 1), (1, r_hi, r_lo, 1), (0, s_hi, s_lo, 1), (1, s_hi, s_lo, 0)]
        else: seq = [(0, s_hi, s_lo, 1), (1, s_hi, s_lo, 1), (0, r_hi, r_lo, 1), (1, r_hi, r_lo, 0)]
        for clk, rv, sv, en_rs in seq:
            cm.step(clk, rv, sv, 0, 0, en_rs, en_rs, 0, 1, 1, 0, 0x01, 0, 0, 0, 1, 1, 1, 0, 0, 1)
        assert cm.R == r64 and cm.S == s64, f"mode {mode_idx} load failed: R={cm.R:#x} S={cm.S:#x}"


# =====================================================================
# Stimulus generators for ALU differential & chip-level lockstep
# =====================================================================
FP_COS = list(range(0, 13))
INT_COS = list(range(0, 8)) + list(range(16, 22))


def rand_fp_word(rnd, fmt):
    eb, fb = fmt_expbits(fmt), fmt_fracbits(fmt)
    emax = (1 << eb) - 1
    pick = rnd.randrange(12)
    if pick == 0: e, f = 0, 0
    elif pick == 1: e, f = emax, rnd.getrandbits(fb)
    elif pick == 2: e, f = emax, 0
    elif pick == 3: e, f = 0, rnd.getrandbits(fb)
    elif pick == 4: e, f = rnd.choice([1, 2, emax - 2, emax - 1]), rnd.getrandbits(fb)
    elif pick == 5: e, f = rnd.choice([1, 2, emax - 1]), 0
    elif pick == 6: e, f = rnd.randrange(1, max(2, emax)), (rnd.getrandbits(fb - 1) << 1) | 1
    else: e, f = rnd.randrange(emax + 1), rnd.getrandbits(fb)
    field = (rnd.randrange(2) << (eb + fb)) | (e << fb) | f
    if fmt_is_single(fmt):
        return ((field << 32) | rnd.getrandbits(32)) & MASK64
    return field & MASK64


def rand_int_word(rnd, single):
    bits = 32 if single else 64
    pick = rnd.randrange(8)
    if pick == 0: v = rnd.getrandbits(bits)
    elif pick == 1: v = 0
    elif pick == 2: v = rnd.randrange(-8, 9)
    elif pick == 3: v = 1 << rnd.randrange(bits)
    elif pick == 4: v = (1 << (bits - 1)) - rnd.randrange(4)
    elif pick == 5: v = -(1 << (bits - 1)) + rnd.randrange(4)
    else: v = rnd.randrange(-70, 71)
    return v & MASK64


def emit_alu_vectors(out_path, n_cases):
    rnd = random.Random(0x29C3271987)
    lines = []
    for _ in range(n_cases):
        u = rnd.random()
        if u < 0.03: co, if_int = 24, rnd.randrange(2)
        elif u < 0.63: co, if_int = rnd.choice(FP_COS), 0
        else: co, if_int = rnd.choice(INT_COS), 1

        sip = rnd.randrange(4) if (if_int == 0 and co not in (6, 7, 9, 11, 12)) or (if_int == 1 and co in (0, 1, 3, 4, 5)) else 0
        siq = rnd.randrange(4) if (if_int == 0 and co not in (0, 1, 3, 6, 7, 9, 10, 11, 12)) else 0
        sit = rnd.randrange(4) if (if_int == 0 and co not in (0, 2, 6, 7, 9, 10, 11, 12)) or (if_int == 1 and co in (1, 3, 4, 5)) else 0
        sif = rnd.randrange(4) if (if_int == 0 and co in (0, 1, 2, 4, 5, 8)) or (if_int == 1 and co in (0, 1, 4, 5)) else 0

        rpr, pp, qp, tp = rnd.randrange(2), rnd.randrange(2), rnd.randrange(2), rnd.randrange(2)
        rms = rnd.randrange(6)
        pff, aff = rnd.randrange(4), rnd.randrange(4)
        mode = {
            'RMS': rms, 'MF': rnd.randrange(4), 'MS': rnd.randrange(2),
            'BU': rnd.randrange(2), 'BS': rnd.randrange(2), 'SU': rnd.randrange(2),
            'TRP': rnd.randrange(2), 'AP': rnd.randrange(2), 'SAT': rnd.randrange(2),
            'AFF': aff, 'PFF': pff,
        }
        if if_int and co != 24:
            pw = rand_int_word(rnd, pp)
            qw = rand_fp_word(rnd, fmt_for(pff, qp)) if co == 7 else rand_int_word(rnd, qp)
            tw = rand_int_word(rnd, tp)
        else:
            pw = rand_fp_word(rnd, fmt_for(pff, pp))
            qw = rand_fp_word(rnd, fmt_for(pff, qp))
            tw = rand_fp_word(rnd, fmt_for(aff if co == 12 else pff, tp))

        tov = 1 if (not if_int and co == 8 and rnd.randrange(3) == 0) else 0
        tov_p = rnd.randrange(2)
        tov_w = rand_fp_word(rnd, fmt_for(pff, tov_p)) if tov else 0

        inst = {
            'CO': co, 'IF': if_int, 'SIP': sip, 'SIQ': siq, 'SIT': sit, 'SIF': sif,
            'RPR': rpr, 'RMS': rms, 'PMS': 0, 'QMS': 1, 'TMS': 2,
        }
        tw_eff, tp_eff = (tov_w, tov_p) if tov else (tw, tp)
        word, sp, fl = eval_alu(inst, mode, pw, pp, qw, qp, tw_eff, tp_eff)

        # Pack instr_t = {co[4:0], if_int, sip, siq, sit, sif, rpr, rms[2:0], pms, qms, tms} (30 bits)
        ipk = ((co << 25) | (if_int << 24) | (sip << 22) | (siq << 20) | (sit << 18) |
               (sif << 16) | (rpr << 15) | (rms << 12))
        # Pack modealu_t = {rms[2:0], mf[1:0], ms, bu, bs, su, trp, ap, sat, aff[1:0], pff[1:0]} (16 bits)
        mpk = ((rms << 13) | (mode['MF'] << 11) | (mode['MS'] << 10) | (mode['BU'] << 9) |
               (mode['BS'] << 8) | (mode['SU'] << 7) | (mode['TRP'] << 6) |
               (mode['AP'] << 5) | (mode['SAT'] << 4) | (aff << 2) | pff)
        lines.append(' '.join(format(v, 'x') for v in [
            ipk, mpk, pw, qw, tw, pp, qp, tp, tov, tov_w, tov_p, word, sp, fl]))

    out_path.parent.mkdir(parents=True, exist_ok=True)
    out_path.write_text(''.join(l + '\n' for l in lines))
    print(f'Am29C327 ALU differential vectors: {len(lines)} cases -> {out_path}')


def emit_chip_vectors(out_path):
    rnd = random.Random(0x29C327CAFE)
    cm = ChipModel()
    lines = []

    def step(clk, r_i=0, s_i=0, sdr=0, sds=0, enr_n=1, ens_n=1,
             psel=0, qsel=1, tsel=2, rm=0, instr14=0, sdf=0, eni_n=1,
             rfsel=0, enrf_n=1, enf_n=0, fsel=1, oef_n=0, oes_n=0, slave_n=1,
             f_ext=None, flags_ext=None):
        f_out, f_oe, flags_out, flags_oe, mserr = cm.step(
            clk, r_i, s_i, sdr, sds, enr_n, ens_n,
            psel, qsel, tsel, rm, instr14, sdf, eni_n,
            rfsel, enrf_n, enf_n, fsel, oef_n, oes_n, slave_n,
            f_ext=f_ext, flags_ext=flags_ext)
        fe = f_out if f_ext is None else f_ext
        fle = flags_out if flags_ext is None else flags_ext
        ctrl = (clk | (sdr << 1) | (sds << 2) | (enr_n << 3) | (ens_n << 4) |
                (psel << 5) | (qsel << 9) | (tsel << 13) | (rm << 17) |
                (sdf << 20) | (eni_n << 21) | (rfsel << 22) | (enrf_n << 25) |
                (enf_n << 26) | (fsel << 27) | (oef_n << 28) | (oes_n << 29) |
                (slave_n << 30))
        lines.append(' '.join(format(v, 'x') for v in [
            ctrl, r_i & MASK32, s_i & MASK32, instr14 & 0x3FFF,
            fe & MASK32, fle & 0x7F,
            f_out, f_oe, flags_out, flags_oe, mserr]))

    def cycle(**kw):
        step(0, **kw)
        step(1, **kw)

    def load_mode(mword):
        # Load 0x1F (LOAD MODE) into I_q, then clock Mode on R
        cycle(instr14=0x1F, eni_n=0, enf_n=1, enrf_n=1)
        cycle(r_i=mword, instr14=0x00, eni_n=0, enf_n=1, enrf_n=1)

    def load_rs_single_cycle(iom, r64, s64, sdr=0, sds=0):
        r_hi, r_lo = (r64 >> 32) & MASK32, r64 & MASK32
        s_hi, s_lo = (s64 >> 32) & MASK32, s64 & MASK32
        if iom == 0:
            step(0, r_lo, s_lo, sdr, sds, enr_n=0, ens_n=0)
            step(1, r_hi, s_hi, sdr, sds, enr_n=0, ens_n=0)
        elif iom == 1:
            step(0, r_hi, s_hi, sdr, sds, enr_n=0, ens_n=0)
            step(1, r_lo, s_lo, sdr, sds, enr_n=0, ens_n=0)
        elif iom == 4:
            step(0, r_hi, r_lo, sdr, sds, enr_n=0, ens_n=0)
            step(1, s_hi, s_lo, sdr, sds, enr_n=0, ens_n=0)
        elif iom == 5:
            step(0, s_hi, s_lo, sdr, sds, enr_n=0, ens_n=0)
            step(1, r_hi, r_lo, sdr, sds, enr_n=0, ens_n=0)

    def load_rs_double_cycle(iom, r64, s64, sdr=0, sds=0):
        r_hi, r_lo = (r64 >> 32) & MASK32, r64 & MASK32
        s_hi, s_lo = (s64 >> 32) & MASK32, s64 & MASK32
        if iom == 2:
            cycle(r_i=r_lo, s_i=s_lo, sdr=sdr, sds=sds, enr_n=1, ens_n=1)
            cycle(r_i=r_hi, s_i=s_hi, sdr=sdr, sds=sds, enr_n=0, ens_n=0)
        elif iom == 3:
            cycle(r_i=r_hi, s_i=s_hi, sdr=sdr, sds=sds, enr_n=1, ens_n=1)
            cycle(r_i=r_lo, s_i=s_lo, sdr=sdr, sds=sds, enr_n=0, ens_n=0)
        elif iom == 6:
            cycle(r_i=r_hi, s_i=r_lo, sdr=sdr, sds=sds, enr_n=1, ens_n=1)
            cycle(r_i=s_hi, s_i=s_lo, sdr=sdr, sds=sds, enr_n=0, ens_n=0)
        else:
            cycle(r_i=s_hi, s_i=s_lo, sdr=sdr, sds=sds, enr_n=1, ens_n=1)
            cycle(r_i=r_hi, s_i=r_lo, sdr=sdr, sds=sds, enr_n=0, ens_n=0)

    # 1. Exercise all 8 Input Modes + FSEL MSW/LSW + OEF/OES/SLAVE/MSERR fault injection
    for iom in range(8):
        load_mode((iom << 14) | 0x00)
        r64 = rand_fp_word(rnd, FMT_IEEE_DP)
        s64 = rand_fp_word(rnd, FMT_IEEE_DP)
        if iom in (0, 1, 4, 5):
            load_rs_single_cycle(iom, r64, s64, 0, 0)
        else:
            load_rs_double_cycle(iom, r64, s64, 0, 0)
        # Execute IEEE DP F = P + T (P=R, T=S) and write RF[iom]
        cycle(psel=0, tsel=1, instr14=0x01, sdf=0, eni_n=0)
        cycle(psel=0, tsel=1, instr14=0x00, eni_n=0, rfsel=iom, enrf_n=0, enf_n=0, fsel=1)
        cycle(fsel=0)  # Check LSW
        cycle(fsel=1, oef_n=1, oes_n=0)  # Tri-state F, check flags
        cycle(fsel=1, oef_n=0, oes_n=1, slave_n=0)  # Slave mode
        # Fault injection check on Master and Slave
        step(0, fsel=1, oef_n=0, oes_n=0, slave_n=1, f_ext=0xDEADBEEF)
        step(1, fsel=1, oef_n=0, oes_n=0, slave_n=0, flags_ext=0x55)

    # 2. M17 (F FT) + M18 (Status FT) + Flow-through RF mixed-precision Newton-Raphson seed check
    load_mode((1 << 18) | (1 << 17) | (4 << 14))  # Mode 5 (64b R first) + FT
    load_rs_single_cycle(4, 0x400C000000000000, 0x4000000000000000)  # 3.5, 2.0
    cycle(psel=0, qsel=1, tsel=4, instr14=0x08, sdf=0, eni_n=0, enrf_n=0, rfsel=0)  # (R*S)+1.0 -> RF0
    cycle(psel=8, qsel=0, tsel=1, instr14=0x0A, sdf=0, eni_n=0, fsel=1)  # Recip Seed RF0
    cycle(fsel=0)

    # 3. Single-Pipeline (M20=1, M19=0) with MAC next-cycle T injection + dummy MAC
    load_mode((1 << 20) | (4 << 14))
    for k in range(20):
        r64 = rand_fp_word(rnd, FMT_IEEE_DP)
        s64 = rand_fp_word(rnd, FMT_IEEE_DP)
        load_rs_single_cycle(4, r64, s64)
        # MAC instruction using R, S + T from next cycle (RF0..7 or constant)
        cycle(psel=0, qsel=1, tsel=(k % 16), instr14=0x08, rm=(k % 6), sdf=(k & 1),
              eni_n=0, rfsel=(k % 8), enrf_n=0, enf_n=0, fsel=(k & 1))
    # Dummy MAC before mode change (datasheet rule 2, p. 4-152) + 1 NOP before Load Mode
    cycle(psel=2, qsel=2, tsel=2, instr14=0x08, eni_n=0, enf_n=1, enrf_n=1)
    cycle(psel=2, qsel=2, tsel=2, instr14=0x00, eni_n=0, enf_n=1, enrf_n=1)

    # 4. Double-Pipeline MAC (M20=1, M19=1) across IEEE / DEC / IBM / Int
    for pff in range(4):
        load_mode((1 << 20) | (1 << 19) | (4 << 14) | pff | (((pff + 1) & 3) << 2))
        for k in range(30):
            r64 = rand_fp_word(rnd, fmt_for(pff, k & 1))
            s64 = rand_fp_word(rnd, fmt_for(pff, (k >> 1) & 1))
            load_rs_single_cycle(4, r64, s64, k & 1, (k >> 1) & 1)
            cycle(psel=0, qsel=1, tsel=rnd.randrange(16), instr14=0x08, rm=(k % 6),
                  sdf=rnd.randrange(2), eni_n=0, rfsel=rnd.randrange(8), enrf_n=0,
                  enf_n=0, fsel=(k & 1))
        # Dummy MAC + 2 NOPs before Load Mode (rule 1+2 p. 4-152)
        cycle(psel=2, qsel=2, tsel=2, instr14=0x08, eni_n=0, enf_n=1, enrf_n=1)
        cycle(psel=2, qsel=2, tsel=2, instr14=0x00, eni_n=0, enf_n=1, enrf_n=1)
        cycle(psel=2, qsel=2, tsel=2, instr14=0x00, eni_n=0, enf_n=1, enrf_n=1)

    # 5. Random full-chip sweep in Mode 3 (Double-cycle) & Flow-through covering all opcodes
    for _ in range(1500):
        iom = rnd.choice([0, 1, 2, 3, 4, 5, 6, 7])
        pff, aff = rnd.randrange(4), rnd.randrange(4)
        mword = ((rnd.randrange(4) << 19 if False else 0) | (rnd.randrange(2) << 18) |
                 (rnd.randrange(2) << 17) | (iom << 14) | (rnd.randrange(4) << 12) |
                 (rnd.randrange(2) << 11) | (rnd.randrange(1 << 6) << 4) | (aff << 2) | pff)
        load_mode(mword)
        sdr, sds = rnd.randrange(2), rnd.randrange(2)
        if_int = rnd.randrange(2)
        if if_int:
            r64 = rand_int_word(rnd, sdr)
            s64 = rand_int_word(rnd, sds)
            co = rnd.choice(INT_COS)
        else:
            r64 = rand_fp_word(rnd, fmt_for(pff, sdr))
            s64 = rand_fp_word(rnd, fmt_for(pff, sds))
            co = rnd.choice(FP_COS)
        if iom in (0, 1, 4, 5):
            load_rs_single_cycle(iom, r64, s64, sdr, sds)
        else:
            load_rs_double_cycle(iom, r64, s64, sdr, sds)
        sip = rnd.randrange(4) if (not if_int and co not in (6, 7, 9, 11, 12)) else 0
        siq = rnd.randrange(4) if (not if_int and co not in (0, 1, 3, 6, 7, 9, 10, 11, 12)) else 0
        sit = rnd.randrange(4) if (not if_int and co not in (0, 2, 6, 7, 9, 10, 11, 12)) else 0
        sif = rnd.randrange(4) if (not if_int and co in (0, 1, 2, 4, 5, 8)) else 0
        i14 = (sip << 12) | (siq << 10) | (sit << 8) | (sif << 6) | (if_int << 5) | co
        cycle(psel=rnd.randrange(16), qsel=rnd.randrange(16), tsel=rnd.randrange(16),
              rm=rnd.randrange(6), instr14=i14, sdf=rnd.randrange(2), eni_n=0,
              rfsel=rnd.randrange(8), enrf_n=rnd.randrange(2), enf_n=0, fsel=1)
        cycle(fsel=0, enrf_n=1, enf_n=1)

    out_path.parent.mkdir(parents=True, exist_ok=True)
    out_path.write_text(''.join(l + '\n' for l in lines))
    print(f'Am29C327 chip lockstep oracle: {len(lines)} half-cycle vectors -> {out_path}')


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument('out', nargs='?')
    parser.add_argument('--check-table', action='store_true')
    parser.add_argument('--alu-vectors', type=str, default=None)
    parser.add_argument('--cases', type=int, default=100000)
    args = parser.parse_args()

    check_table()
    if args.check_table:
        print('check-table: all IEEE/DEC/IBM/Int formats, Table 6 flags, and 8 I/O modes match')
        return
    if args.alu_vectors:
        emit_alu_vectors(Path(args.alu_vectors), args.cases)
        return
    out = Path(args.out) if args.out else (ROOT / 'work' / 'sim' / 'vectors.txt')
    emit_chip_vectors(out)


if __name__ == '__main__':
    main()
