#!/usr/bin/env python3
"""External Am29325 functional oracle; no RTL parsing or DUT logic.

Sources: the Am29325 datasheet in the AMD 1988 Am29C300/29300 Data Book
(pages 4-24..4-56): functional description, Tables 1-5, Figures 6-19,
Appendices A/B/C. See spec/spec.md for the full contract and ledger.

The model implements the ALU with exact rational arithmetic, the four
rounding modes (DEC round-to-nearest ties round to the larger magnitude),
the six-flag generator, and the register datapath including the three I/O
modes with their half-cycle holding registers.

--check-table pins the manual's worked examples against the model; plain
emission produces the full lockstep vector stream (worked examples +
directed exceptions + I/O-mode sequences + seeded random sweeps with
independent arithmetic verification).
"""
import random
import sys
from fractions import Fraction
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
M32 = 0xFFFFFFFF

QUIET_INVALID_NAN = 0x7FA00000
DEC_RESERVED = 0x80000000


# ------------------------------------------------------------------
# Formats
# ------------------------------------------------------------------


def ieee_decode(w):
    """IEEE single word -> (kind, sign, value). kind: zero/denorm/norm/inf/nan."""
    s = (w >> 31) & 1
    e = (w >> 23) & 0xFF
    f = w & 0x7FFFFF
    if e == 0 and f == 0:
        return "zero", s, Fraction(0)
    if e == 0:
        return "denorm", s, Fraction(f, 1 << 23) * Fraction(2) ** -126
    if e == 255 and f == 0:
        return "inf", s, None
    if e == 255:
        return "nan", s, None
    return "norm", s, (Fraction(1) + Fraction(f, 1 << 23)) * Fraction(2) ** (e - 127)


def dec_decode(w):
    """DEC single word -> (kind, sign, value). kind: zero/reserved/norm."""
    s = (w >> 31) & 1
    e = (w >> 23) & 0xFF
    f = w & 0x7FFFFF
    if e == 0 and s == 0:
        return "zero", 0, Fraction(0)
    if e == 0:
        return "reserved", s, None
    # DEC mantissa is .1f: 0.5 + f/2^24
    return "norm", s, (Fraction(1, 2) + Fraction(f, 1 << 24)) \
        * Fraction(2) ** (e - 128)


def ieee_encode(s, e, f):
    return ((s & 1) << 31) | ((e & 0xFF) << 23) | (f & 0x7FFFFF)


def dec_encode(s, e, f):
    return ((s & 1) << 31) | ((e & 0xFF) << 23) | (f & 0x7FFFFF)


# ------------------------------------------------------------------
# Round-and-pack an exact signed Fraction into IEEE / DEC words
# ------------------------------------------------------------------


def _round_int(av, mode, neg, dec_tie):
    """Round positive Fraction av to an integer per the mode.

    mode 0 nearest (IEEE ties to even; DEC ties to larger magnitude),
    1 toward -inf, 2 toward +inf, 3 toward 0 — with signed semantics via
    `neg` (toward -inf grows the magnitude of negatives).
    """
    n, d = av.numerator, av.denominator
    q, r = divmod(n, d)
    if r == 0:
        return q, False
    twice = 2 * r
    up = False
    if mode == 0:
        if twice > d:
            up = True
        elif twice == d:
            up = (q % 2 == 1) if not dec_tie else True
    elif mode == 1:
        up = neg
    elif mode == 2:
        up = not neg
    else:
        up = False
    return (q + 1 if up else q), True


def ieee_round_pack(sgn, v, mode):
    """Round exact Fraction v to an IEEE single word in rounding mode.

    Returns (word, inexact, overflow, underflow). No gradual underflow:
    a rounded magnitude in (0, 2^-126) flushes to a signed zero; a
    rounded magnitude >= 2^128 becomes infinity.
    """
    neg = v < 0
    av = -v if neg else v
    if av == 0:
        return ((sgn & 1) << 31), False, False, False
    # normalize: m * 2^e with integer m in [2^23, 2^24)
    e = av.numerator.bit_length() - av.denominator.bit_length()
    m = av * Fraction(2) ** (23 - e)
    if m >= (1 << 24):
        e += 1
        m = m / 2
    elif m < (1 << 23):
        e -= 1
        m = m * 2
    q, inx = _round_int(m, mode, neg, dec_tie=False)
    if q >= (1 << 24):
        q >>= 1
        e += 1
    if e > 127 or (e == 127 and q >= (1 << 24)):
        # overflow: signed infinity
        return ((sgn & 1) << 31) | 0x7F800000, True, True, False
    if e < -126:
        # underflow: flush to signed zero
        return ((sgn & 1) << 31), True, False, True
    return ieee_encode(sgn, e + 127, q), inx, False, False


def dec_round_pack(sgn, v, mode):
    """Round exact Fraction v to a DEC single word in rounding mode.

    Overflow (rounded magnitude >= 2^127) -> DEC-reserved 80000000;
    underflow (rounded magnitude in (0, 2^-128)) -> 00000000.
    Round-to-nearest ties go to the larger magnitude (DEC difference).
    """
    neg = v < 0
    av = -v if neg else v
    if av == 0:
        return 0, False, False, False
    # normalize: m * 2^e with m in [2^23, 2^24): value = 0.m * 2^e = m/2^24*2^e
    e = av.numerator.bit_length() - av.denominator.bit_length()
    m = av * Fraction(2) ** (24 - e)
    if m >= (1 << 24):
        e += 1
        m = m / 2
    elif m < (1 << 23):
        e -= 1
        m = m * 2
    q, inx = _round_int(m, mode, neg, dec_tie=True)
    import os
    if os.environ.get('DBG'):
        print('DBG drp sgn=%d neg=%s av=%s e=%d m=%s q=%x' %
              (sgn, neg, float(av), e, float(m), q))
    if q >= (1 << 24):
        q >>= 1
        e += 1
    # overflow: rounded magnitude >= 2^127 <=> q/2^24 * 2^e >= 2^127
    # <=> q >= 2^(151-e). Overflow/underflow always set inexact.
    if e > 127 or (e == 127 and q >= (1 << 24)):
        return DEC_RESERVED, True, True, False
    if e < -128:
        return 0, True, False, True
    # underflow check: rounded magnitude in (0, 2^-128)
    val = Fraction(q, 1 << 24) * Fraction(2) ** e
    if val <= 0:
        return 0, True, False, True
    if val < Fraction(2) ** -128:
        return 0, True, False, True
    return dec_encode(sgn, e + 128, q & 0x7FFFFF), inx, False, False


def int_round(v, mode, dec_tie):
    """Round exact Fraction v to an integer per the four signed modes."""
    neg = v < 0
    av = -v if neg else v
    q, inx = _round_int(av, mode, neg, dec_tie)
    return -q if neg else q


# ------------------------------------------------------------------
# The ALU (combinational core)
# ------------------------------------------------------------------


def nan_quiet(nan_word):
    """Quiet an input NAN: force sign low, bit 22 low, bit 21 high."""
    w = nan_word & ~(1 << 31) & ~(1 << 22)
    w |= (1 << 21)
    return w


def alu(rw, sw, op, ieee_mode, mode, proj):
    """Compute port F for port words rw/sw.

    Returns (word, flags) with flags = dict(invalid, inexact, nan,
    overflow, underflow, zero).
    """
    f = dict(invalid=False, inexact=False, nan=False, overflow=False,
             underflow=False, zero=False)

    def out(word):
        return word & M32, f

    # both-format decode: op 6 always consumes the IEEE decode, op 7
    # always the DEC decode, the rest the decode selected by the pin
    rk_i, rs_i, rv_i = ieee_decode(rw)
    sk_i, ss_i, sv_i = ieee_decode(sw)
    rk_d, rs_d, rv_d = dec_decode(rw)
    sk_d, ss_d, sv_d = dec_decode(sw)
    if ieee_mode:
        rk, rs, rv = rk_i, rs_i, rv_i
        sk, ss, sv = sk_i, ss_i, sv_i
    else:
        rk, rs, rv = rk_d, rs_d, rv_d
        sk, ss, sv = sk_d, ss_d, sv_d
    if rk == "denorm":
        rk, rv = "zero", Fraction(0)
    if sk == "denorm":
        sk, sv = "zero", Fraction(0)
    rres = rk_d == "reserved"
    sres = sk_d == "reserved"
    rnan = rk_i == "nan"
    snan = sk_i == "nan"
    rsig = rnan and ((rw >> 22) & 1)
    ssig = snan and ((sw >> 22) & 1)
    rinf = rk_i == "inf"
    sinf = sk_i == "inf"

    # signed operand values for the arithmetic paths (None = inf/nan)
    r_val = None if rv is None else (-rv if rs else rv)
    s_val = None if sv is None else (-sv if ss else sv)

    # DEC reserved passthrough for the arithmetic ops (R wins if both)
    if not ieee_mode and (rres or sres) and op <= 4:
        f["nan"] = True
        return out(rw if rres else sw)

    # IEEE input-NAN passthrough/quieting for the arithmetic ops
    if ieee_mode and op <= 3 and (rnan or snan):
        f["nan"] = True
        if rsig or ssig:
            f["invalid"] = True
        return out(nan_quiet(rw if rnan else sw))

    # ---- op 0/1: R PLUS S / R MINUS S ----
    if op <= 1:
        sub = op == 1
        # infinity operands
        if ieee_mode and (rinf or sinf):
            r_eff = rs if rinf else (ss ^ sub)
            if rinf and sinf and (rs ^ ss ^ sub) == 1:
                # conflicting infinities
                if proj:
                    f["invalid"] = True
                    f["nan"] = True
                    return out(QUIET_INVALID_NAN)
                # affine: R operand's infinity passes through
                return out((rs << 31) | 0x7F800000)
            return out((r_eff << 31) | 0x7F800000)
        a = r_val
        b = -s_val if sub else s_val
        v = a + b
        if v == 0:
            # exact zero: sign rules per operation
            f["zero"] = True
            if ieee_mode:
                if op == 0:
                    if rw == 0x80000000 and sw == 0x80000000:
                        return out(0x80000000)
                    if rw == 0x80000000 or sw == 0x80000000:
                        # -0 + (+0): -0 only in round-toward -inf
                        return out((1 << 31) if mode == 1 else 0)
                    # +x + (-x) / -x + (+x): mode table
                    return out((1 << 31) if mode == 1 else 0)
                # R MINUS S
                if rw == 0x80000000 and sw == 0:
                    return out(0x80000000)
                if rw == 0 and sw == 0x80000000:
                    return out(0)
                return out((1 << 31) if mode == 1 else 0)
            f["zero"] = True
            return out(0)
        sgn = 1 if v < 0 else 0
        pack = ieee_round_pack if ieee_mode else dec_round_pack
        w, inx, ovf, unf = pack(sgn, v, mode)
        f["inexact"] = inx
        f["overflow"] = ovf
        f["underflow"] = unf
        f["zero"] = (w & 0x7FFFFFFF) == 0 and w != DEC_RESERVED
        if ovf and not ieee_mode:
            f["nan"] = True
        return out(w)

    # ---- op 2: R TIMES S ----
    if op == 2:
        sgn = rs ^ ss
        if ieee_mode:
            if (rk in ("zero", "denorm") and sinf) or (sk in ("zero", "denorm") and rinf):
                f["invalid"] = True
                f["nan"] = True
                return out(QUIET_INVALID_NAN)
            if rinf or sinf:
                return out((sgn << 31) | 0x7F800000)
        v = r_val * s_val
        if v == 0:
            # zero flag accompanies the +0/-0 result in both formats
            f["zero"] = True
            if ieee_mode:
                return out(sgn << 31)
            return out(0)
        sgn = 1 if v < 0 else 0
        pack = ieee_round_pack if ieee_mode else dec_round_pack
        w, inx, ovf, unf = pack(sgn, v, mode)
        f["inexact"] = inx
        f["overflow"] = ovf
        f["underflow"] = unf
        f["zero"] = (w & 0x7FFFFFFF) == 0 and w != DEC_RESERVED
        if ovf and not ieee_mode:
            f["nan"] = True
        return out(w)

    # ---- op 3: 2 MINUS S ----
    if op == 3:
        if ieee_mode and sinf:
            # S = ±inf: exact infinity result, no flags (Table 4 lists
            # no invalid-infinity case for 2 MINUS S)
            return out(((1 - ss) << 31) | 0x7F800000)
        v = Fraction(2) - s_val
        if v == 0:
            # S = +2: -0 in round-toward -inf, +0 in the other modes
            f["zero"] = True
            return out(0x80000000 if ieee_mode and mode == 1 else 0)
        sgn = 1 if v < 0 else 0
        pack = ieee_round_pack if ieee_mode else dec_round_pack
        w, inx, ovf, unf = pack(sgn, v, mode)
        f["inexact"] = inx
        f["overflow"] = ovf
        f["underflow"] = unf
        f["zero"] = (w & 0x7FFFFFFF) == 0 and w != DEC_RESERVED
        if ovf and not ieee_mode:
            f["nan"] = True
        return out(w)

    # ---- op 4: INT-TO-FP ----
    if op == 4:
        iv = rw - (1 << 32) if rw >> 31 else rw
        v = Fraction(iv)
        if v == 0:
            f["zero"] = True
            return out(0)
        sgn = 1 if v < 0 else 0
        pack = ieee_round_pack if ieee_mode else dec_round_pack
        w, inx, ovf, unf = pack(sgn, v, mode)
        f["inexact"] = inx
        return out(w)

    # ---- op 5: FP-TO-INT ----
    if op == 5:
        if ieee_mode and (rnan or rinf):
            f["invalid"] = True
            f["nan"] = True
            return out(QUIET_INVALID_NAN)
        if not ieee_mode and rres:
            f["invalid"] = True
            f["nan"] = True
            return out(DEC_RESERVED)
        iv = int_round(r_val, mode, dec_tie=not ieee_mode)
        if iv >= (1 << 31) or iv < -(1 << 31):
            f["invalid"] = True
            f["nan"] = True
            return out(QUIET_INVALID_NAN if ieee_mode else DEC_RESERVED)
        f["inexact"] = (r_val != iv)
        f["zero"] = (iv == 0)
        return out(iv & M32)

    # ---- op 6: IEEE-TO-DEC (always consumes the IEEE decode) ----
    if op == 6:
        if rnan:
            f["invalid"] = True
            f["nan"] = True
            return out(DEC_RESERVED)
        if rinf or rv_i >= Fraction(2) ** 127:
            f["overflow"] = True
            f["inexact"] = True
            f["nan"] = True
            return out(DEC_RESERVED)
        if rk_i in ("zero", "denorm"):
            f["zero"] = True
            return out(0)
        v = -rv_i if rs_i else rv_i
        w, inx, ovf, unf = dec_round_pack(rs_i, v, 0)
        f["inexact"] = inx
        f["overflow"] = ovf
        if ovf:
            f["nan"] = True
        f["underflow"] = unf
        f["zero"] = (w & 0x7FFFFFFF) == 0 and w != DEC_RESERVED
        return out(w)

    # ---- op 7: DEC-TO-IEEE (always consumes the DEC decode) ----
    if rres:
        f["invalid"] = True
        f["nan"] = True
        return out(QUIET_INVALID_NAN)
    if rk_d == "zero":
        f["zero"] = True
        return out(0)
    if rv_d < Fraction(2) ** -126:
        # too small for a normalized IEEE number: same-sign zero
        f["underflow"] = True
        f["inexact"] = True
        f["zero"] = True
        return out(rs_d << 31)
    w, inx, ovf, unf = ieee_round_pack(rs_d, rv_d, 0)
    f["inexact"] = inx
    f["zero"] = (w & 0x7FFFFFFF) == 0
    return out(w)


# ------------------------------------------------------------------
# Register datapath model (half-cycle rows)
# ------------------------------------------------------------------


class Model:
    """Lockstep Am29325 model. step(clk, inputs) evaluates one half-cycle.

    State: reg_r, reg_s, reg_f, flags (registered), s_hold, r_lsb_hold,
    s_lsb_hold (falling-edge holding registers).
    """

    def __init__(self):
        self.reg_r = 0
        self.reg_s = 0
        self.reg_f = 0
        self.flags = dict(invalid=False, inexact=False, nan=False,
                          overflow=False, underflow=False, zero=False)
        self.s_hold = 0
        self.r_lsb = 0
        self.s_lsb = 0

    def _alu_ports(self, inp):
        ft0 = inp["ft0"]
        r_port = inp["r_bus"] if ft0 else self.reg_r
        # I3=1 selects register F (the datasheet forbids I3=1 with FT1=1,
        # so the mux always reads the register)
        s_port = self.reg_f if inp["i3"] else \
            (inp["s_bus"] if ft0 else self.reg_s)
        return r_port, s_port

    def step(self, inp):
        clk = inp["clk"]
        ft0 = inp["ft0"]
        ft1 = inp["ft1"]
        mode16 = bool(inp["s1632"]) and not inp["onebus"]
        single = bool(inp["onebus"]) and not inp["s1632"]

        if clk:  # rising edge: capture with pre-edge ALU, then resync
            ft0p, ft1p = ft0, ft1
            r_port, s_port = self._alu_ports(inp)
            pre_f, pre_flags = alu(r_port, s_port, inp["op"], inp["ieee"],
                                   inp["rnd"], inp["proj"])
            if ft0p:
                self.reg_r = inp["r_bus"]
                self.reg_s = inp["s_bus"]
            else:
                if not inp["enr"]:
                    if inp["i4"]:
                        self.reg_r = pre_f
                    elif mode16:
                        # MSBs from the bus, LSBs from the hold register
                        self.reg_r = ((inp["r_bus"] & 0xFFFF0000)
                                      | (self.r_lsb & 0xFFFF))
                    else:
                        self.reg_r = inp["r_bus"]
                if not inp["ens"]:
                    if single:
                        self.reg_s = self.s_hold
                    elif mode16:
                        self.reg_s = ((inp["s_bus"] & 0xFFFF0000)
                                      | (self.s_lsb & 0xFFFF))
                    else:
                        self.reg_s = inp["s_bus"]
            if not inp["enf"]:
                self.reg_f = pre_f
            self.flags = pre_flags

        # falling edge: holding-register captures
        if not clk:
            if single:
                self.s_hold = inp["s_bus"]
            elif mode16:
                self.r_lsb = inp["r_bus"] & 0xFFFF
                self.s_lsb = inp["s_bus"] & 0xFFFF

        # feedthrough for the post-edge combinational view
        if ft0:
            self.reg_r = inp["r_bus"]
            self.reg_s = inp["s_bus"]

        r_port, s_port = self._alu_ports(inp)
        live_f, live_flags = alu(r_port, s_port, inp["op"], inp["ieee"],
                                 inp["rnd"], inp["proj"])

        # combinational outputs (post-edge view, valid until the next edge)
        if inp["oe"]:
            f_oe = False
            f_out = 0
        else:
            f_oe = True
            fout = live_f if ft1 else self.reg_f
            if mode16:
                # 16 LSBs of F while CLK is HIGH, 16 MSBs while LOW
                f_out = (fout >> (0 if clk else 16)) & 0xFFFF
            else:
                f_out = fout
        flag_out = live_flags if ft1 else self.flags
        return dict(f_out=f_out, f_oe=f_oe, flags=flag_out,
                    live_f=live_f, live_flags=live_flags)


# ------------------------------------------------------------------
# Vector infrastructure
# ------------------------------------------------------------------

INPUT_KEYS = ("clk", "r_bus", "s_bus", "op", "i3", "i4", "rnd", "proj",
              "ieee", "onebus", "s1632", "ft0", "ft1", "enr", "ens", "enf",
              "oe")

FLAG_BITS = ("invalid", "inexact", "nan", "overflow", "underflow", "zero")


def row(name, clk, **kw):
    d = dict(clk=clk, r_bus=0, s_bus=0, op=0, i3=0, i4=0, rnd=0, proj=0,
             ieee=1, onebus=0, s1632=0, ft0=0, ft1=0, enr=0, ens=0, enf=0,
             oe=0)
    d.update(kw)
    d["name"] = name
    return d


def vector_line(d, exp):
    vals = [d[k] for k in INPUT_KEYS]
    vals += [exp["f_out"], exp["f_oe"],
             (1 if exp["flags"]["invalid"] else 0)
             | (2 if exp["flags"]["inexact"] else 0)
             | (4 if exp["flags"]["nan"] else 0)
             | (8 if exp["flags"]["overflow"] else 0)
             | (16 if exp["flags"]["underflow"] else 0)
             | (32 if exp["flags"]["zero"] else 0)]
    return " ".join(f"{v:x}" for v in vals)


def expand(model, rows, last_clk=0):
    """Emit vectors for each row. A row without an explicit `phases` list
    is expanded into four half-cycles (clk 0, 1, 0, 1): the first edge
    loads this row's R/S operands (committing the previous row's ALU
    result into F), and the second edge commits this row's result, so
    the final phase presents the registered result of this row — the
    chip's two-edge operand->result pipeline.

    Vector lines must strictly alternate the CLK level (the RTL driver
    edges on transitions). When a row would start at the level the
    stream ended on, a neutral filler phase of the opposite level is
    inserted first; the model steps it too, so the stream stays
    self-consistent."""
    lines = []

    def emit(d, ph):
        inp = {k: d[k] for k in INPUT_KEYS}
        inp["clk"] = ph
        out = model.step(inp)
        exp = dict(f_out=out["f_out"], f_oe=out["f_oe"],
                   flags=out["flags"])
        dd = dict(d)
        dd["clk"] = ph
        lines.append(vector_line(dd, exp))
        return ph

    for d in rows:
        phases = d.get("phases", (0, 1, 0, 1))
        if phases[0] == last_clk:
            last_clk = emit(d, 1 - phases[0])
        for ph in phases:
            last_clk = emit(d, ph)
    return lines


# ------------------------------------------------------------------
# Curated worked examples (transcribed from the datasheet)
# ------------------------------------------------------------------


def row(name, r, s, **kw):
    d = dict(clk=0, r_bus=r, s_bus=s, op=0, i3=0, i4=0, rnd=0, proj=0,
             ieee=1, onebus=0, s1632=0, ft0=0, ft1=0, enr=0, ens=0, enf=0,
             oe=0)
    d.update(kw)
    d["name"] = name
    return d


def nan_example_rows():
    """NAN examples 1-3 (data-book page 4-40), IEEE mode."""
    return [
        row("nan-ex1", 0x3F800000, 0x7FC12345, op=0),
        row("nan-ex2", 0xFFF11111, 0x7FC22222, op=0),
        row("nan-ex3", 0xFF800001, 0x7F800000, op=1),
    ]


def dec_reserved_rows():
    """DEC-reserved operand examples 1-2 (page 4-50), DEC mode."""
    return [
        row("dec-res-ex1", 0x40800000, 0x80012345, op=0, ieee=0),
        row("dec-res-ex2", 0x80765432, 0x80000001, op=2, ieee=0),
    ]


def format_convert_rows():
    """3.5 / -11.375 in both formats via DEC<->IEEE conversions."""
    return [
        row("fmt-i2d-11375", 0xC1360000, 0, op=6),
        row("fmt-d2i-11375", 0xC2360000, 0, op=7),
        row("fmt-i2d-35", 0x40600000, 0, op=6),
        row("fmt-d2i-35", 0x41600000, 0, op=7),
    ]


def twominus_rows():
    """2 MINUS S with S = 2.0 across the rounding modes; 2 MINUS 1.0."""
    rows = []
    for m, name in ((0, "nn"), (1, "minf"), (2, "pinf"), (3, "zero")):
        rows.append(row(f"2minus-s2-{name}", 0, 0x40000000, op=3, rnd=m))
    rows.append(row("2minus-s1", 0, 0x3F800000, op=3))
    return rows


def zero_sign_rows():
    """Zero-sign rules across rounding modes (IEEE)."""
    rows = []
    for m, tag in ((0, "nn"), (1, "minf"), (2, "pinf"), (3, "zero")):
        rows.append(row(f"zs-add-x-{tag}", 0x3F800000, 0xBF800000, op=0, rnd=m))
        rows.append(row(f"zs-add-negx-{tag}", 0xBF800000, 0x3F800000,
                        op=0, rnd=m))
        rows.append(row(f"zs-sub-x-{tag}", 0x3F800000, 0x3F800000, op=1, rnd=m))
        rows.append(row(f"zs-sub-negx-{tag}", 0xBF800000, 0xBF800000,
                        op=1, rnd=m))
    rows.append(row("zs-add-p0-m0", 0, 0x80000000, op=0))
    rows.append(row("zs-sub-p0-n0", 0x80000000, 0, op=1))
    rows.append(row("zs-mul-0-inf", 0x00000000, 0x7F800000, op=2))
    rows.append(row("zs-mul-p-zero", 0x3F800000, 0x00000000, op=2))
    rows.append(row("zs-mul-n-zero", 0x3F800000, 0x80000000, op=2))
    rows.append(row("zs-mul-denorm", 0x00000001, 0x3F800000, op=2))
    rows.append(row("zs-mul-denorm-neg", 0x00000001, 0xBF800000, op=2))
    rows.append(row("zs-i2f-zero", 0x00000000, 0x00000000, op=4))
    return rows


def fptoint_rows():
    """FP-TO-INT rounding examples (Figures 10/12/14/16) and exceptions."""
    vals = [(0x447FF000, 1024, 1023, 1024, 1023),      # 2^10 - 2^-2
            (0x44802400, 1025, 1025, 1026, 1025),      # 2^10 + 1 + 2^-3
            (0xC4803000, -1026, -1026, -1025, -1025),  # -(2^10 + 1 + 2^-1)
            (0x44806000, 1027, 1027, 1027, 1027)]      # 2^10 + 3 exact
    rows = []
    tags = ("nn", "minf", "pinf", "zero")
    for w, *results in vals:
        for m, res in enumerate(results):
            rows.append(row(f"f2i-{w:08x}-{tags[m]}", w, 0, op=5, rnd=m))
    rows.append(row("f2i-inf", 0x7F800000, 0, op=5))
    rows.append(row("f2i-ninf", 0xFF800000, 0, op=5))
    rows.append(row("f2i-2p31", 0x4F000000, 0, op=5))
    rows.append(row("f2i-nan", 0x7FA00000, 0, op=5))
    rows.append(row("i2f-3", 3, 0, op=4))
    rows.append(row("i2f-n3", 0xFFFFFFFD, 0, op=4))
    rows.append(row("i2f-2p24p1", 0x01000001, 0, op=4))
    return rows


def convert_exception_rows():
    """IEEE-TO-DEC / DEC-TO-IEEE exceptional cases."""
    return [
        row("i2d-inf", 0x7F800000, 0, op=6),
        row("i2d-nan", 0x7FA00000, 0, op=6),
        row("i2d-denorm", 0x00000001, 0, op=6),
        row("i2d-nzero", 0x80000000, 0, op=6),
        row("d2i-res", 0x80000000, 0, op=7),
        row("d2i-zero", 0, 0, op=7),
        row("d2i-small", 0x00800000, 0, op=7),
        row("d2i-nsmall", 0x80800000, 0, op=7),
    ]


def projective_rows():
    """Projective vs affine infinity conflicts (Table 4)."""
    return [
        row("proj-add", 0x7F800000, 0xFF800000, op=0, proj=1),
        row("proj-sub", 0x7F800000, 0x7F800000, op=1, proj=1),
        row("aff-add", 0x7F800000, 0xFF800000, op=0),
        row("aff-sub", 0xFF800000, 0xFF800000, op=1),
        row("mul-0inf-aff", 0x00000000, 0x7F800000, op=2),
        row("mul-0inf-proj", 0x00000000, 0xFF800000, op=2, proj=1),
        row("add-inf-1", 0x7F800000, 0x3F800000, op=0),
        row("2minus-inf", 0, 0x7F800000, op=3),
        row("2minus-ninf", 0, 0xFF800000, op=3),
    ]


def underflow_overflow_rows():
    """Directed underflow/overflow rows (IEEE and DEC)."""
    return [
        row("ieee-unf-mul", 0x19800000, 0x19800000, op=2),
        row("ieee-ovf-mul", 0x7F000000, 0x40000000, op=2),
        row("dec-unf-mul", 0x19800000, 0x19800000, op=2, ieee=0),
        row("dec-ovf-mul", 0x7F000000, 0x41800000, op=2, ieee=0),
        row("ieee-tiny-add", 0x00800000, 0x00800000, op=0),
    ]


def curated_rows():
    return (nan_example_rows() + dec_reserved_rows() + format_convert_rows()
            + twominus_rows() + zero_sign_rows() + fptoint_rows()
            + convert_exception_rows() + projective_rows()
            + underflow_overflow_rows())


# ------------------------------------------------------------------
# Transcription guard: datasheet-printed expected values
# ------------------------------------------------------------------

FLAG_FIELD = {"invalid": 1, "inexact": 2, "nan": 4, "overflow": 8,
              "underflow": 16, "zero": 32}


def fl(*names):
    v = 0
    for n in names:
        v |= FLAG_FIELD[n]
    return v


EXPECTED = {
    "nan-ex1": (0x7FA12345, fl("invalid", "nan")),
    "nan-ex2": (0x7FB11111, fl("invalid", "nan")),
    "nan-ex3": (0x7FA00001, fl("nan")),
    "dec-res-ex1": (0x80012345, fl("nan")),
    "dec-res-ex2": (0x80765432, fl("nan")),
    "fmt-i2d-11375": (0xC2360000, 0),
    "fmt-d2i-11375": (0xC1360000, 0),
    "fmt-i2d-35": (0x41600000, 0),
    "fmt-d2i-35": (0x40600000, 0),
    "2minus-s2-nn": (0x00000000, fl("zero")),
    "2minus-s2-minf": (0x80000000, fl("zero")),
    "2minus-s2-pinf": (0x00000000, fl("zero")),
    "2minus-s2-zero": (0x00000000, fl("zero")),
    "2minus-s1": (0x3F800000, 0),
    "zs-add-x-nn": (0x00000000, fl("zero")),
    "zs-add-x-minf": (0x80000000, fl("zero")),
    "zs-add-x-pinf": (0x00000000, fl("zero")),
    "zs-add-x-zero": (0x00000000, fl("zero")),
    "zs-add-negx-nn": (0x00000000, fl("zero")),
    "zs-add-negx-minf": (0x80000000, fl("zero")),
    "zs-add-negx-pinf": (0x00000000, fl("zero")),
    "zs-add-negx-zero": (0x00000000, fl("zero")),
    "zs-sub-x-nn": (0x00000000, fl("zero")),
    "zs-sub-x-minf": (0x80000000, fl("zero")),
    "zs-sub-x-pinf": (0x00000000, fl("zero")),
    "zs-sub-x-zero": (0x00000000, fl("zero")),
    "zs-sub-negx-nn": (0x00000000, fl("zero")),
    "zs-sub-negx-minf": (0x80000000, fl("zero")),
    "zs-sub-negx-pinf": (0x00000000, fl("zero")),
    "zs-sub-negx-zero": (0x00000000, fl("zero")),
    "zs-add-p0-m0": (0x00000000, fl("zero")),
    "zs-sub-p0-n0": (0x80000000, fl("zero")),
    "zs-mul-0-inf": (0x7FA00000, fl("invalid", "nan")),
    "zs-mul-p-zero": (0x00000000, fl("zero")),
    "zs-mul-n-zero": (0x80000000, fl("zero")),
    "zs-mul-denorm": (0x00000000, fl("zero")),
    "zs-mul-denorm-neg": (0x80000000, fl("zero")),
    "zs-i2f-zero": (0x00000000, fl("zero")),
    "f2i-447ff000-nn": (1024, fl("inexact")),
    "f2i-447ff000-minf": (1023, fl("inexact")),
    "f2i-447ff000-pinf": (1024, fl("inexact")),
    "f2i-447ff000-zero": (1023, fl("inexact")),
    "f2i-44802400-nn": (1025, fl("inexact")),
    "f2i-44802400-minf": (1025, fl("inexact")),
    "f2i-44802400-pinf": (1026, fl("inexact")),
    "f2i-44802400-zero": (1025, fl("inexact")),
    "f2i-c4803000-nn": (0xFFFFFBFE, fl("inexact")),
    "f2i-c4803000-minf": (0xFFFFFBFE, fl("inexact")),
    "f2i-c4803000-pinf": (0xFFFFFBFF, fl("inexact")),
    "f2i-c4803000-zero": (0xFFFFFBFF, fl("inexact")),
    "f2i-44806000-nn": (1027, 0),
    "f2i-44806000-minf": (1027, 0),
    "f2i-44806000-pinf": (1027, 0),
    "f2i-44806000-zero": (1027, 0),
    "f2i-inf": (QUIET_INVALID_NAN, fl("invalid", "nan")),
    "f2i-ninf": (QUIET_INVALID_NAN, fl("invalid", "nan")),
    "f2i-2p31": (QUIET_INVALID_NAN, fl("invalid", "nan")),
    "f2i-nan": (QUIET_INVALID_NAN, fl("invalid", "nan")),
    "i2f-3": (0x40400000, 0),
    "i2f-n3": (0xC0400000, 0),
    "i2f-2p24p1": (0x4B800000, fl("inexact")),
    "i2d-inf": (DEC_RESERVED, fl("overflow", "inexact", "nan")),
    "i2d-nan": (DEC_RESERVED, fl("invalid", "nan")),
    "i2d-denorm": (0x00000000, fl("zero")),
    "i2d-nzero": (0x00000000, fl("zero")),
    "d2i-res": (QUIET_INVALID_NAN, fl("invalid", "nan")),
    "d2i-zero": (0x00000000, fl("zero")),
    "d2i-small": (0x00000000, fl("underflow", "inexact", "zero")),
    "d2i-nsmall": (0x80000000, fl("underflow", "inexact", "zero")),
    "proj-add": (QUIET_INVALID_NAN, fl("invalid", "nan")),
    "proj-sub": (QUIET_INVALID_NAN, fl("invalid", "nan")),
    "aff-add": (0x7F800000, 0),
    "aff-sub": (0xFF800000, 0),
    "mul-0inf-aff": (QUIET_INVALID_NAN, fl("invalid", "nan")),
    "mul-0inf-proj": (QUIET_INVALID_NAN, fl("invalid", "nan")),
    "add-inf-1": (0x7F800000, 0),
    "2minus-inf": (0xFF800000, 0),
    "2minus-ninf": (0x7F800000, 0),
    "ieee-unf-mul": (0x00000000, fl("underflow", "inexact", "zero")),
    "ieee-ovf-mul": (0x7F800000, fl("overflow", "inexact")),
    "dec-unf-mul": (0x00000000, fl("underflow", "inexact", "zero")),
    "dec-ovf-mul": (DEC_RESERVED, fl("overflow", "inexact", "nan")),
    "ieee-tiny-add": (0x01000000, 0),
}


def check_table():
    errs = []
    m = Model()
    for d in curated_rows():
        want = EXPECTED.get(d["name"])
        if want is None:
            errs.append(f"{d['name']}: no transcribed expectation")
            continue
        wword, wflags = want
        # four phases: comb before the edge, the R/S load edge, the ALU
        # output presented combinationally, then the F/flag commit edge.
        # The final phase shows this row's result on the registered output.
        out = None
        for ph in (0, 1, 0, 1):
            inp = {k: d[k] for k in INPUT_KEYS}
            inp["clk"] = ph
            out = m.step(inp)
        got_flags = 0
        for name, bit in FLAG_FIELD.items():
            if out["flags"][name]:
                got_flags |= bit
        if out["f_out"] != (wword & M32):
            errs.append(f"{d['name']}: F={out['f_out']:#010x} "
                        f"want {wword:#010x}")
        if got_flags != wflags:
            errs.append(f"{d['name']}: flags={got_flags:#04x} "
                        f"want {wflags:#04x}")
    return errs


# ------------------------------------------------------------------
# Independent arithmetic verification (never consults the model above)
# ------------------------------------------------------------------


def ref_fp_arith(rw, sw, op, ieee, mode):
    """Independent reference using Python float arithmetic and
    struct-based single rounding. Returns (word, inexact) or None when
    the reference declines to judge (exception paths)."""
    import struct

    def to_single_exact(x):
        return struct.unpack("<f", struct.pack("<f", x))[0]

    def word_to_float(w, ieee):
        if ieee:
            k, s, v = ieee_decode(w)
            if k in ("inf", "nan"):
                return None
            if k == "denorm":
                return float(s or 1) * 0.0 if False else (
                    -float(v) if s else float(v))
            return -float(v) if s else float(v)
        k, s, v = dec_decode(w)
        if k in ("reserved",):
            return None
        return -float(v) if s else float(v)

    a = word_to_float(rw, ieee)
    b = word_to_float(sw, ieee)
    if a is None or b is None:
        return None
    if op == 0:
        v = a + b
    elif op == 1:
        v = a - b
    elif op == 2:
        v = a * b
    elif op == 3:
        v = 2.0 - b
    elif op == 4:
        v = float(rw - (1 << 32) if rw >> 31 else rw)
    else:
        return None
    rounded = to_single_exact(v)
    inexact = rounded != v
    return struct.unpack("<I", struct.pack("<f", rounded))[0], inexact


# ------------------------------------------------------------------
# Vector emission
# ------------------------------------------------------------------


def io_sequence_rows():
    """I/O-mode sequences: single-bus and 16-bit load paths.

    Each row carries an explicit half-cycle phase list; the falling-edge
    holding-register captures happen at the 1->0 transitions."""
    rows = []
    # 32-bit single-bus: capture S through the holding register on the
    # falling edge, load R at the rising edge, then run the operation
    rows.append(row("sb-load-s", 0x00000000, 0x3F800000, op=0, onebus=1,
                    phases=(1, 0)))
    rows.append(row("sb-load-r", 0x40000000, 0x00000000, op=0, onebus=1,
                    phases=(1,)))
    rows.append(row("sb-run", 0x40000000, 0x00000000, op=0, onebus=1))
    # 16-bit two-bus: LSB halves captured on the falling edge, MSB halves
    # clocked in (and LSBs transferred) at the rising edge; R=S=48.5 then
    # run an add
    rows.append(row("w16-lsb", 0x00004830, 0x00004830, op=0, s1632=1,
                    phases=(1, 0)))
    rows.append(row("w16-msb", 0x42424830, 0x42424830, op=0, s1632=1,
                    phases=(1,)))
    rows.append(row("w16-run", 0x42424830, 0x42424830, op=0, s1632=1))
    return rows


def datapath_rows():
    """Register enables, feedthrough, mux feedback."""
    rows = []
    # ENR high: R retains while bus changes
    rows.append(row("enr-hold-lo", 0x3F800000, 0, op=0, enr=1))
    rows.append(row("enr-hold-edge", 0xBFC00000, 0, op=0, enr=1))
    rows.append(row("enr-hold-check", 0xBFC00000, 0, op=0, enr=1))
    # I4 = 1: R register captures the ALU F port
    rows.append(row("i4-fb-lo", 0x3F800000, 0x40000000, op=0, i4=1))
    rows.append(row("i4-fb-hi", 0x3F800000, 0x40000000, op=0, i4=1))
    rows.append(row("i4-fb-run", 0x3F800000, 0x40000000, op=0, i4=1))
    # I3 = 1: ALU S port = register F
    rows.append(row("i3-fb", 0x3F800000, 0x40000000, op=0, i3=1))
    # FT0 transparency: ALU sees the buses directly
    rows.append(row("ft0-transparent", 0x40000000, 0x40400000, op=0, ft0=1))
    # FT1 transparency: F bus shows the live ALU output
    rows.append(row("ft1-transparent", 0x40000000, 0x40400000, op=0, ft1=1))
    # OE high: F bus undriven
    rows.append(row("oe-high", 0x40000000, 0x40400000, op=0, oe=1))
    return rows


def random_rows(rng, count):
    rows = []
    ops = [
        (0x3F800000, 0x40000000),   # benign pair
        (0x42F6E979, 0xC0400000),
        (0x00800000, 0x00800000),
        (0x7F800000, 0x3F800000),
        (0x7F800000, 0xFF800000),
        (0x7FA00000, 0x3F800000),
        (0x80000000, 0x80000000),
        (0x4F000000, 0x4F000000),
    ]
    for n in range(count):
        op = rng.randrange(8)
        ieee = rng.getrandbits(1)
        mode = rng.randrange(4)
        proj = rng.getrandbits(1)
        if n % 3 == 2:
            rw, sw = rng.choice(ops)
            rw ^= rng.getrandbits(8)
        else:
            rw = rng.getrandbits(32)
            sw = rng.getrandbits(32)
        d = row(f"rand-{n}", rw, sw, op=op, rnd=mode, proj=proj,
                ieee=ieee)
        rows.append(d)
        if rng.getrandbits(1):
            h = dict(d)
            h["name"] += "-hold"
            h["enr"] = 1
            h["ens"] = 1
            rows.append(h)
    return rows


def verify_random(model, rows):
    """Independent float-based verification of the model's arithmetic on
    random rows. Returns a list of mismatch strings."""
    import struct
    errs = []

    def to_single(x):
        return struct.unpack("<f", struct.pack("<f", x))[0]

    def to_bits(x):
        return struct.unpack("<I", struct.pack("<f", x))[0]

    for d in rows:
        if d["name"].endswith("-hold") or not d["ieee"]:
            continue
        if d["op"] > 4:
            continue
        ref = ref_fp_arith(d["r_bus"], d["s_bus"], d["op"], d["ieee"],
                           d["rnd"])
        if ref is None:
            continue
        word, inexact = ref
        inp = {k: d[k] for k in INPUT_KEYS}
        out = model.step(inp)
        # exceptions where the chip flushes/raises differ from plain IEEE
        st = out["flags"]
        if st["invalid"] or st["nan"] or st["overflow"] or st["underflow"]:
            continue
        if out["live_f"] != word:
            errs.append(f"{d['name']}: F={out['live_f']:#010x} "
                        f"ref={word:#010x}")
        if bool(st["inexact"]) != inexact:
            errs.append(f"{d['name']}: inexact={st['inexact']} "
                        f"ref={inexact}")
    return errs


def main():
    argv = sys.argv[1:]
    out_path = (ROOT / "work" / "sim" / "vectors.txt").resolve()
    if argv and argv[0] == "--check-table":
        errs = check_table()
        if errs:
            for e in errs:
                print("CHECK FAIL:", e)
            sys.exit(1)
        print("check-table: all curated worked examples match the model")
        return
    import struct

    def to_single(x):
        return struct.unpack("<f", struct.pack("<f", x))[0]

    def to_bits(x):
        return struct.unpack("<I", struct.pack("<f", x))[0]

    rng = random.Random(29325)
    m = Model()

    def last_level(emitted):
        return int(emitted[-1].split()[0], 16)

    lines = []
    lk = 0
    for group in (curated_rows(), io_sequence_rows(), datapath_rows()):
        g = expand(m, group, lk)
        lines += g
        lk = last_level(g)
    # random sweeps with independent arithmetic verification: for IEEE-mode
    # rows whose reference result is a normal (non-subnormal, non-inf)
    # single, the chip result must equal the IEEE-rounded value
    ops = [
        (0x3F800000, 0x40000000),
        (0x42F6E979, 0xC0400000),
        (0x3F000000, 0x3ECCCCCD),
        (0x4B000000, 0xC0400000),
        (0x3ECCCCCD, 0x3DCCCCCD),
        (0x4B7FFFFF, 0xBF000000),
    ]
    nrand = 4000
    ref_checked = 0
    ref_errs = []
    for n in range(nrand):
        op = rng.randrange(5)  # arithmetic ops for the reference check
        ieee = rng.getrandbits(1)
        mode = rng.randrange(4)
        proj = rng.getrandbits(1)
        if n % 3 == 2:
            rw, sw = rng.choice(ops)
            rw ^= rng.getrandbits(8)
        else:
            rw = rng.getrandbits(32)
            sw = rng.getrandbits(32)
        d = row(f"rand-{n}", rw, sw, op=op, rnd=mode, proj=proj,
                ieee=ieee)
        ref_word = None
        if ieee and op <= 4 and mode == 0:
            k_r, _, v_r = ieee_decode(rw)
            k_s, _, v_s = ieee_decode(sw)
            if k_r in ("norm", "zero") and k_s in ("norm", "zero"):
                ra = rw - (1 << 32) if rw >> 31 else rw
                fa = float(-v_r) if rw >> 31 else float(v_r)
                fb = float(-v_s) if sw >> 31 else float(v_s)
                if op == 0:
                    v = fa + fb
                elif op == 1:
                    v = fa - fb
                elif op == 2:
                    v = fa * fb
                elif op == 3:
                    v = 2.0 - fb
                else:
                    v = float(ra)
                try:
                    r = to_single(v)
                except OverflowError:
                    # |v| beyond the single range: the chip saturates to
                    # infinity; the reference declines to judge
                    r = None
                if r is not None:
                    bits = to_bits(r)
                    # judge only normal results (chip flushes subnormals
                    # and saturates to inf, unlike plain IEEE)
                    exp_field = (bits >> 23) & 0xFF
                    if exp_field not in (0, 0xFF):
                        ref_word = bits
        g = expand(m, [d], lk)
        lines += g
        lk = last_level(g)
        if ref_word is not None:
            last = int(g[-1].split()[17], 16)
            if last != ref_word:
                ref_errs.append(f"rand-{n}: F={last:#010x} "
                                f"ref={ref_word:#010x}")
            else:
                ref_checked += 1
    if ref_errs:
        for e in ref_errs[:12]:
            print("REF FAIL:", e)
        sys.exit(1)
    out_path.parent.mkdir(parents=True, exist_ok=True)
    out_path.write_text("\n".join(lines) + "\n")
    print(f"wrote {len(lines)} vectors ({ref_checked} independently "
          f"verified) to {out_path}")


if __name__ == "__main__":
    main()
