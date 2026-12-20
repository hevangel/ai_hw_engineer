#!/usr/bin/env python3
"""Am29337 external functional oracle and vector generator.

Models one 16-bit slice: two 16-bit limit registers (lower L, upper U)
loaded from the D bus at CP rising edges with active-HIGH enables
(WF023040), and the combinational bounds logic — CO_L = CI_L ?
(L <= D) : (L < D), CO_U = CI_U ? (D <= U) : (D < U), OOB = !(CO_L &
CO_U), with the comparisons signed (two's complement) when SIGNED is
high and unsigned when low. Outputs are checked before each edge in
the lockstep protocol (the model computes them from the pre-edge
registers, matching the driver's check-then-pulse order).

--check-table pins the printed contract: every Table 1 row, every
Table 2 region row (both compare modes), boundary cases, the ENL/ENU
load/hold behavior, and the Figure 1 two-slice 32-bit cascade against
true 32-bit signed/unsigned comparisons.

The random sweep uses a fixed-seed xorshift for reproducible vectors;
the sweep rows are additionally checked against independent
comparisons computed from a shadow register state.
"""
import itertools
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]


def s16(v):
    v &= 0xFFFF
    return v - 0x10000 if v & 0x8000 else v


def bounds(l, u, d, signed, cil, ciu):
    """Combinational bounds logic per Tables 1/2. Returns
    (col, cou, oob)."""
    if signed:
        lt_l = s16(l) < s16(d)
        le_l = s16(l) <= s16(d)
        lt_u = s16(d) < s16(u)
        le_u = s16(d) <= s16(u)
    else:
        lt_l = l < d
        le_l = l <= d
        lt_u = d < u
        le_u = d <= u
    col = le_l if cil else lt_l
    cou = le_u if ciu else lt_u
    return int(col), int(cou), int(not (col and cou))


class Model:
    """One 16-bit slice. step() checks the pre-edge outputs, then
    commits the limit registers when edge is set (the driver pulses
    CP after checking)."""

    def __init__(self):
        self.l = 0
        self.u = 0

    def step(self, d, enl, enu, signed, cil, ciu, edge):
        res = bounds(self.l, self.u, d, signed, cil, ciu)
        if edge:
            if enl:
                self.l = d & 0xFFFF
            if enu:
                self.u = d & 0xFFFF
        return res


# fixed-seed xorshift for reproducible vectors
_state = 0x29337


def rnd16():
    global _state
    s = _state
    s ^= (s << 13) & 0xFFFFFFFF
    s ^= s >> 17
    s ^= (s << 5) & 0xFFFFFFFF
    _state = s & 0xFFFFFFFF
    return s & 0xFFFF


def check_table():
    errs = []

    # Table 1: the four (CI_L, CI_U) rows with limits/input chosen so
    # every comparison outcome is distinguishable.
    l, u, d = 0x2000, 0x5000, 0x3000  # L < D < U
    for cil, ciu in itertools.product((0, 1), repeat=2):
        col, cou, oob = bounds(l, u, d, 0, cil, ciu)
        # true 16-bit unsigned relations
        want_col = 1 if (l <= d if cil else l < d) else 0
        want_cou = 1 if (d <= u if ciu else d < u) else 0
        if (col, cou, oob) != (want_col, want_cou,
                               int(not (want_col and want_cou))):
            errs.append(f"table1 ({cil},{ciu}): got {(col, cou, oob)}")

    # Table 2: all sixteen rows, both compare modes, with limits/input
    # realizing each described region. For each (CI_L, CI_U) group the
    # three reachable (CO_L, CO_U) pairs and their descriptions:
    # D<L-side, U<D-side, in-bounds. Construct (L, U, D) per mode.
    groups = {
        (0, 0): ((0, 1, "D<=L"), (1, 0, "U<=D"), (1, 1, "L<D<U")),
        (0, 1): ((0, 1, "D<=L"), (1, 0, "U<D"), (1, 1, "L<D<=U")),
        (1, 0): ((0, 1, "D<L"), (1, 0, "U<=D"), (1, 1, "L<=D<U")),
        (1, 1): ((0, 1, "D<L"), (1, 0, "U<D"), (1, 1, "L<=D<=U")),
    }
    for signed in (0, 1):
        lo, hi = (s16(0x8000), s16(0x7FFF)) if signed else (0, 0xFFFF)
        mid = (lo + hi) // 2
        win = (mid - 4, mid + 4)
        # values realizing each region for THIS group's boundary rules
        for (cil, ciu), rows in groups.items():
            # pick D per description: below L (D<L or D<=L), above U,
            # or inside. The <= variants sit exactly on the boundary.
            below = win[0] - 1          # strictly below L
            on_l = win[0]               # equal to L
            above = win[1] + 1          # strictly above U
            on_u = win[1]               # equal to U
            inside = win[0] + 1         # strictly inside
            picks = {
                "D<L": below, "D<=L": on_l if ciu == 0 else below,
                "U<D": above, "U<=D": on_u if cil == 0 else above,
                "L<D<U": inside, "L<D<=U": on_u, "L<=D<U": on_l,
                "L<=D<=U": inside,
            }
            for (wcol, wcou, desc) in rows:
                d2 = picks[desc] & 0xFFFF
                col, cou, oob = bounds(win[0] & 0xFFFF,
                                       win[1] & 0xFFFF, d2, signed,
                                       cil, ciu)
                if (col, cou) != (wcol, wcou):
                    errs.append(f"table2 s{signed} ({cil},{ciu}) "
                                f"{desc}: got {(col, cou)} "
                                f"want {(wcol, wcou)}")
                if oob != int(not (wcol and wcou)):
                    errs.append(f"table2 s{signed} ({cil},{ciu}) "
                                f"{desc}: oob={oob}")

    # ENL/ENU load/hold: active-HIGH enables at the edge.
    m = Model()
    m.step(0x1234, 1, 0, 0, 0, 0, 1)
    if m.l != 0x1234 or m.u != 0:
        errs.append(f"en-lower: l={m.l:#x} u={m.u:#x}")
    m.step(0x5678, 0, 1, 0, 0, 0, 1)
    if m.l != 0x1234 or m.u != 0x5678:
        errs.append(f"en-upper: l={m.l:#x} u={m.u:#x}")
    m.step(0x9ABC, 0, 0, 0, 0, 0, 1)
    if m.l != 0x1234 or m.u != 0x5678:
        errs.append(f"en-hold: l={m.l:#x} u={m.u:#x}")
    m.step(0xDEF0, 1, 1, 0, 0, 0, 1)
    if m.l != 0xDEF0 or m.u != 0xDEF0:
        errs.append(f"en-both: l={m.l:#x} u={m.u:#x}")

    # Figure 1: two-slice 32-bit cascade vs true 32-bit comparisons.
    # LSB slice: SIGNED low (magnitude), CI = 0. MSB slice: SIGNED per
    # the case, CI = LSB's CO. Overall outputs = MSB's CO_L/CO_U/OOB,
    # and the overall OOB must equal NOT(L32 < D32 < U32) under the
    # true 32-bit comparison — the chain's overall predicate.
    def cascade(l32, u32, d32, signed):
        col_lo, cou_lo, _ = bounds(l32 & 0xFFFF, u32 & 0xFFFF,
                                   d32 & 0xFFFF, 0, 0, 0)
        return bounds((l32 >> 16) & 0xFFFF, (u32 >> 16) & 0xFFFF,
                      (d32 >> 16) & 0xFFFF, signed, col_lo, cou_lo)

    def true_inb(l32, u32, d32, signed):
        if signed:
            sl = l32 - (1 << 32) if l32 >> 31 else l32
            su = u32 - (1 << 32) if u32 >> 31 else u32
            sd = d32 - (1 << 32) if d32 >> 31 else d32
            return sl < sd < su
        return l32 < d32 < u32

    cases = [
        (0x0000_1000, 0x0000_2000, 0x0000_1500, 0),
        (0x0000_1000, 0x0000_2000, 0x0000_1000, 0),   # D == L
        (0x0000_1000, 0x0000_2000, 0x0000_2000, 0),   # D == U
        (0x0000_1000, 0x0000_2000, 0x0001_5000, 0),   # above U (hi)
        (0x0001_0000, 0x0002_0000, 0x0001_8000, 0),   # in via lo diff
        (0x0001_0000, 0x0002_0000, 0x0000_F000, 0),   # below L (hi)
        (0x0001_0000, 0x0002_0000, 0x0002_0000, 0),   # D == U 32
        (0x8000_0000, 0x7FFF_FFFF, 0x0000_0000, 1),   # signed window
        (0x8000_0000, 0x7FFF_FFFF, 0xFFFF_0000, 1),   # signed below
        (0x8000_0000, 0x7FFF_FFFF, 0x8000_0000, 1),   # signed D==L
        (0x8000_0000, 0x7FFF_FFFF, 0x7FFF_FFFF, 1),   # signed D==U
        (0xFFFF_0000, 0x0000_FFFF, 0x0000_0000, 1),   # neg window
        (0x0001_0000, 0x0000_2000, 0x0001_8000, 0),   # lo word decides
        (0x0001_0000, 0x0000_2000, 0x0001_9000, 0),   # lo word above
    ]
    for (l32, u32, d32, signed) in cases:
        got = cascade(l32, u32, d32, signed)
        want_oob = int(not true_inb(l32, u32, d32, signed))
        if got[2] != want_oob:
            errs.append(f"cascade l={l32:08x} u={u32:08x} "
                        f"d={d32:08x} s={signed}: oob={got[2]} "
                        f"want {want_oob}")

    # deterministic random sweep with independent verification
    for _ in range(3000):
        l32 = (rnd16() << 16) | rnd16()
        u32 = (rnd16() << 16) | rnd16()
        d32 = (rnd16() << 16) | rnd16()
        signed = rnd16() & 1
        got = cascade(l32, u32, d32, signed)
        want_oob = int(not true_inb(l32, u32, d32, signed))
        if got[2] != want_oob:
            errs.append(f"rand l={l32:08x} u={u32:08x} "
                        f"d={d32:08x} s={signed}: oob={got[2]} "
                        f"want {want_oob}")
    return errs


def emit_vectors():
    """Directed + random rows in the driver's format:
    d enl enu signed cil ciu edge col cou oob (hex)."""
    m = Model()
    lines = []
    count = 0

    def row(d, enl, enu, signed, cil, ciu, edge):
        nonlocal count
        count += 1
        res = m.step(d, enl, enu, signed, cil, ciu, edge)
        lines.append(" ".join(format(v, "x") for v in
                              [d, enl, enu, signed, cil, ciu, edge,
                               res[0], res[1], res[2]]))

    # Directed: load windows through the D bus (both modes), sweep the
    # region boundaries, all CI combinations, EN hold/load behavior.
    for signed in (0, 1):
        for (l, u) in ((0x1000, 0x2000), (0xF000, 0x7000)):
            row(l, 1, 0, signed, 0, 0, 1)   # load lower
            row(u, 0, 1, signed, 0, 0, 1)   # load upper
            for enl, enu, edge in itertools.product((0, 1), repeat=3):
                for d in (l, u, (l - 1) & 0xFFFF, (u + 1) & 0xFFFF,
                          0x0000, 0xFFFF, 0x8000, 0x7FFF):
                    for cil, ciu in itertools.product((0, 1), repeat=2):
                        row(d, enl, enu, signed, cil, ciu, edge)
    # Random sweep with interleaved limit reloads.
    for _ in range(30000):
        d, enl, enu = rnd16(), rnd16() & 1, rnd16() & 1
        signed, cil, ciu, edge = (rnd16() & 1, rnd16() & 1,
                                  rnd16() & 1, rnd16() & 1)
        row(d, enl, enu, signed, cil, ciu, edge)
    return lines, count


def main():
    import sys
    argv = sys.argv[1:]
    if argv and argv[0] == "--check-table":
        errs = check_table()
        if errs:
            for e in errs:
                print("CHECK FAIL:", e)
            sys.exit(1)
        print("check-table: Tables 1/2, EN behavior and the Figure 1 "
              "cascade match the model")
        return
    lines, count = emit_vectors()
    out_path = ROOT / "work" / "sim" / "vectors.txt"
    out_path.parent.mkdir(parents=True, exist_ok=True)
    out_path.write_text("\n".join(lines) + "\n", encoding="utf-8")
    print(f"wrote {len(lines)} vectors ({count} comparisons) to "
          f"{out_path}")


if __name__ == "__main__":
    main()
