#!/usr/bin/env python3
"""Am29524 / Am29525 external functional oracle and vector generator."""

from pathlib import Path
import sys


class Model:
    def __init__(self, variant_9525=False):
        self.v9525 = variant_9525
        self.depth = 8 if variant_9525 else 7
        self.a = [0] * self.depth
        self.b = [0] * self.depth
        self.prev_clk = 0

    def mux(self, s3, s2, s1, s0, d):
        sel = (s3 << 3) | (s2 << 2) | (s1 << 1) | s0
        if sel < self.depth:
            return self.a[sel]
        if sel == 7:
            return self.a[7] if self.v9525 else 0x00
        if sel < 8 + self.depth:
            return self.b[sel - 8]
        return self.b[7] if self.v9525 else (d & 0xFF)

    def step(self, v):
        d = v["d"] & 0xFF
        i1, i0 = v["i1"] & 1, v["i0"] & 1
        s3, s2, s1, s0 = v["s3"] & 1, v["s2"] & 1, v["s1"] & 1, v["s0"] & 1
        oe = v["oe"] & 1
        clk = v["clk"] & 1
        if not self.prev_clk and clk:
            if (i1, i0) == (0, 0):  # cascade push
                a_last = self.a[-1]
                self.a = [d] + self.a[:-1]
                self.b = [a_last] + self.b[:-1]
            elif (i1, i0) == (0, 1):  # shift B
                self.b = [d] + self.b[:-1]
            elif (i1, i0) == (1, 0):  # shift A
                self.a = [d] + self.a[:-1]
            # (1, 1): hold
        self.prev_clk = clk
        y_oe = 0 if oe else 1
        y = self.mux(s3, s2, s1, s0, d)
        return dict(y=y, y_oe=y_oe)


def row(name="", d=0, i1=1, i0=1, s3=0, s2=0, s1=0, s0=0, oe=0, clk=0):
    return dict(name=name, d=d, i1=i1, i0=i0, s3=s3, s2=s2, s1=s1, s0=s0,
                oe=oe, clk=clk)


def vector_line(v, exp):
    fields = [v["d"], v["i1"], v["i0"], v["s3"], v["s2"], v["s1"], v["s0"],
              v["oe"], v["clk"], exp["y"], exp["y_oe"]]
    return " ".join(f"{x:x}" for x in fields)


def check_table(variant_9525=False):
    errs = []
    m = Model(variant_9525=variant_9525)
    depth = 8 if variant_9525 else 7
    total = 2 * depth

    def pulse(d, i1, i0, s3=0, s2=0, s1=0, s0=0, oe=0):
        m.step(row(d=d, i1=i1, i0=i0, s3=s3, s2=s2, s1=s1, s0=s0, oe=oe, clk=0))
        return m.step(row(d=d, i1=i1, i0=i0, s3=s3, s2=s2, s1=s1, s0=s0, oe=oe, clk=1))

    # Cascade push: fill all 2*depth bytes 0x10..0x10+total-1
    for k in range(total):
        pulse(0x10 + k, 0, 0)
    # Check every slot
    for k in range(depth):
        exp_a = 0x10 + (total - 1 - k)
        if m.a[k] != exp_a:
            errs.append(f"cascade A{k}: got {m.a[k]:#x} want {exp_a:#x}")
        exp_b = 0x10 + (depth - 1 - k)
        if m.b[k] != exp_b:
            errs.append(f"cascade B{k}: got {m.b[k]:#x} want {exp_b:#x}")

    # Shift B only: A must hold
    snap_a = list(m.a)
    pulse(0xAA, 0, 1)
    if m.a != snap_a or m.b[0] != 0xAA:
        errs.append("shift_b altered A or failed B0")

    # Shift A only: B must hold
    snap_b = list(m.b)
    pulse(0x55, 1, 0)
    if m.b != snap_b or m.a[0] != 0x55:
        errs.append("shift_a altered B or failed A0")

    # Hold
    snap_a, snap_b = list(m.a), list(m.b)
    pulse(0xFF, 1, 1)
    if m.a != snap_a or m.b != snap_b:
        errs.append("hold modified registers")

    # Slot 7 & 15 check (without clock edge)
    o7 = m.step(row(d=0x77, s3=0, s2=1, s1=1, s0=1, clk=1))
    want7 = m.a[7] if variant_9525 else 0x00
    if o7["y"] != want7:
        errs.append(f"slot 7: got {o7['y']:#x} want {want7:#x}")
    o15 = m.step(row(d=0x77, s3=1, s2=1, s1=1, s0=1, clk=1))
    want15 = m.b[7] if variant_9525 else 0x77
    if o15["y"] != want15:
        errs.append(f"slot 15: got {o15['y']:#x} want {want15:#x}")
    oze = m.step(row(d=0x77, oe=1, clk=1))
    if oze["y_oe"] != 0:
        errs.append(f"oe=1: got {oze['y_oe']} want 0")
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


def directed_rows(variant_9525):
    rows = []
    depth = 8 if variant_9525 else 7

    def emit(d, i1, i0, sel=0, oe=0):
        s3, s2, s1, s0 = (sel >> 3) & 1, (sel >> 2) & 1, (sel >> 1) & 1, sel & 1
        rows.append(row(d=d, i1=i1, i0=i0, s3=s3, s2=s2, s1=s1, s0=s0, oe=oe, clk=0))
        rows.append(row(d=d, i1=i1, i0=i0, s3=s3, s2=s2, s1=s1, s0=s0, oe=oe, clk=1))

    # Cascade push 2*depth bytes then sweep all 16 MUX positions
    for k in range(2 * depth):
        emit(0xA0 + k, 0, 0, sel=k % 16)
    for sel in range(16):
        emit(0xC0 + sel, 1, 1, sel=sel, oe=(sel == 5))
    # Independent B then A shifts + hold checks
    for k in range(depth):
        emit(0x30 + k, 0, 1, sel=8 + k)
    for k in range(depth):
        emit(0x60 + k, 1, 0, sel=k)
    # Combinational D feedthrough check without rising clock (clk stays 1)
    rows.append(row(d=0x42, i1=1, i0=1, s3=1, s2=1, s1=1, s0=1, oe=0, clk=1))
    rows.append(row(d=0x99, i1=1, i0=1, s3=1, s2=1, s1=1, s0=1, oe=0, clk=1))
    return rows


def random_rows(rng, count):
    rows = []
    for _ in range(count):
        rows.append(row(
            d=rng.getrandbits(8),
            i1=rng.getrandbits(1), i0=rng.getrandbits(1),
            s3=rng.getrandbits(1), s2=rng.getrandbits(1),
            s1=rng.getrandbits(1), s0=rng.getrandbits(1),
            oe=rng.getrandbits(1), clk=rng.getrandbits(1),
        ))
    return rows


def verify_independent(rows, variant_9525):
    # Independent shadow list implementation
    depth = 8 if variant_9525 else 7
    a = [0] * depth
    b = [0] * depth
    prev_clk = 0
    m = Model(variant_9525=variant_9525)
    lines = []
    for idx, v in enumerate(rows):
        exp = m.step(v)
        lines.append(vector_line(v, exp))
        clk = v["clk"] & 1
        if prev_clk == 0 and clk == 1:
            inst = ((v["i1"] & 1) << 1) | (v["i0"] & 1)
            if inst == 0:
                a_end = a[depth - 1]
                for k in range(depth - 1, 0, -1):
                    a[k] = a[k - 1]
                    b[k] = b[k - 1]
                a[0] = v["d"] & 0xFF
                b[0] = a_end
            elif inst == 1:
                for k in range(depth - 1, 0, -1):
                    b[k] = b[k - 1]
                b[0] = v["d"] & 0xFF
            elif inst == 2:
                for k in range(depth - 1, 0, -1):
                    a[k] = a[k - 1]
                a[0] = v["d"] & 0xFF
        prev_clk = clk
        sel = ((v["s3"] & 1) << 3) | ((v["s2"] & 1) << 2) | ((v["s1"] & 1) << 1) | (v["s0"] & 1)
        if sel < depth:
            wy = a[sel]
        elif sel == 7:
            wy = a[7] if variant_9525 else 0
        elif sel < 8 + depth:
            wy = b[sel - 8]
        else:
            wy = b[7] if variant_9525 else (v["d"] & 0xFF)
        woe = 1 - (v["oe"] & 1)
        if exp["y"] != wy or exp["y_oe"] != woe:
            raise AssertionError(f"row {idx}: got {exp} want ({wy}, {woe})")
    return lines


def main():
    v9525 = "--variant-9525" in sys.argv[1:]
    if "--check-table" in sys.argv[1:]:
        errs = check_table(variant_9525=v9525)
        if errs:
            for e in errs:
                print("CHECK FAIL:", e)
            sys.exit(1)
        tag = "am29525" if v9525 else "am29524"
        print(f"check-table ({tag}): all cascade/shift/hold/mux/oe rules verified")
        return
    rng = DetRng(0x29525 if v9525 else 0x29524)
    rows = directed_rows(v9525) + random_rows(rng, 4000)
    lines = verify_independent(rows, v9525)
    out_dir = Path.cwd() / "work" / "sim"
    # Support optional --out <path> for sibling runs
    if "--out" in sys.argv[1:]:
        idx = sys.argv.index("--out")
        out_path = Path(sys.argv[idx + 1])
    else:
        out_path = Path(__file__).resolve().parents[1] / "work" / "sim" / "vectors.txt"
    out_path.parent.mkdir(parents=True, exist_ok=True)
    out_path.write_text("\n".join(lines) + "\n", encoding="utf-8")
    print(f"wrote {len(lines)} vectors to {out_path}")


if __name__ == "__main__":
    main()
