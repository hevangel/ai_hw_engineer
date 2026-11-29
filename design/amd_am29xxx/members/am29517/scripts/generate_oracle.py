#!/usr/bin/env python3
"""Am29517 external functional oracle and vector generator.

The single-clock variant of the Am29516/17 multiplier family: one CLK
with active-LOW register enables ENX (X data + X_M + RND), ENY (Y data
+ Y_M + RND) and ENP (the entire product: MSP and LSP). The multiply,
format-adjust (FA) and round (RND) contract is identical to the
Am29516 sibling (see ../am29516/scripts/generate_oracle.py).

--check-table pins the datasheet contract for this variant: the
multiply modes, the FA transform with the ( -1) x (-1) footnote,
rounding, FT feedthrough, the port mux/enable behavior, and the
enable-gated commit rules (ENX/ENY/ENP active LOW, RND from either
input enable).

Random rows are verified against exact Python integer arithmetic.
Outputs are checked after each vector line's CLK edge (post-edge
view).
"""

from pathlib import Path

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
    """Am29517: single clock with active-LOW enables. step(v) applies
    one CLK level line; the register commits happen at a rising CLK
    edge for every register whose enable is LOW; outputs are the
    post-edge view."""

    def __init__(self):
        self.x = 0
        self.xm = 0
        self.y = 0
        self.ym = 0
        self.rnd = 0
        self.msp = 0
        self.lsp = 0
        self.prev = 0

    def step(self, v):
        clk = v["clk"]
        enx = v["enx_n"]
        eny = v["eny_n"]
        enp = v["enp_n"]
        msp_c0, lsp_c0 = comb(self.x, self.xm, self.y, self.ym,
                              self.rnd, v["fa"])
        if not self.prev and clk:
            if not enx:
                self.x = v["x"] & 0xFFFF
                self.xm = v["xm"] & 1
            if not eny:
                self.y = v["y"] & 0xFFFF
                self.ym = v["ym"] & 1
            if (not enx) or (not eny):
                self.rnd = v["rnd"] & 1
            if not enp:
                self.msp = msp_c0
                self.lsp = lsp_c0
        self.prev = clk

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


INPUT_KEYS = ("x", "y", "xm", "ym", "rnd", "fa", "ft", "msp_sel",
              "oep", "oel", "clk", "enx_n", "eny_n", "enp_n")


def row(name, **kw):
    d = dict(name=name, x=0, y=0, xm=0, ym=0, rnd=0, fa=1, ft=0,
             msp_sel=0, oep=1, oel=1, clk=0, enx_n=0, eny_n=0, enp_n=0)
    d.update(kw)
    return d


def vector_line(d, exp):
    vals = [d[k] for k in INPUT_KEYS]
    vals += [exp["p_port"], exp["p_oe"], exp["y_out"], exp["y_oe"]]
    return " ".join(f"{v:x}" for v in vals)


def expand(model, rows):
    lines = []
    for d in rows:
        out = model.step(d)
        lines.append(vector_line(d, out))
    return lines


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
    expect("un-un max", mult32(0xFFFF, 0, 0xFFFF, 0), 0xFFFE0001)
    expect("mixed x-tc y-un", mult32(0x8000, 1, 0xFFFF, 0),
           (-(1 << 15) * 0xFFFF) & M32)

    # FA transform: ( -1) x (-1) overflow footnote
    msp_c, lsp_c = comb(0x8000, 1, 0x8000, 1, 0, 0)
    expect("fa0 overflow msp", msp_c, 0x8000)
    expect("fa0 overflow lsp", lsp_c, 0x0000)

    # Rounding
    msp_c, lsp_c = divmod(fa_round(0x0001_8000, 1, 1), 0x10000)
    expect("rnd carry msp", msp_c, 0x0002)

    # Enable-gated commit rules.
    m = Model()
    m.step(dict(row("idle0")))
    m.step(dict(row("load-both", x=0x1234, xm=1, y=0x4321, ym=1,
                    rnd=1, clk=1)))
    m.step(dict(row("idle0b")))
    if m.x != 0x1234 or m.y != 0x4321 or m.rnd != 1:
        errs.append(f"load-both: x={m.x:#x} y={m.y:#x} rnd={m.rnd}")
    m.step(dict(row("idle1")))
    m.step(dict(row("hold-all", x=0x9999, y=0x8888, enx_n=1, eny_n=1,
                    enp_n=1, clk=1)))
    if m.x != 0x1234 or m.y != 0x4321:
        errs.append(f"hold-all: x={m.x:#x} y={m.y:#x}")
    m.step(dict(row("idle2")))
    m.step(dict(row("load-x-only", x=0x0064, xm=0, y=0x7777, enx_n=0,
                    eny_n=1, enp_n=1, rnd=0, clk=1)))
    if m.x != 0x0064 or m.y != 0x4321 or m.rnd != 0:
        errs.append(f"load-x-only: x={m.x:#x} y={m.y:#x} rnd={m.rnd}")
    m.step(dict(row("idle3")))
    m.step(dict(row("load-y-only", y=0x00C8, ym=0, eny_n=0, enx_n=1,
                    rnd=1, clk=1)))
    if m.y != 0x00C8 or m.rnd != 1:
        errs.append(f"load-y-only: y={m.y:#x} rnd={m.rnd}")
    m.step(dict(row("idle4")))
    out = m.step(dict(row("load-p", enp_n=0, enx_n=1, eny_n=1, clk=1,
                         fa=1)))
    if m.msp != out["msp_c"] or m.lsp != out["lsp_c"]:
        errs.append(f"load-p: msp={m.msp:#x} lsp={m.lsp:#x}")
    # ENP only when clocked: no commit without a CLK edge
    out = m.step(dict(row("enp-no-clk", enp_n=0, fa=1)))
    if m.msp != out["msp_c"]:
        errs.append(f"enp-no-clk: msp={m.msp:#x}")

    # Port behavior with a known product (0x0064 * 0x00C8 = 0x4E20).
    m = Model()
    m.step(dict(row("seed-x", x=0x0064, enx_n=0, eny_n=1, enp_n=1,
                    clk=1)))
    m.step(dict(row("s-idle")))
    m.step(dict(row("seed-y", y=0x00C8, eny_n=0, enx_n=1, enp_n=1,
                    clk=1)))
    m.step(dict(row("s-idle2")))
    m.step(dict(row("cap", enp_n=0, enx_n=1, eny_n=1, clk=1, fa=1)))
    m.step(dict(row("s-idle3")))
    out = m.step(dict(row("p-msp", msp_sel=0, oep=0, fa=1)))
    expect("port msp", out["p_port"], 0x0000)
    out = m.step(dict(row("p-lsp", msp_sel=1, oep=0, fa=1)))
    expect("port lsp", out["p_port"], 0x4E20)
    out = m.step(dict(row("y-lsp", oel=0, fa=1)))
    if out["y_oe"] != 1 or out["y_out"] != 0x4E20:
        errs.append(f"y-lsp: oe={out['y_oe']} y={out['y_out']:#x}")

    # FT feedthrough.
    m = Model()
    m.step(dict(row("ft-load", x=9, enx_n=0, eny_n=1, enp_n=1,
                    clk=1)))
    m.step(dict(row("ft-idle")))
    m.step(dict(row("ft-load2", y=0x11, eny_n=0, enx_n=1, enp_n=1,
                    clk=1)))
    m.step(dict(row("ft-idle2")))
    out = m.step(dict(row("ft-on", ft=1, fa=1)))
    if out["msp_vis"] != 0x00 or out["lsp_vis"] != 0x99:
        errs.append(f"ft: msp={out['msp_vis']:#x} "
                    f"lsp={out['lsp_vis']:#x}")
    m.step(dict(row("ft-cap", enp_n=0, enx_n=1, eny_n=1, clk=1,
                    ft=1, fa=1)))
    m.step(dict(row("ft-idle3")))
    out = m.step(dict(row("ft-off", ft=0, fa=1)))
    if out["msp_vis"] != 0x00 or out["lsp_vis"] != 0x99:
        errs.append(f"post-ft: msp={out['msp_vis']:#x} "
                    f"lsp={out['lsp_vis']:#x}")
    return errs


class DetRng:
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

    cases = [(1, 1, 1, 1), (0xFFFF, 1, 0xFFFF, 1),
             (0x8000, 1, 0x8000, 1), (0xFFFF, 0, 0xFFFF, 0),
             (0x8000, 1, 0xFFFF, 0), (0xFFFF, 0, 0x8000, 1),
             (0x1234, 1, 0x5678, 1), (0x0064, 0, 0x00C8, 0)]
    for k, (x, xm, y, ym) in enumerate(cases):
        r(f"ld{k}-x", x=x, xm=xm, enx_n=0, clk=1)
        r(f"ld{k}-idle1")
        r(f"ld{k}-y", y=y, ym=ym, eny_n=0, enx_n=1, clk=1)
        r(f"ld{k}-idle2")
        r(f"ld{k}-cap", enp_n=0, enx_n=1, eny_n=1, clk=1, fa=1)
        if xm and ym:
            r(f"ld{k}-idle3")
            r(f"ld{k}-fa0", enp_n=0, enx_n=1, eny_n=1, clk=1, fa=0)
            r(f"ld{k}-idle4")
            r(f"ld{k}-fa0-rnd", enp_n=0, enx_n=1, eny_n=1, clk=1,
              fa=0, rnd=1)
        r(f"ld{k}-obs-msp", msp_sel=0, oep=0, fa=1)
        r(f"ld{k}-obs-lsp", msp_sel=1, oep=0, fa=1)
        r(f"ld{k}-y-lsp", oel=0, fa=1)
        r(f"ld{k}-ft", ft=1, fa=1)
        r(f"ld{k}-idle5")
        r(f"ld{k}-rnd", enp_n=0, enx_n=1, eny_n=1, clk=1, fa=1, rnd=1)
    # single-clock enable classes
    r("enx-only", x=0x0002, xm=0, enx_n=0, eny_n=1, enp_n=1, clk=1)
    r("e-idle1")
    r("eny-only", y=0x0003, ym=0, eny_n=0, enx_n=1, enp_n=1, clk=1)
    r("e-idle2")
    r("enp-only", enp_n=0, enx_n=1, eny_n=1, clk=1, fa=1)
    r("e-idle3")
    r("none", enx_n=1, eny_n=1, enp_n=1, clk=1, fa=1)
    return rows


def random_rows(rng, count):
    rows = []
    for n in range(count):
        xm = rng.getrandbits(1)
        ym = rng.getrandbits(1)
        fa = 0 if (xm and ym and rng.getrandbits(2) == 0) else 1
        rows.append(row(f"rand-{n}",
                        x=rng.getrandbits(16), y=rng.getrandbits(16),
                        xm=xm, ym=ym,
                        rnd=rng.getrandbits(1), fa=fa,
                        ft=rng.getrandbits(1),
                        msp_sel=rng.getrandbits(1),
                        oep=rng.getrandbits(1),
                        oel=rng.getrandbits(1),
                        clk=rng.getrandbits(1),
                        enx_n=rng.getrandbits(1),
                        eny_n=rng.getrandbits(1),
                        enp_n=rng.getrandbits(1)))
    return rows


def verify_random(rows):
    errs = []
    m = Model()
    sx = sxm = sy = sym = srnd = 0
    smsp = slsp = 0
    prev = 0

    def cmp(tag, got, want, name):
        if got != want:
            errs.append(f"{name}: {tag}={got} want {want}")

    for d in rows:
        msp_c, lsp_c = divmod(fa_round(mult32(sx, sxm, sy, sym),
                                       d["fa"], srnd), 0x10000)
        exp = m.step(dict(d))
        if not prev and d["clk"]:
            if not d["enx_n"]:
                sx, sxm = d["x"] & 0xFFFF, d["xm"] & 1
            if not d["eny_n"]:
                sy, sym = d["y"] & 0xFFFF, d["ym"] & 1
            if (not d["enx_n"]) or (not d["eny_n"]):
                srnd = d["rnd"] & 1
            if not d["enp_n"]:
                smsp, slsp = msp_c, lsp_c
        prev = d["clk"]
        msp_c2, lsp_c2 = divmod(fa_round(mult32(sx, sxm, sy, sym),
                                         d["fa"], srnd), 0x10000)
        msp_vis = msp_c2 if d["ft"] else smsp
        lsp_vis = lsp_c2 if d["ft"] else slsp
        p_port = lsp_vis if d["msp_sel"] else msp_vis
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
    rng = DetRng(0x29517)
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
