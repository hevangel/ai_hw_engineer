#!/usr/bin/env python3
"""Am29027 ALU-level differential vectors.

Drives the reference ALU (generate_oracle.Accelerator.run_operation) with
random instruction words, mode registers, register-file contents and
precision bits, and writes one line per case:

    instr mode pw qw tw pp qp tp tov tov_w tov_p word single flags exc

All values are hex. `instr` and `mode` are in the RTL packed-struct member
order of instr_t / modealu_t, so the harness drives the ALU ports
directly. `word` is the 64-bit result register, `single` the result
precision (1 = 32-bit), `flags` the F6..F0 flag word and `exc` the
{Z,X,U,V,R,I} status-report vector read from the Table 11 row.
`tov`/`tov_w`/`tov_p` select the MAC T-override port.

The stimulus is biased toward boundary conditions: special operands
(zeroes, infinities, NaNs, reserved operands, denormals), minimum and
maximum exponents, exact powers of the radix, halfway significands, every
rounding mode and format, the operand-mux constants, both precisions of
every operand, and shift amounts around the valid range.
"""
import argparse
import os
import random
import sys
from types import SimpleNamespace

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import generate_oracle as go

FP_COS = list(range(0, 13))
INT_COS = list(range(0, 8)) + list(range(16, 22))
SHIFT_COS = (0b10011, 0b10100, 0b10101)

# Sign-change controls (SIP, SIQ, SIT, SIF) per (IF, CO), from datasheet
# Tables 9 and 10. Each row is one valid combination; None marks a
# Variable field (arbitrary sign change) or a Don't-care field ("does not
# affect the operation or its result"), both randomized by the generator.
# Keyed by IF; (None, CO) matches either IF value.
SIGN_COMBOS = {
    # None fields are functional (input/output sign blocks) and are
    # randomized; pinned fields are Don't-care per Table 9/10 and keep
    # the directed value. F'=P (both families), Compare and the int
    # F=P/P+T/Max/Min rows randomize every functional field so the
    # differential exercises the block wiring, not only the directed
    # Table 9 combinations.
    (0, 0): [(None, None, None, None)],                    # F' = P'
    (0, 1): [(None, None, None, None)],                    # F' = P' + T'
    (0, 2): [(None, None, None, None)],                    # F' = P' x Q'
    (0, 3): [(None, None, None, 0)],                       # Compare P, T
    (0, 4): [(None, None, None, None)],                    # Max P,T
    (0, 5): [(None, None, None, None)],                    # Min P,T
    (0, 6): [(None, None, 0, 0)],                          # Convert T to Int
    (0, 7): [(None, 0, 0, 0)],                             # Scale T to Int
    (0, 8): [(None, None, None, None)],                    # (P' x Q') + T'
    (0, 9): [(None, None, 0, 0)],                          # Round T
    (0, 10): [(None, None, None, 0)],                      # Reciprocal Seed
    (0, 11): [(None, None, 0, 0)],                         # Conv T to Alt
    (0, 12): [(None, None, 0, 0)],                         # Conv T from Alt
    (1, 0): [(None, None, 0, None)],                       # F = P
    (1, 1): [(None, None, None, None)],                    # F = P + T
    (1, 2): [(0, 0, None, 0)],                             # P x Q
    (1, 3): [(None, None, None, 0)],                       # Compare P, T
    (1, 4): [(None, None, None, None)],                    # Max P,T
    (1, 5): [(None, None, None, None)],                    # Min P,T
    (1, 6): [(None, None, 0, 0)],                          # Convert T to FP
    (1, 7): [(None, 0, 0, 0)],                             # Scale T to FP
    (1, 16): [(None, None, None, None)],                   # OR
    (1, 17): [(None, None, None, None)],                   # AND
    (1, 18): [(None, None, None, None)],                   # XOR
    (1, 19): [(0, 0, None, 0)],                            # Shift logical
    (1, 20): [(0, 0, None, 0)],                            # Shift arithmetic
    (1, 21): [(0, 0, 0, 0)],                               # Funnel shift
    (None, 24): [(None, None, None, None)],                # MOVE P
}


def rand_signs(rnd, if_, co, sign0):
    """A valid (SIP, SIQ, SIT, SIF) for the operation. With sign0 every
    Don't-care/Variable field is 00 and the first Table 9 row is used."""
    rows = SIGN_COMBOS.get((if_, co), SIGN_COMBOS.get((None, co)))
    if rows is None:
        return 0, 0, 0, 0
    row = rows[0] if sign0 else rnd.choice(rows)
    return tuple(v if v is not None else (0 if sign0 else rnd.randrange(4))
                 for v in row)


def rand_mux(rnd, cfg):
    r = rnd.randrange(10)
    if r < 3:
        return 0                      # Register R
    if r < 5:
        return 1                      # Register S
    if r < 8:
        return 8 + rnd.randrange(8)   # RF0-RF7
    return 2 + rnd.randrange(6)       # on-chip constants


def rand_instr(rnd, cfg):
    if cfg.cos:
        co = rnd.choice(cfg.cos)
        if_ = cfg.if_ if cfg.if_ is not None else (0 if co in FP_COS and co != 24 else 1)
        if co == 24:
            if_ = cfg.if_ if cfg.if_ is not None else rnd.randrange(2)
    else:
        u = rnd.random()
        if u < 0.03:
            co, if_ = 24, (cfg.if_ if cfg.if_ is not None else rnd.randrange(2))
        elif u < 0.63 and cfg.if_ in (None, 0):
            co, if_ = rnd.choice(FP_COS), 0
        else:
            co, if_ = rnd.choice(INT_COS), 1
    sip, siq, sit, sif = rand_signs(rnd, if_, co, cfg.sign0)
    w = co | (if_ << 5)
    prec = (0,) if cfg.double else range(2)
    w |= sif << 6             # SIF
    w |= sit << 8             # SIT
    w |= siq << 10            # SIQ
    w |= sip << 12            # SIP
    w |= rnd.choice(prec) << 14          # RPR
    w |= rnd.choice(prec) << 15          # IPR
    w |= rand_mux(rnd, cfg) << 16        # TMS
    w |= rand_mux(rnd, cfg) << 20        # QMS
    w |= rand_mux(rnd, cfg) << 24        # PMS
    w |= rnd.randrange(8) << 28          # RFS
    w |= rnd.randrange(2) << 31          # RF
    return w


def rand_mode(rnd, cfg):
    """Random mode-register word: every rounding mode, multiply form,
    IEEE TRP/SU/SAT/AP, IBM BU/BS, alternate and primary formats. The
    --plain stimulus keeps the format-dependent mode bits at zero."""
    def bit(pos, force0=False):
        return 0 if (cfg.plain or force0) else rnd.randrange(2) << pos

    w = 0
    w |= (0 if cfg.plain else rnd.randrange(6)) << 14     # RMS
    w |= (0 if cfg.plain else rnd.randrange(4)) << 12     # MF
    w |= bit(11)                                          # MS
    w |= bit(9)                                           # BU
    w |= bit(8)                                           # BS
    w |= bit(7)                                           # SU
    w |= bit(6)                                           # TRP
    w |= bit(5)                                           # AP
    w |= bit(4)                                           # SAT
    w |= rnd.choice(cfg.aff) << 2                         # AFF
    w |= rnd.choice(cfg.pff)                              # PFF
    return w


def rand_fp_word(rnd, pff, single):
    """64-bit register word holding an FP operand in the PFF format at the
    given precision (a single field sits in the high half; the low half is
    a don't-care and is randomized)."""
    fmt = go.fmt_for(pff, single)
    eb, fb = go.fmt_expbits(fmt), go.fmt_fracbits(fmt)
    emax = (1 << eb) - 1
    pick = rnd.randrange(14)
    if pick == 0:
        e, f = 0, 0
    elif pick == 1:
        e, f = emax, rnd.getrandbits(fb)
    elif pick == 2:
        e, f = emax, 0
    elif pick == 3:
        e, f = 0, rnd.getrandbits(fb)
    elif pick == 4:
        e, f = rnd.choice([1, 2, 3, emax - 2, emax - 1]), rnd.getrandbits(fb)
    elif pick == 5:
        e, f = rnd.choice([1, 2, emax - 1]), 0
    elif pick == 6:
        # exact power of the radix (1.0 IEEE/DEC, 0.1 IBM)
        e, f = rnd.choice([2, 3, emax - 1]), 1 << (fb - 1 if go.fp_is_ibm(fmt) else 0)
    elif pick == 7:
        # halfway significand: exactly representable + 1/2 ulp
        base = rnd.getrandbits(fb - 1) << 1
        e, f = rnd.randrange(1, emax), base | 1
    elif pick == 8:
        # one ulp either side of a halfway significand
        base = (rnd.getrandbits(fb - 2) << 2) | 1
        e, f = rnd.randrange(1, emax), base | (rnd.randrange(2) << 1)
    elif pick == 9:
        e, f = rnd.choice([1, emax - 1]), (1 << (fb - 1)) | rnd.getrandbits(fb - 1)
    elif pick == 10 and eb > 4:
        e, f = 1 << (eb - 1), rnd.getrandbits(fb)      # mid-range exponent
    else:
        e, f = rnd.randrange(emax + 1), rnd.getrandbits(fb)
    field = (rnd.randrange(2) << (eb + fb)) | (e << fb) | f
    if single:
        return (field << 32) | rnd.getrandbits(32)
    return field


def rand_int_word(rnd, single):
    bits = 32 if single else 64
    pick = rnd.randrange(12)
    if pick == 0:
        v = rnd.getrandbits(bits)
    elif pick == 1:
        v = 0
    elif pick == 2:
        v = rnd.randrange(-8, 9)
    elif pick == 3:
        v = rnd.choice([1, -1, 2, -2, 3, -3])
    elif pick == 4:
        v = rnd.choice([1 << k for k in range(bits)])
    elif pick == 5:
        v = (1 << (bits - 1)) - rnd.randrange(4)
    elif pick == 6:
        v = -(1 << (bits - 1)) + rnd.randrange(4)
    elif pick == 7:
        v = rnd.getrandbits(bits) >> rnd.randrange(bits // 2)
    elif pick == 8:
        v = rnd.getrandbits(bits // 2) * rnd.choice([1, -1])
    elif pick == 9:
        v = rnd.choice([0x40000000, 0xC0000000, 0x7FFFFF80, 0x80000000,
                        0x3F800000, 0xBF800000]) * rnd.choice([1, 1 << 32])
    elif pick == 10:
        v = rnd.getrandbits(bits) & rnd.getrandbits(bits)
    else:
        v = rnd.randrange(-70, 71)
    return v & go.MASK64


def instr_struct(w):
    """Instruction word -> instr_t member order (co if sip siq sit sif ipr
    rpr pms qms tms rf rfs, MSB first)."""
    i = go.Instr(w)
    return ((i.CO << 27) | (i.IF << 26) | (i.SIP << 24) | (i.SIQ << 22) |
            (i.SIT << 20) | (i.SIF << 18) | (i.IPR << 17) | (i.RPR << 16) |
            (i.PMS << 12) | (i.QMS << 8) | (i.TMS << 4) | (i.RF << 3) | i.RFS)


def mode_struct(m):
    """Mode fields -> modealu_t member order (rms mf ms bu bs su trp ap sat
    aff pff, MSB first)."""
    return ((m['RMS'] << 13) | (m['MF'] << 11) | (m['MS'] << 10) |
            (m['BU'] << 9) | (m['BS'] << 8) | (m['SU'] << 7) |
            (m['TRP'] << 6) | (m['AP'] << 5) | (m['SAT'] << 4) |
            (m['AFF'] << 2) | m['PFF'])


def exc_of(acc, inst, fw):
    """{Z,X,U,V,R,I} from the Table 11 row (the status-report vector)."""
    fl = acc.flags_of_word(fw, inst)
    return ((fl.get('Z', 0) << 5) | (fl.get('X', 0) << 4) |
            (fl.get('U', 0) << 3) | (fl.get('V', 0) << 2) |
            (fl.get('R', 0) << 1) | fl.get('I', 0))


def parse_list(text, default):
    """Comma-separated ints (any base) -> list, or the default."""
    if not text:
        return list(default)
    return [int(x, 0) for x in text.split(',')]


def gen_alu_vectors(count, seed, cfg):
    rnd = random.Random(seed)
    acc = go.Accelerator()
    out, skipped = [], 0
    while len(out) < count:
        iw = rand_instr(rnd, cfg)
        inst = go.Instr(iw)
        acc.set_mode_word(rand_mode(rnd, cfg))
        is_int = inst.IF == 1
        acc.prec = 0 if cfg.double else rnd.getrandbits(8)

        def word_for(sel):
            """Register word behind a mux select."""
            if sel < 2:
                single = bool(inst.IPR)
            else:
                single = bool((acc.prec >> (sel - 8)) & 1)
            if is_int:
                if inst.CO in SHIFT_COS and sel == inst.TMS and rnd.random() < 0.9:
                    v = rnd.randrange(-70, 71)
                    return v & (go.MASK32 if single else go.MASK64)
                return rand_int_word(rnd, single)
            return rand_fp_word(rnd, acc.mode['PFF'], single)

        acc.R = word_for(0)
        acc.S = word_for(1)
        for n in range(8):
            acc.RF[n] = word_for(8 + n)

        def fetch(sel, prec_ipr, fp_operand=False):
            if sel == 0:
                return acc.R, prec_ipr
            if sel == 1:
                return acc.S, prec_ipr
            if sel >= 8:
                return acc.RF[sel - 8], (acc.prec >> (sel - 8)) & 1
            # Q of "Scale T to Floating-Point by Q" is a floating-point
            # operand (FP constants) although the instruction is integer
            return acc.const_word(sel, is_int and not fp_operand), 0

        pw, pp = fetch(inst.PMS, inst.IPR)
        qw, qp = fetch(inst.QMS, inst.IPR, is_int and inst.CO == 0b00111)
        tw, tp = fetch(inst.TMS, inst.IPR)
        tov = 1 if (inst.CO == 8 and not is_int and rnd.random() < 0.5) else 0
        tov_w = rand_fp_word(rnd, acc.mode['PFF'], bool(rnd.randrange(2))) if tov else 0
        tov_p = rnd.randrange(2) if tov else 0
        try:
            word, single, fw = acc.run_operation(
                inst, tov_w if tov else None, tov_p if tov else None)
        except Exception:          # reference model undefined: not a vector
            skipped += 1
            continue
        out.append('%08x %04x %016x %016x %016x %d %d %d %d %016x %d %016x %d %02x %02x' % (
            instr_struct(iw), mode_struct(acc.mode), pw, qw, tw, pp, qp, tp,
            tov, tov_w, tov_p, word, single, fw, exc_of(acc, inst, fw)))
    if skipped:
        sys.stderr.write('skipped %d undefined reference cases\n' % skipped)
    return out


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('--count', type=int, default=40000)
    ap.add_argument('--seed', type=lambda x: int(x, 0), default=0x29027)
    # stimulus narrowing (for triage; the regression gate uses the default)
    ap.add_argument('--co', help='comma-separated core operations only')
    ap.add_argument('--if', dest='if_', type=int, choices=(0, 1),
                    help='integer (1) or floating-point (0) only')
    ap.add_argument('--pff', help='comma-separated PFF codes (0-3)')
    ap.add_argument('--aff', help='comma-separated AFF codes (0-3)')
    ap.add_argument('--plain', action='store_true',
                    help='nearest rounding and every format-dependent mode bit Low')
    ap.add_argument('--double', action='store_true',
                    help='double precision only (IPR=RPR=0, register-file bits 0)')
    ap.add_argument('--sign0', action='store_true',
                    help='all sign-change selects 00')
    args = ap.parse_args()
    cfg = SimpleNamespace(
        cos=parse_list(args.co, ()), if_=args.if_,
        pff=parse_list(args.pff, range(4)), aff=parse_list(args.aff, range(4)),
        plain=args.plain, double=args.double, sign0=args.sign0)
    for line in gen_alu_vectors(args.count, args.seed, cfg):
        print(line)


if __name__ == '__main__':
    main()
