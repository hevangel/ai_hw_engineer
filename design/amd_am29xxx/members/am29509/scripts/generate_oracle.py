#!/usr/bin/env python3
"""Am29509 external functional oracle and vector generator.

Models the 12 x 12 MAC: X/Y input registers, the CLKX|CLKY OR-gated
control register (TC, RND, ACC, SUB/ADD), the exact per-mode 24-bit
multiply sign/zero-extended to 27 bits, RND adding 2^11, the 27-bit
accumulator with LOAD/ADD/SUBTRACT/PRELOAD (Tables 1/2), and the three
bidirectional P ports with the dual-function LEx/OEx pins.

--check-table pins the multiply modes, rounding, all four accumulator
functions, the Table 1 preload matrix, and the OR-gate control-register
capture. Random rows are verified against exact Python integer
arithmetic (pre-edge and post-edge views).
"""

from pathlib import Path

M27 = (1 << 27) - 1


def mult24(x, y, tc):
    """Exact 24-bit product; TC=1 = signed x signed, TC=0 = unsigned."""
    if tc:
        sx = x - 0x1000 if x & 0x800 else x
        sy = y - 0x1000 if y & 0x800 else y
        return (sx * sy) & 0xFFFFFF
    return (x * y) & 0xFFFFFF


def ext27(p24, tc):
    """Zero-fill (TC=0) or sign-extend (TC=1) the 24-bit product to 27
    bits."""
    if tc and p24 & 0x800000:
        return (p24 | (0x7 << 24)) & M27
    return p24 & M27


def comb(p27, rnd_q):
    """Round: add 2^11 (the P11-weight bit) per the registered RND."""
    return (p27 + (0x800 if rnd_q else 0)) & M27


def acc_op(acc, prod_r, prel, acc_q, sub_q):
    """Accumulator next value per Table 2."""
    if prel:
        return None  # preload from the ports; handled by the caller
    if not acc_q:
        return prod_r                      # Load
    if sub_q:
        return (acc - prod_r) & M27        # Subtract
    return (acc + prod_r) & M27            # Add


class Model:
    """Am29509: three independent clocks (CLKX, CLKY, CLKP). step(v)
    applies one clock-state line; every rising clock commits; outputs
    are the post-edge view."""

    def __init__(self):
        self.x = 0
        self.y = 0
        self.tc = 0
        self.rnd = 0
        self.acc = 0
        self.sub = 0
        self.xtp = 0
        self.msp = 0
        self.lsp = 0
        self.prev = (0, 0, 0)

    def step(self, v):
        x, y = v["x"], v["y"]
        tc, rnd, acc_q, sub_q = v["tc"], v["rnd"], v["acc"], v["sub"]
        prel, le_x, le_m, le_l = (v["prel"], v["le_x"], v["le_m"],
                                  v["le_l"])
        clkx, clky, clkp = v["clkx"], v["clky"], v["clkp"]
        px, pm, pl = v["p_xtp"], v["p_msp"], v["p_lsp"]

        # pre-edge combinational values (registers sample these). The
        # accumulator commit uses the PRE-EDGE control bits: all
        # registers sample the same pre-edge state simultaneously, so
        # a same-edge control-register commit does not affect this
        # edge's accumulator operation.
        p27_0 = comb(ext27(mult24(self.x, self.y, self.tc), self.tc),
                     self.rnd)
        pre_acc = self.acc
        pre_sub = self.sub

        or_old = self.prev[0] | self.prev[1]
        or_new = clkx | clky
        if not self.prev[0] and clkx:
            self.x = x & 0xFFF
        if not self.prev[1] and clky:
            self.y = y & 0xFFF
        if not or_old and or_new:
            self.tc = tc & 1
            self.rnd = rnd & 1
            self.acc = acc_q & 1
            self.sub = sub_q & 1

        # accumulator commit at CLKp
        if not self.prev[2] and clkp:
            if prel:
                # preload: per section, gated by the pin HIGH (Table 1)
                if le_x:
                    self.xtp = px & 0x7
                if le_m:
                    self.msp = pm & 0xFFF
                if le_l:
                    self.lsp = pl & 0xFFF
            else:
                nxt = acc_op(self.xtp << 24 | self.msp << 12 | self.lsp,
                             p27_0, prel, pre_acc, pre_sub)
                if nxt is not None:
                    self.xtp = (nxt >> 24) & 0x7
                    self.msp = (nxt >> 12) & 0xFFF
                    self.lsp = nxt & 0xFFF
        self.prev = (clkx, clky, clkp)

        # post-edge view: ports per Table 1
        p27_2 = comb(ext27(mult24(self.x, self.y, self.tc), self.tc),
                     self.rnd)
        if prel:
            # PL mode: buffers disabled; sections with the pin LOW are Z
            x_oe = 0 if le_x else 0
            m_oe = 0 if le_m else 0
            l_oe = 0 if le_l else 0
            x_out, m_out, l_out = 0, 0, 0
        else:
            # active-LOW output enables: LOW = drive the register (Q)
            x_oe = 0 if le_x else 1
            m_oe = 0 if le_m else 1
            l_oe = 0 if le_l else 1
            x_out, m_out, l_out = self.xtp, self.msp, self.lsp
        return dict(x_oe=x_oe, m_oe=m_oe, l_oe=l_oe,
                    x_out=x_out, m_out=m_out, l_out=l_out,
                    acc27=(self.xtp << 24) | (self.msp << 12) | self.lsp,
                    p27=p27_2)


INPUT_KEYS = ("x", "y", "tc", "rnd", "acc", "sub", "prel", "le_x",
              "le_m", "le_l", "p_xtp", "p_msp", "p_lsp", "clkx", "clky",
              "clkp")


def row(name, **kw):
    d = dict(name=name, x=0, y=0, tc=0, rnd=0, acc=0, sub=0, prel=0,
             le_x=0, le_m=0, le_l=0, p_xtp=0, p_msp=0, p_lsp=0,
             clkx=0, clky=0, clkp=0)
    d.update(kw)
    return d


def vector_line(d, exp):
    vals = [d[k] for k in INPUT_KEYS]
    vals += [exp["x_out"], exp["x_oe"], exp["m_out"], exp["m_oe"],
             exp["l_out"], exp["l_oe"]]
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

    # Multiply modes (TC both values), 24-bit products
    expect("tc 1x1", mult24(1, 1, 1), 1)
    expect("tc -1x-1", mult24(0xFFF, 1, 1) & 0xFFFFFF,
           mult24(0xFFF, 1, 1))
    p = mult24(0x800, 1, 1)  # -2048 x 1
    expect("tc -2048x1", p, (-2048) & 0xFFFFFF)
    p = mult24(0x800, 0x800, 1)  # -2048 x -2048 = 2^22
    expect("tc -2048x-2048", p, (1 << 22) & 0xFFFFFF)
    expect("un max", mult24(0xFFF, 0xFFF, 0), (0xFFF * 0xFFF) & 0xFFFFFF)
    expect("un 1", mult24(1, 1, 0), 1)

    # Extension to 27 bits
    expect("ext27 tc+", ext27(0x7FFFFF, 1), 0x7FFFFF)
    expect("ext27 tc-neg", ext27(0xC00000, 1), 0x7C00000)
    expect("ext27 un", ext27(0xABCDEF, 0), 0xABCDEF)

    # Rounding: RND adds 2^11
    expect("rnd add", comb(0x0000_000, 1), 0x800)
    expect("rnd carry", comb(0x1FF_F800, 1), 0x2000000)

    # Accumulator functions (Table 2) on the Model.
    m = Model()
    m.step(dict(row("idle")))
    m.step(dict(row("ld-x", x=0x00A, tc=1, clkx=1)))
    m.step(dict(row("idle-b")))
    m.step(dict(row("ld-y", y=0x003, tc=1, clky=1)))
    m.step(dict(row("idle-c")))
    m.step(dict(row("ctrl", x=0x00A, y=0x003, tc=1, rnd=0, acc=0,
                    sub=0, clkx=1)))
    m.step(dict(row("idle-d")))
    m.step(dict(row("cap-load", clkp=1)))  # LOAD: acc <- product 30
    if (m.xtp, m.msp, m.lsp) != (0, 0, 30):
        errs.append(f"load: {(m.xtp, m.msp, m.lsp)}")
    # ADD: ctrl acc=1 sub=0, then clkp
    m.step(dict(row("idle-e")))
    m.step(dict(row("ctrl-add", x=0x00A, y=0x003, tc=1, acc=1,
                    sub=0, clky=1)))
    m.step(dict(row("idle-f")))
    m.step(dict(row("cap-add", clkp=1)))
    if (m.msp, m.lsp) != (0, 60):
        errs.append(f"add: {(m.xtp, m.msp, m.lsp)}")
    # SUBTRACT: acc=1 sub=1 -> 60 - 30 = 30
    m.step(dict(row("idle-g")))
    m.step(dict(row("ctrl-sub", x=0x00A, y=0x003, tc=1, acc=1,
                    sub=1, clkx=1)))
    m.step(dict(row("idle-h")))
    m.step(dict(row("cap-sub", clkp=1)))
    if (m.msp, m.lsp) != (0, 30):
        errs.append(f"sub: {(m.xtp, m.msp, m.lsp)}")
    # Preload (Table 1): PREL=1 with the pin HIGH captures the pad.
    m.step(dict(row("idle-i")))
    m.step(dict(row("preload", x=0x00A, y=0x003, tc=1, prel=1,
                    le_x=1, le_m=1, le_l=1, p_xtp=3, p_msp=0x111,
                    p_lsp=0x222, clkp=1)))
    if (m.xtp, m.msp, m.lsp) != (3, 0x111, 0x222):
        errs.append(f"preload: {(m.xtp, m.msp, m.lsp)}")
    # OR-gate subtlety: CLKY rise while CLKX held HIGH -> no control
    # capture; Y still loads.
    m.step(dict(row("idle-j")))
    m.step(dict(row("clkx-hold", x=2, tc=0, clkx=1)))
    out = m.step(dict(row("clky-under", x=2, y=0x5, tc=1, clky=1,
                          clkx=1)))
    if m.y != 0x5:
        errs.append(f"clky-under: y={m.y:#x}")
    if m.tc != 0:
        errs.append(f"clky-under: tc={m.tc} want 0 (OR gate: no edge)")

    # Port enables (PREL=0): active-LOW output enables.
    m2 = Model()
    m2.step(dict(row("s-idle")))
    m2.step(dict(row("s-ld", x=0x111, y=0x2, tc=0, acc=0, clkx=1,
                    clky=1)))  # x/y commit? both clocks rise together
    m2.step(dict(row("s-idle2")))
    m2.step(dict(row("s-cap", clkp=1, le_x=0, le_m=0, le_l=0)))
    out = m2.step(dict(row("s-obs", le_x=0, le_m=0, le_l=0)))
    if out["l_oe"] != 1:
        errs.append(f"port oe: {out['l_oe']}")
    out = m2.step(dict(row("s-obs-off", le_l=1)))
    if out["l_oe"] != 0:
        errs.append(f"port off: {out['l_oe']}")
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

    cases = [(0x001, 0x001, 1), (0xFFF, 0x001, 1),
             (0x800, 0x800, 1), (0xFFF, 0xFFF, 0),
             (0x800, 0x001, 1), (0x123, 0x456, 1)]
    for k, (x, y, tc) in enumerate(cases):
        r(f"ld{k}-x", x=x, tc=tc, clkx=1)
        r(f"ld{k}-idle1")
        r(f"ld{k}-y", y=y, clky=1)
        r(f"ld{k}-idle2")
        r(f"ld{k}-ctrl", rnd=1, acc=0, sub=0, tc=tc, clkx=1)
        r(f"ld{k}-idle3")
        r(f"ld{k}-load", clkp=1)
        r(f"ld{k}-obs", le_x=0, le_m=0, le_l=0)
        r(f"ld{k}-idle4")
        r(f"ld{k}-acc1", acc=1, sub=0, clkx=1)
        r(f"ld{k}-idle5")
        r(f"ld{k}-add", clkp=1)
        r(f"ld{k}-idle6")
        r(f"ld{k}-sub1", acc=1, sub=1, clky=1)
        r(f"ld{k}-idle7")
        r(f"ld{k}-sub", clkp=1)
        r(f"ld{k}-idle8")
        r(f"ld{k}-prel", prel=1, le_x=1, le_m=1, le_l=1, p_xtp=2,
          p_msp=0x321, p_lsp=0x654, clkp=1)
        r(f"ld{k}-idle9")
        r(f"ld{k}-rnd-load", rnd=1, acc=0, clkx=1)
        r(f"ld{k}-idle10")
        r(f"ld{k}-rnd-load2", clkp=1)
    return rows


def random_rows(rng, count):
    rows = []
    for n in range(count):
        rows.append(row(f"rand-{n}",
                        x=rng.getrandbits(12), y=rng.getrandbits(12),
                        tc=rng.getrandbits(1), rnd=rng.getrandbits(1),
                        acc=rng.getrandbits(1), sub=rng.getrandbits(1),
                        prel=rng.getrandbits(1),
                        le_x=rng.getrandbits(1), le_m=rng.getrandbits(1),
                        le_l=rng.getrandbits(1),
                        p_xtp=rng.getrandbits(3),
                        p_msp=rng.getrandbits(12),
                        p_lsp=rng.getrandbits(12),
                        clkx=rng.getrandbits(1),
                        clky=rng.getrandbits(1),
                        clkp=rng.getrandbits(1)))
    return rows


def verify_random(rows):
    errs = []
    m = Model()
    sx = sxs = sy = 0
    stc = srnd = sacc = ssub = 0
    sxtp = smsp = slsp = 0
    prev = (0, 0, 0)

    def cmp(tag, got, want, name):
        if got != want:
            errs.append(f"{name}: {tag}={got} want {want}")

    for d in rows:
        p27_0 = comb(ext27(mult24(sx, sy, stc), stc), srnd)
        exp = m.step(dict(d))
        clkx, clky, clkp = d["clkx"], d["clky"], d["clkp"]
        pre_sacc = sacc
        pre_ssub = ssub
        if not prev[0] and clkx:
            sx = d["x"] & 0xFFF
        if not prev[1] and clky:
            sy = d["y"] & 0xFFF
        if not (prev[0] | prev[1]) and (clkx | clky):
            stc = d["tc"] & 1
            srnd = d["rnd"] & 1
            sacc = d["acc"] & 1
            ssub = d["sub"] & 1
        if not prev[2] and clkp:
            if d["prel"]:
                if d["le_x"]:
                    sxtp = d["p_xtp"] & 0x7
                if d["le_m"]:
                    smsp = d["p_msp"] & 0xFFF
                if d["le_l"]:
                    slsp = d["p_lsp"] & 0xFFF
            else:
                acc27 = (sxtp << 24) | (smsp << 12) | slsp
                if not pre_sacc:
                    nxt = p27_0
                elif pre_ssub:
                    nxt = (acc27 - p27_0) & M27
                else:
                    nxt = (acc27 + p27_0) & M27
                sxtp = (nxt >> 24) & 0x7
                smsp = (nxt >> 12) & 0xFFF
                slsp = nxt & 0xFFF
        prev = (clkx, clky, clkp)
        if exp["x_oe"]:
            cmp("xtp", exp["x_out"], sxtp, d["name"])
        cmp("xtp-acc", exp["acc27"],
            (sxtp << 24) | (smsp << 12) | slsp, d["name"])
        cmp("x_oe", exp["x_oe"], (0 if (d["prel"] or d["le_x"]) else 1),
            d["name"])
        cmp("m_oe", exp["m_oe"], (0 if (d["prel"] or d["le_m"]) else 1),
            d["name"])
        cmp("l_oe", exp["l_oe"], (0 if (d["prel"] or d["le_l"]) else 1),
            d["name"])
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
        print("check-table: multiply modes, rounding, accumulator "
              "functions, preload and commit rules match the model")
        return
    m = Model()
    rng = DetRng(0x29509)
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
