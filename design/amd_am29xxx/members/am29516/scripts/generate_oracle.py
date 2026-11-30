#!/usr/bin/env python3
"""Am29516 external functional oracle and vector generator.

Models the independent-clock variant: input registers X (with X_M) and
Y (with Y_M) clocked by CLKX/CLKY, the RND control register clocked by
CLKX OR CLKY, the combinational multiply/format-adjust/round path, and
the MSP/LSP output registers clocked by CLKM/CLK L with FT
feedthrough. Port behavior: the product port presents MSP (MSPSEL LOW)
or LSP (HIGH) under OEP; the Y port drives the LSP under OEL.

--check-table pins the datasheet contract: the multiply modes (TC x TC,
unsigned x unsigned, mixed, the -2^15 x -2^15 case), the FA transform
with the ( -1) x (-1) footnote, rounding with format-adjust-before-
round, FT feedthrough, the port mux/enable behavior, and the register
commit rules (independent clocks, RND from either input clock).

Random rows are verified against exact Python integer arithmetic, never
against the model itself. Outputs are checked after each vector line's
clock transitions (post-edge view).
"""

M32 = 0xFFFFFFFF


def mult32(x, xm, y, ym):
    """Exact 32-bit product per the mode controls."""
    if xm and ym:
        sx = x - 0x10000 if x & 0x8000 else x
        sy = y - 0x10000 if y & 0x8000 else y
        return (sx * sy) & M32
    if xm:
        sx = x - 0x10000 if x & 0x8000 else x
        return (sx * y) & M32
    if ym:
        sy = y - 0x10000 if y & 0x8000 else y
        return (x * sy) & M32
    return (x * y) & M32


def fa_round(p32, fa, rnd):
    """Format adjust then round. FA=1: full 32-bit product. FA=0:
    MSP = P32[30:15], LSP = {P32[31], P32[14:0]}; then RND adds
    0x8000."""
    if fa:
        shifted = p32
    else:
        # MSP = P32[30:15]; LSP = {P32[31], P32[14:0]}
        shifted = (((p32 >> 15) & 0xFFFF) << 16) | ((p32 >> 31) << 15) \
            | (p32 & 0x7FFF)
        shifted &= M32
    return (shifted + (0x8000 if rnd else 0)) & M32


def comb(x, xm, y, ym, rnd_q, fa):
    msp_c, lsp_c = divmod(fa_round(mult32(x, xm, y, ym), fa, rnd_q),
                          0x10000)
    return msp_c, lsp_c


class Model:
    """Am29516: four independent clocks. step(v) applies one clock-state
    line: every clock that rises (vs the previous line) commits its
    register; outputs are the post-edge view."""

    def __init__(self):
        self.x = 0
        self.xm = 0
        self.y = 0
        self.ym = 0
        self.rnd = 0
        self.msp = 0
        self.lsp = 0
        self.prev = (0, 0, 0, 0)

    def step(self, v):
        # rising edges commit (the registers sample the pre-edge comb
        # values computed from the register state before any edge).
        # The RND control register is clocked by the OR gate of CLKX
        # and CLKY (block diagram), so it captures only when the OR
        # output rises — a CLKY rise while CLKX is still HIGH produces
        # no OR edge and no RND capture.
        clkx, clky, clkm, clkl = (v["clkx"], v["clky"], v["clkm"],
                                  v["clkl"])
        p = self.prev
        msp_c0, lsp_c0 = comb(self.x, self.xm, self.y, self.ym,
                              self.rnd, v["fa"])
        or_old = p[0] | p[1]
        or_new = clkx | clky
        if not p[0] and clkx:
            self.x = v["x"] & 0xFFFF
            self.xm = v["xm"] & 1
        if not p[1] and clky:
            self.y = v["y"] & 0xFFFF
            self.ym = v["ym"] & 1
        if not or_old and or_new:
            self.rnd = v["rnd"] & 1
        if not p[2] and clkm:
            self.msp = msp_c0
        if not p[3] and clkl:
            self.lsp = lsp_c0
        self.prev = (clkx, clky, clkm, clkl)

        # post-edge combinational view
        msp_c2, lsp_c2 = comb(self.x, self.xm, self.y, self.ym,
                              self.rnd, v["fa"])
        msp_vis = msp_c2 if v["ft"] else self.msp
        lsp_vis = lsp_c2 if v["ft"] else self.lsp
        p_port = lsp_vis if v["msp_sel"] else msp_vis
        p_oe = 0 if v["oep"] else 1
        y_oe = 0 if v["oel"] else 1
        y_out = lsp_vis if y_oe else 0
        return dict(p_port=p_port if p_oe else 0, p_oe=p_oe,
                    y_out=y_out, y_oe=y_oe,
                    msp_vis=msp_vis, lsp_vis=lsp_vis,
                    msp_c=msp_c2, lsp_c=lsp_c2)


# ------------------------------------------------------------------
# Vector infrastructure
# ------------------------------------------------------------------

INPUT_KEYS = ("x", "y", "xm", "ym", "rnd", "fa", "ft", "msp_sel",
              "oep", "oel", "clkx", "clky", "clkm", "clkl")


def row(name, **kw):
    d = dict(name=name, x=0, y=0, xm=0, ym=0, rnd=0, fa=1, ft=0,
             msp_sel=0, oep=1, oel=1, clkx=0, clky=0, clkm=0, clkl=0)
    d.update(kw)
    return d


def vector_line(d, exp):
    vals = [d[k] for k in INPUT_KEYS]
    vals += [exp["p_port"], exp["p_oe"], exp["y_out"], exp["y_oe"]]
    return " ".join(f"{v:x}" for v in vals)


def expand(model, rows):
    """Emit one line per clock-state; the model tracks the previous
    state so rising edges commit. Every line is checked post-edge."""
    lines = []
    for d in rows:
        out = model.step(d)
        lines.append(vector_line(d, out))
    return lines


# ------------------------------------------------------------------
# Transcription guard
# ------------------------------------------------------------------

def check_table():
    errs = []

    def expect(tag, got, want):
        if got != want:
            errs.append(f"{tag}: got {got:#x} want {want:#x}")

    # Multiply modes (FA=1, no rounding)
    expect("tc-tc 1x1", mult32(1, 1, 1, 1), 1)
    expect("tc-tc -1x-1", mult32(0xFFFF, 1, 0xFFFF, 1), 1)
    expect("tc-tc -32768x-32768", mult32(0x8000, 1, 0x8000, 1),
           0x40000000)
    expect("tc-tc -32768x32767", mult32(0x8000, 1, 0x7FFF, 1),
           (-(1 << 15) * ((1 << 15) - 1)) & M32)
    expect("tc-tc -1x1", mult32(0xFFFF, 1, 1, 1), (0xFFFFFFFF))
    expect("un-un max", mult32(0xFFFF, 0, 0xFFFF, 0), 0xFFFE0001)
    expect("un-un 1", mult32(1, 0, 1, 0), 1)
    expect("mixed x-tc y-un", mult32(0x8000, 1, 0xFFFF, 0),
           (-(1 << 15) * 0xFFFF) & M32)
    expect("mixed x-un y-tc", mult32(0xFFFF, 0, 0x8000, 1),
           (0xFFFF * -(1 << 15)) & M32)
    expect("tc-tc 0x", mult32(0, 1, 0x7FFF, 1), 0)

    # FA transform: ( -1) x (-1) overflow footnote
    msp_c, lsp_c = comb(0x8000, 1, 0x8000, 1, 0, 0)
    expect("fa0 overflow msp", msp_c, 0x8000)   # reads -1.0
    expect("fa0 overflow lsp", lsp_c, 0x0000)
    msp_c, lsp_c = comb(0x8000, 1, 0x8000, 1, 0, 1)
    expect("fa1 overflow msp", msp_c, 0x4000)
    expect("fa1 overflow lsp", lsp_c, 0x0000)
    # FA=0 doubling: 3 x 5 = 15 -> FA1 P32=0x2D; FA0 MSP = P32[30:15]=0,
    # LSP = {P32[31]=0, P32[14:0]} = 0x2D
    msp_c, lsp_c = comb(3, 0, 5, 0, 0, 0)
    expect("fa0 small msp", msp_c, 0x0000)
    expect("fa0 small lsp", lsp_c, 0xF)

    # Rounding: RND adds 0x8000 to the LSP MSB, carrying into the MSP.
    p = 0x0001_8000
    msp_c, lsp_c = divmod(fa_round(p, 1, 1), 0x10000)
    expect("rnd carry msp", msp_c, 0x0002)
    expect("rnd carry lsp", lsp_c, 0x0000)
    msp_c, lsp_c = divmod(fa_round(p, 1, 0), 0x10000)
    expect("no-rnd msp", msp_c, 0x0001)
    # FA=0 then round: the round add carries out of the LSP MSB into
    # the MSP LSB when the low product bits are large enough.
    p = 0x0000_C000  # FA0: MSP = P32[30:15] = 0x0001; LSP = {0, 0x4000}
    msp_c, lsp_c = divmod(fa_round(p, 0, 1), 0x10000)
    expect("fa0 rnd lsp", lsp_c, 0xC000)
    expect("fa0 rnd msp", msp_c, 0x0001)

    # Register commit rules on the Model. RND captures on a CLKX|CLKY
    # OR-gate edge only (an input clock rising while the other is
    # still HIGH produces no OR edge and no RND capture).
    m = Model()
    m.step(dict(row("idle0")))
    out = m.step(dict(row("ld-x", x=0x1234, xm=1, clkx=1)))
    if m.x != 0x1234 or m.xm != 1 or m.rnd != 0:
        errs.append(f"ld-x: x={m.x:#x} xm={m.xm} rnd={m.rnd}")
    out = m.step(dict(row("hold", x=0x9999, clkx=1)))
    if m.x != 0x1234:
        errs.append(f"hold-x: x={m.x:#x}")
    m.step(dict(row("idle1")))
    out = m.step(dict(row("ld-y", y=0x4321, ym=1, rnd=1, clky=1)))
    if m.y != 0x4321 or m.ym != 1 or m.rnd != 1:
        errs.append(f"ld-y: y={m.y:#x} ym={m.ym} rnd={m.rnd}")
    m.step(dict(row("idle2")))
    out = m.step(dict(row("rnd-via-clkx", x=7, rnd=0, clkx=1)))
    if m.rnd != 0:
        errs.append(f"rnd-clkx: rnd={m.rnd}")
    # OR-gate subtlety: CLKY rising while CLKX stays HIGH produces no
    # OR edge — RND is not captured (keeps its previous value) while Y
    # still loads. rnd_i differs from the held value so the check can
    # tell capture from hold.
    m.step(dict(row("idle3")))
    m.step(dict(row("clkx-hold", x=1, rnd=1, clkx=1)))
    out = m.step(dict(row("clky-under-clkx", y=0x5555, ym=0, rnd=0,
                          clkx=1, clky=1)))
    if m.y != 0x5555:
        errs.append(f"clky-under: y={m.y:#x}")
    if m.rnd != 1:
        errs.append(f"clky-under: rnd={m.rnd} want 1 (not captured)")
    out = m.step(dict(row("commit-msp", clkm=1, fa=1)))
    if m.msp != out["msp_c"]:
        errs.append(f"commit-msp: msp={m.msp:#x}")
    out = m.step(dict(row("commit-lsp", clkl=1, fa=1)))
    if m.lsp != out["lsp_c"]:
        errs.append(f"commit-lsp: lsp={m.lsp:#x}")

    # Port behavior: MSPSEL/OEP/OEL.
    m = Model()
    m.step(dict(row("seed", x=0x0006, xm=0, clkx=1)))
    m.step(dict(row("seed2", y=0x000B, ym=0, clky=1)))
    m.step(dict(row("cap", clkm=1, clkl=1, fa=1)))
    out = m.step(dict(row("p-msp", msp_sel=0, oep=0, fa=1)))
    expect("port msp", out["p_port"], 0x0000)
    out = m.step(dict(row("p-lsp", msp_sel=1, oep=0, fa=1)))
    expect("port lsp", out["p_port"], 0x0042)
    out = m.step(dict(row("p-off", oep=1)))
    if out["p_oe"] != 0:
        errs.append("p-off: driven")
    out = m.step(dict(row("y-lsp", oel=0, fa=1)))
    if out["y_oe"] != 1 or out["y_out"] != 0x0042:
        errs.append(f"y-lsp: oe={out['y_oe']} y={out['y_out']:#x}")

    # FT feedthrough: outputs track the live path without clocking.
    m = Model()
    m.step(dict(row("ft-load", x=9, xm=0, clkx=1)))
    m.step(dict(row("ft-load2", y=0x11, ym=0, clky=1)))
    out = m.step(dict(row("ft-on", ft=1, fa=1)))
    if out["msp_vis"] != 0x00 or out["lsp_vis"] != 0x99:
        errs.append(f"ft: msp={out['msp_vis']:#x} "
                    f"lsp={out['lsp_vis']:#x}")
    out = m.step(dict(row("ft-clkm", clkm=1, clkl=1, ft=1, fa=1)))
    out = m.step(dict(row("ft-off", ft=0, fa=1)))
    if out["msp_vis"] != 0x00 or out["lsp_vis"] != 0x99:
        errs.append(f"post-ft: msp={out['msp_vis']:#x} "
                    f"lsp={out['lsp_vis']:#x}")

    # Figure-level cascade: none (single-device contract).
    return errs


# ------------------------------------------------------------------
# Random sweep with independent verification
# ------------------------------------------------------------------

class DetRng:
    """Fixed-seed 32-bit xorshift for reproducible vectors."""

    def __init__(self, seed):
        self.s = seed & 0xFFFFFFFF

    def next32(self):
        x = self.s
        x ^= (x << 13) & 0xFFFFFFFF
        x ^= x >> 17
        x ^= (x << 5) & 0xFFFFFFFF
        self.s = x & 0xFFFFFFFF
        return self.s

    def getrandbits(self, n):
        return self.next32() & ((1 << n) - 1)


def directed_rows():
    rows = []

    def r(name, **kw):
        rows.append(row(name, **kw))

    # load operands and capture products in all four mode combos
    cases = [(1, 1, 1, 1), (0xFFFF, 1, 0xFFFF, 1),
             (0x8000, 1, 0x8000, 1), (0xFFFF, 0, 0xFFFF, 0),
             (0x8000, 1, 0xFFFF, 0), (0xFFFF, 0, 0x8000, 1),
             (0x1234, 1, 0x5678, 1), (0x0064, 0, 0x00C8, 0)]
    for k, (x, xm, y, ym) in enumerate(cases):
        r(f"ld{k}-x", x=x, xm=xm, clkx=1)
        r(f"ld{k}-idle")
        r(f"ld{k}-y", y=y, ym=ym, clky=1)
        r(f"ld{k}-cap", clkm=1, clkl=1, fa=1)
        # FA=0 is specified for two's-complement operation only
        if xm and ym:
            r(f"ld{k}-fa0", clkm=1, clkl=1, fa=0)
            r(f"ld{k}-fa0-rnd", clkm=1, clkl=1, fa=0, rnd=1)
        r(f"ld{k}-obs-msp", msp_sel=0, oep=0, fa=1)
        r(f"ld{k}-obs-lsp", msp_sel=1, oep=0, fa=1)
        r(f"ld{k}-y-lsp", oel=0, fa=1)
        r(f"ld{k}-ft", ft=1, fa=1)
        r(f"ld{k}-rnd-fa1", clkm=1, clkl=1, fa=1, rnd=1)
    # independent-clock behavior: load X without clocking Y, etc.
    r("only-x", x=0x0002, xm=0, clkx=1)
    r("only-y", y=0x0003, ym=0, clky=1)
    r("only-msp", clkm=1, fa=1)
    r("msp-not-lsp", clkm=1, clkl=0, fa=1)
    r("only-lsp", clkl=1, fa=1)
    return rows


def random_rows(rng, count):
    rows = []
    for n in range(count):
        xm = rng.getrandbits(1)
        ym = rng.getrandbits(1)
        # FA=0 is specified for two's-complement operation only
        fa = 0 if (xm and ym and rng.getrandbits(2) == 0) else 1
        rows.append(row(f"rand-{n}",
                        x=rng.getrandbits(16), y=rng.getrandbits(16),
                        xm=xm, ym=ym,
                        rnd=rng.getrandbits(1),
                        fa=fa,
                        ft=rng.getrandbits(1),
                        msp_sel=rng.getrandbits(1),
                        oep=rng.getrandbits(1),
                        oel=rng.getrandbits(1),
                        clkx=rng.getrandbits(1),
                        clky=rng.getrandbits(1),
                        clkm=rng.getrandbits(1),
                        clkl=rng.getrandbits(1)))
    return rows


def verify_random(rows):
    """Independent verification of every random row: an exact-integer
    shadow of the registers and the combinational path, checked against
    the model stepped in lockstep."""
    errs = []
    m = Model()
    sx = 0
    sxm = 0
    sy = 0
    sym = 0
    srnd = 0
    smsp = 0
    slsp = 0
    prev = (0, 0, 0, 0)

    def cmp(tag, got, want, name):
        if got != want:
            errs.append(f"{name}: {tag}={got} want {want}")

    for d in rows:
        msp_c, lsp_c = divmod(fa_round(mult32(sx, sxm, sy, sym),
                                       d["fa"], srnd), 0x10000)
        exp = m.step(dict(d))
        # commit the shadow exactly like the contract (RND on the
        # CLKX|CLKY OR-gate edge)
        clkx, clky, clkm, clkl = (d["clkx"], d["clky"], d["clkm"],
                                  d["clkl"])
        if not prev[0] and clkx:
            sx, sxm = d["x"] & 0xFFFF, d["xm"] & 1
        if not prev[1] and clky:
            sy, sym = d["y"] & 0xFFFF, d["ym"] & 1
        if not (prev[0] | prev[1]) and (clkx | clky):
            srnd = d["rnd"] & 1
        if not prev[2] and clkm:
            smsp = msp_c
        if not prev[3] and clkl:
            slsp = lsp_c
        prev = (clkx, clky, clkm, clkl)
        # post-edge shadow view
        msp_c2, lsp_c2 = divmod(fa_round(mult32(sx, sxm, sy, sym),
                                         d["fa"], srnd), 0x10000)
        msp_vis = msp_c2 if d["ft"] else smsp
        lsp_vis = lsp_c2 if d["ft"] else slsp
        p_port = lsp_vis if d["msp_sel"] else msp_vis
        cmp("msp_c", exp["msp_c"], msp_c2, d["name"])
        cmp("lsp_c", exp["lsp_c"], lsp_c2, d["name"])
        cmp("msp_vis", exp["msp_vis"], msp_vis, d["name"])
        cmp("lsp_vis", exp["lsp_vis"], lsp_vis, d["name"])
        cmp("p_oe", exp["p_oe"], 0 if d["oep"] else 1, d["name"])
        if not d["oep"]:
            cmp("p_port", exp["p_port"], p_port & 0xFFFF, d["name"])
        cmp("y_oe", exp["y_oe"], 0 if d["oel"] else 1, d["name"])
        if not d["oel"]:
            cmp("y_out", exp["y_out"], lsp_vis & 0xFFFF, d["name"])
    return errs


def main():
    import sys
    from pathlib import Path
    argv = sys.argv[1:]
    if argv and argv[0] == "--check-table":
        errs = check_table()
        if errs:
            for e in errs:
                print("CHECK FAIL:", e)
            sys.exit(1)
        print("check-table: multiply modes, FA/RND, ports and commit "
              "rules match the model")
        return
    m = Model()
    rng = DetRng(0x29516)
    rows = directed_rows() + random_rows(rng, 4000)
    lines = expand(m, rows)
    errs = verify_random(rows)
    if errs:
        for e in errs[:12]:
            print("REF FAIL:", e)
        sys.exit(1)
    root = Path(__file__).resolve().parents[1]
    out_path = root / "work" / "sim" / "vectors.txt"
    out_path.parent.mkdir(parents=True, exist_ok=True)
    out_path.write_text("\n".join(lines) + "\n", encoding="utf-8")
    print(f"wrote {len(lines)} vectors ({len(rows)} rows, "
          f"independently verified) to {out_path}")


if __name__ == "__main__":
    main()
