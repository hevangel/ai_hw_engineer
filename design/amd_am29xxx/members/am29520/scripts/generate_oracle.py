#!/usr/bin/env python3
"""Am29520/Am29521 external functional oracle and vector generator.

Four 8-bit registers (A1, A2, B1, B2) with a two-bit instruction:
I=0 (I1I0=00): 4-level push — A1<-D, A2<-A1, B1<-A2, B2<-B1 (both
parts). I=1 (I1I0=01): B1<-D; the '9520 also moves B2<-B1, the '9521
overwrites (B2 holds). I=2 (I1I0=10): A1<-D; the '9520 also moves
A2<-A1, the '9521 overwrites (A2 holds). I=3 (I1I0=11): all hold.
Output mux per Table 2: S1S0 = 00->B2, 01->B1, 10->A2, 11->A1; OE
(active LOW) gates Y.

The register/update contract follows the HSP9520/9521 Table 1
(pin-for-pin compatible replacement for the AM29520/29521), cross-
checked against the AMD 1986 one-pager prose (I=3 NO-OP; the '9520
moves the first level to the second on I=1/I=2 while the '9521
overwrites; I=0 is the single-4-level instruction that also loads the
first level).

Random rows are verified against an independent shadow (exact integer
state), never against the model itself.
"""

from pathlib import Path

VARIANT_9520 = 0
VARIANT_9521 = 1


class Model:
    """Am29520/21. step(v) applies one CLK level; the registers commit
    at a rising CLK edge per the instruction; outputs are the post-edge
    view."""

    def __init__(self, variant):
        self.variant = variant
        self.a1 = 0
        self.a2 = 0
        self.b1 = 0
        self.b2 = 0
        self.prev = 0

    def step(self, v):
        d = v["d"] & 0xFF
        i = (v["i1"] & 1) * 2 + (v["i0"] & 1)
        clk = v["clk"]

        if not self.prev and clk:
            if i == 0:
                # single 4-level push (both parts)
                self.a1, self.a2, self.b1, self.b2 = (d, self.a1,
                                                      self.a2, self.b1)
            elif i == 1:
                # B pipeline first level
                if self.variant == VARIANT_9520:
                    self.b1, self.b2 = d, self.b1
                else:
                    self.b1 = d
            elif i == 2:
                # A pipeline first level
                if self.variant == VARIANT_9520:
                    self.a1, self.a2 = d, self.a1
                else:
                    self.a1 = d
            # i == 3: all hold
        self.prev = clk

        sel = (v["s1"] & 1) * 2 + (v["s0"] & 1)
        regs = (self.b2, self.b1, self.a2, self.a1)
        y = regs[sel]
        y_oe = 0 if v["oe_n"] else 1
        return dict(y=y if y_oe else 0, y_oe=y_oe)


INPUT_KEYS = ("d", "i1", "i0", "s1", "s0", "oe_n", "clk")


def row(name, **kw):
    d = dict(name=name, d=0, i1=0, i0=0, s1=0, s0=0, oe_n=0, clk=0)
    d.update(kw)
    return d


def vector_line(d, exp):
    vals = [d[k] for k in INPUT_KEYS]
    vals += [exp["y"], exp["y_oe"]]
    return " ".join(f"{v:x}" for v in vals)


def expand(model, rows):
    lines = []
    for d in rows:
        out = model.step(d)
        lines.append(vector_line(d, out))
    return lines


def check_table(variant):
    """Instruction/register contract per Table 1, checked on a fresh
    Model per case."""
    errs = []
    name = "9520" if variant == VARIANT_9520 else "9521"

    def fresh(a1, a2, b1, b2):
        m = Model(variant)
        # load the four registers through two 4-level pushes
        m.step(dict(row("s1", d=b2, i1=0, i0=0, clk=1)))
        m.step(dict(row("s1h")))
        m.step(dict(row("s2", d=b1, i1=0, i0=0, clk=1)))
        m.step(dict(row("s2h")))
        m.step(dict(row("s3", d=a2, i1=0, i0=0, clk=1)))
        m.step(dict(row("s3h")))
        m.step(dict(row("s4", d=a1, i1=0, i0=0, clk=1)))
        m.step(dict(row("s4h")))
        if (m.a1, m.a2, m.b1, m.b2) != (a1, a2, b1, b2):
            errs.append(f"{name} seed: got {(m.a1, m.a2, m.b1, m.b2)}")
        return m

    # I=0: A1<-D, A2<-A1, B1<-A2, B2<-B1 (both parts)
    m = fresh(0x11, 0x22, 0x33, 0x44)
    m.step(dict(row("i0", d=0x55, i1=0, i0=0, clk=1)))
    if (m.a1, m.a2, m.b1, m.b2) != (0x55, 0x11, 0x22, 0x33):
        errs.append(f"{name} i0: got {(m.a1, m.a2, m.b1, m.b2)}")
    # I=3: all hold
    m.step(dict(row("i3", d=0x66, i1=1, i0=1, clk=1)))
    if (m.a1, m.a2, m.b1, m.b2) != (0x55, 0x11, 0x22, 0x33):
        errs.append(f"{name} i3: got {(m.a1, m.a2, m.b1, m.b2)}")

    # I=1: B1<-D; '9520 moves B2<-B1, '9521 overwrites
    m = fresh(0x11, 0x22, 0x33, 0x44)
    m.step(dict(row("i1", d=0x77, i1=0, i0=1, clk=1)))
    want_b = (0x77, 0x33) if variant == VARIANT_9520 else (0x77, 0x44)
    if (m.b1, m.b2) != want_b or (m.a1, m.a2) != (0x11, 0x22):
        errs.append(f"{name} i1: got {(m.a1, m.a2, m.b1, m.b2)}")

    # I=2: A1<-D; '9520 moves A2<-A1, '9521 overwrites
    m = fresh(0x11, 0x22, 0x33, 0x44)
    m.step(dict(row("i2", d=0x88, i1=1, i0=0, clk=1)))
    want_a = (0x88, 0x11) if variant == VARIANT_9520 else (0x88, 0x22)
    if (m.a1, m.a2) != want_a or (m.b1, m.b2) != (0x33, 0x44):
        errs.append(f"{name} i2: got {(m.a1, m.a2, m.b1, m.b2)}")

    # Table 2: register select (S1 S0 = 00->B2, 01->B1, 10->A2, 11->A1)
    m = fresh(0xA1, 0xA2, 0xB1, 0xB2)
    for (s1, s0), want in (((0, 0), 0xB2), ((0, 1), 0xB1),
                           ((1, 0), 0xA2), ((1, 1), 0xA1)):
        out = m.step(dict(row(f"sel{s1}{s0}", s1=s1, s0=s0, oe_n=0)))
        if out["y"] != want or out["y_oe"] != 1:
            errs.append(f"{name} sel{s1}{s0}: got {out['y']:#x} "
                        f"want {want:#x}")
    # OE gating: HIGH disables, and register contents are unaffected
    out = m.step(dict(row("oe-off", oe_n=1)))
    if out["y_oe"] != 0 or out["y"] != 0:
        errs.append(f"{name} oe: {out}")
    # hold across a falling edge (no commit without a rising edge)
    m.step(dict(row("fall", d=0x99, i1=0, i0=0, clk=0)))
    if (m.a1, m.a2, m.b1, m.b2) != (0xA1, 0xA2, 0xB1, 0xB2):
        errs.append(f"{name} fall: {(m.a1, m.a2, m.b1, m.b2)}")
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

    # load a known state through two 4-level pushes, then exercise
    # every instruction with the register contents visible at the mux
    seq = [(0x44, "s1"), (0x33, "s2"), (0x22, "s3"), (0x11, "s4")]
    for d, nm in seq:
        r(nm, d=d, i1=0, i0=0, clk=1)
        r(nm + "-h", s1=1, s0=1)
    r("i0", d=0x55, i1=0, i0=0, clk=1)
    r("i0-obs-a1", s1=1, s0=1)
    r("i0-obs-a2", s1=1, s0=0)
    r("i0-obs-b1", s1=0, s0=1)
    r("i0-obs-b2", s1=0, s0=0)
    r("i3", d=0x66, i1=1, i0=1, clk=1)
    r("i3-obs-a1", s1=1, s0=1)
    r("i1", d=0x77, i1=0, i0=1, clk=1)
    r("i1-obs-b1", s1=0, s0=1)
    r("i1-obs-b2", s1=0, s0=0)
    r("i2", d=0x88, i1=1, i0=0, clk=1)
    r("i2-obs-a1", s1=1, s0=1)
    r("i2-obs-a2", s1=1, s0=0)
    r("oe-off", oe_n=1, s1=1, s0=1)
    r("oe-on", oe_n=0, s1=1, s0=1)
    r("fall", d=0x99, i1=0, i0=0, clk=0)
    r("fall-obs", s1=1, s0=1)
    # 4-level push chain: push a sequence and observe the stack
    for k, d in enumerate((0xA0, 0xA1, 0xA2, 0xA3)):
        r(f"push{k}", d=d, i1=0, i0=0, clk=1)
        r(f"push{k}-h")
    r("stack-b2", s1=0, s0=0)
    r("stack-b1", s1=0, s0=1)
    r("stack-a2", s1=1, s0=0)
    r("stack-a1", s1=1, s0=1)
    return rows


def random_rows(rng, count):
    rows = []
    for n in range(count):
        rows.append(row(f"rand-{n}",
                        d=rng.getrandbits(8),
                        i1=rng.getrandbits(1), i0=rng.getrandbits(1),
                        s1=rng.getrandbits(1), s0=rng.getrandbits(1),
                        oe_n=rng.getrandbits(1),
                        clk=rng.getrandbits(1)))
    return rows


def verify_random(variant, rows):
    """Independent shadow of the register file and mux."""
    errs = []
    m = Model(variant)
    sa1 = sa2 = sb1 = sb2 = 0
    sprev = 0

    def cmp(tag, got, want, name):
        if got != want:
            errs.append(f"{name}: {tag}={got} want {want}")

    for d in rows:
        dd = d["d"] & 0xFF
        i = (d["i1"] & 1) * 2 + (d["i0"] & 1)
        if not sprev and d["clk"]:
            if i == 0:
                sa1, sa2, sb1, sb2 = dd, sa1, sa2, sb1
            elif i == 1:
                if variant == VARIANT_9520:
                    sb1, sb2 = dd, sb1
                else:
                    sb1 = dd
            elif i == 2:
                if variant == VARIANT_9520:
                    sa1, sa2 = dd, sa1
                else:
                    sa1 = dd
        sprev = d["clk"]
        exp = m.step(dict(d))
        sel = (d["s1"] & 1) * 2 + (d["s0"] & 1)
        want_y = (sb2, sb1, sa2, sa1)[sel]
        y_oe = 0 if d["oe_n"] else 1
        cmp("y_oe", exp["y_oe"], y_oe, d["name"])
        if y_oe:
            cmp("y", exp["y"], want_y, d["name"])
    return errs


def main():
    import sys
    argv = sys.argv[1:]
    variant = VARIANT_9520
    if argv and argv[0] == "--variant-9521":
        variant = VARIANT_9521
        argv = argv[1:]
    if argv and argv[0] == "--check-table":
        errs = check_table(variant)
        if errs:
            for e in errs:
                print("CHECK FAIL:", e)
            sys.exit(1)
        print(f"check-table: instruction control, register select and "
              f"OE gating match the {9520 + variant} model")
        return
    m = Model(variant)
    rng = DetRng(0x29520 + variant)
    rows = directed_rows() + random_rows(rng, 3000)
    lines = expand(m, rows)
    errs = verify_random(variant, rows)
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
