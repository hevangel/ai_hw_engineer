#!/usr/bin/env python3
"""Tests of the type registers (OPT tables 15 to 17) and of the write buffers (OPT tables 9 and 10) by themselves.

usage: test_types.py SIMULATOR SEED COUNT [part ...]       parts: registers page combine commands check
"""
import random
import subprocess
import sys

from memtypes import CODES, FIXED, TABLE_15, TABLE_16, Registers, commands, effective

SIM = sys.argv[1]
TYPES = {0: "UC", 1: "WC", 2: "CD", 4: "WT", 5: "WP", 6: "WB"}      # as the RTL numbers them
ONE, WC, WT = 0, 1, 2


def simulate(lines):
    p = subprocess.run([SIM], input="\n".join(lines) + "\n", capture_output=True, text=True)
    assert p.returncode == 0, p.stderr[-300:]
    return [x.split() for x in p.stdout.splitlines()]


def test_registers(rng, count):
    """Reserved bits, undefined types, hidden bits, reset values."""
    known = [*range(0x200, 0x210), *FIXED, 0x2FF, 0x277, 0xC0010010, 0xC001001A]
    r, lines, want = Registers(), ["R"], []

    def write(a, d):
        ok = r.write(a, d) if a in r.r else False
        lines.append("T %x %x" % (a, d))
        want.append((int(a in r.r or a == 0xFE), int(not ok), r.read(a) if a in r.r or a == 0xFE else 0))
    for a in known:                                     # each bit alone, each type in each place
        for i in range(64):
            write(a, 1 << i)
        for t in range(256):
            write(a, t)
            if a in FIXED or a == 0x277:
                for i in range(8):
                    write(a, t << 8 * i)
        write(a, 0)
    for a in (0xFE, 0x1FF, 0x210, 0x251, 0x25A, 0x267, 0x270, 0x276, 0x278, 0xC0010011, 0xC001001B, 0x40000200):
        write(a, 0)
    for a in FIXED:                                     # RdMem and WrMem can be seen only if SYSCFG says so, and are kept
        for on in (1, 0, 1):
            write(0xC0010010, on << 19)
            write(a, 0x1E161E061E0E061E if on else 0x0604050600010406)
            write(a, (1 << 64) - 1)                     # refused; shows what is there
        write(0xC0010010, 0)
        write(a, (1 << 64) - 1)
        write(0xC0010010, 1 << 19)
        write(a, (1 << 64) - 1)
    for _ in range(count):
        a = rng.choice(known)
        write(a, rng.getrandbits(64) & rng.choice((0x0707070707070707, 0x1F1F1F1F1F1F1F1F, 0xFFFFFFFFF, -1 & (1 << 64) - 1, 7 << 18, 0xFFF800)) &
              ~rng.choice((0, 0x7FF, 0xF00)))
    got = [(int(a), int(b), int(c, 16)) for _, a, b, c in simulate(lines)]
    for i, (g, w) in enumerate(zip(got, want, strict=True)):
        if w[0] or g[0]:
            assert g == w, "%s: known, refused, value: %s, expected %s" % (lines[i + 1], g, w)
    print("PASS: registers, %d writes, %d refused" % (len(want), sum(w[1] for w in want)))


def test_page(rng, count):
    """Tables 15 and 16 case by case; overlapping ranges; random settings."""
    lines, want, cases = [], [], 0

    def ask(r, x, index, flat, four, cd):
        t, rd, wr = r.page(x, index, cd, flat)
        lines.append("A %x %d %d %d %d" % (x, index, flat, four, cd))
        want.append((t, rd, wr, int(not r.border(x, 0x400000 if four else 0x200000)), lines[-1]))

    def setup(values):
        r = Registers()
        lines.append("R")
        for a, d in values:
            assert r.write(a, d), hex(a)
            lines.append("T %x %x" % (a, d))
        return r
    # Every cell: in a fixed range, whose RdMem and WrMem are free, and in a variable one
    for pat in ("UC", "UC-", "WC", "WT", "WP", "WB"):
        for mtrr in ("UC", "WC", "WT", "WP", "WB"):
            for rd in (0, 1):
                for wr in (0, 1):
                    b = CODES[mtrr] | rd << 4 | wr << 3
                    r = setup([(0xC0010010, 7 << 18), (0x277, CODES[pat] * 0x0101010101010101), (0x2FF, 0xC00), (0x268, b * 0x0101010101010101)])
                    for cd in (0, 1):
                        t = effective(pat, mtrr, rd, wr, cd)
                        ask(r, 0xC3000, rng.randrange(8), 0, 0, cd)
                        assert want[-1][0] == t
                        cases += 1
            for tom in (0, 0x10000000):
                r = setup([(0xC0010010, 1 << 20), (0xC001001A, tom), (0x277, CODES[pat] * 0x0101010101010101), (0x2FF, 0x800),
                           (0x204, 0x800000 | CODES[mtrr]), (0x205, 0xFFFC00800)])
                ask(r, 0xA00000, 0, 0, 0, 0)
    # Any two variable ranges
    for x in ("UC", "WC", "WT", "WP", "WB"):
        for y in ("UC", "WC", "WT", "WP", "WB"):
            r = setup([(0xC0010010, 1 << 20), (0xC001001A, 1 << 32), (0x2FF, 0x806), (0x200, CODES[x]), (0x201, 0xFFC000800),
                       (0x20E, 0x2000000 | CODES[y]), (0x20F, 0xFFE000800)])
            for a in (0x1000000, 0x2000000, 0x3FFF000, 0x4000000):
                ask(r, a, 0, 0, 1, 0)
    # The fixed ranges, each with its own type
    for shift in range(5):
        kinds = [0, 1, 4, 5, 6]
        v = [(0xC0010010, 7 << 18), (0x2FF, 0xC06)]
        for k, a in enumerate(FIXED):
            v.append((a, sum((kinds[(i + k + shift) % 5] | (i + k & 3) << 3) << 8 * i for i in range(8))))
        r = setup(v)
        for x in range(0, 0x102000, 0x1000):
            ask(r, x, 0, x >> 12 & 1, 0, 0)
    for _ in range(max(count // 10, 20)):
        v = [(0xC0010010, rng.randrange(8) << 18), (0xC001001A, rng.randrange(1, 9) << 23), (0x2FF, rng.choice((0x800, 0xC00, 0x400, 0xC00)) | rng.choice((0, 1, 4, 5, 6))),
             (0x277, sum(rng.choice((0, 1, 4, 5, 6, 7)) << 8 * i for i in range(8)))]
        v += [(a, sum((rng.choice((0, 1, 4, 5, 6)) | rng.randrange(4) << 3) << 8 * i for i in range(8))) for a in FIXED]
        points = [0x9F000, 0xA0000, 0xFF000, 0x100000]
        for i in range(8):
            if rng.random() < 0.6:
                size = 1 << rng.randrange(12, 26)
                base = rng.randrange(0, 1 << 26, size)
                v += [(0x200 + 2 * i, base | rng.choice((0, 1, 4, 5, 6, 6, 4))), (0x201 + 2 * i, 0x1000000000 - size | 0x800)]
                points += [base, base + size - 0x1000, base + size, max(base - 0x1000, 0)]
        r = setup(v)
        for _ in range(12):
            ask(r, rng.choice(points), rng.randrange(8), rng.random() < 0.2, rng.randrange(2), rng.random() < 0.1)
    got = [x for x in simulate(lines) if x[0] == "A"]
    for g, w in zip(got, want, strict=True):
        assert (TYPES[int(g[1])], *map(int, g[2:])) == w[:4], "%s: %s, expected %s" % (w[4], (TYPES[int(g[1])], *g[2:]), w[:4])
    print("PASS: page, %d of %d and %d cells of tables 15 and 16 in %d combinations, %d questions" % (
        len(TABLE_15), len(TABLE_15), sum(map(len, TABLE_16.values())), cases, len(want)))


class Model:
    """Table 9 for the events that the buffers see themselves."""
    def __init__(self):
        self.out, self.open = [], None

    def shut(self):
        if self.open:
            self.out.append((self.open["a"], self.open["be"], self.open["d"], self.open["io"]))
        self.open = None

    def store(self, k, io, a, be, d, clock):
        line, q, o = a & ~63, a >> 3 & 7, self.open
        if o and o["k"] == WT and clock - o["at"] > 16:                 # 16 clocks after the last store
            self.shut()
            o = None
        if o:
            fits = o["k"] == k and o["io"] == io and o["a"] == line and k != ONE
            if fits and k == WT:                                        # the next byte of the same quadword
                last = o["be"].bit_length()
                fits = last // 8 == q and last % 8 != 0 and (be << 8 * q) & -(be << 8 * q) == 1 << last
            if not fits:
                self.shut()
        if not self.open:
            self.open = {"k": k, "io": io, "a": line, "be": 0, "d": {}, "at": 0}
        o = self.open
        o["be"] |= be << 8 * q
        for i in range(8):
            if be >> i & 1:
                o["d"][8 * q + i] = d >> 8 * i & 255
        o["at"] = clock
        if k == ONE or o["be"] == (1 << 64) - 1 or (k == WT and be & 128):
            self.shut()


def check(lines, stores, model, what):
    """`stores`: arguments of the S commands; the model gets them with the clocks of the simulation."""
    out = simulate(["R"] + lines + ["E"])
    at = [int(x[1]) for x in out if x[0] == "S"]
    at = iter(at)
    for s in stores:
        model.shut() if s is None else model.store(*s, next(at))
    model.shut()
    want = []
    for a, be, d, io in model.out:
        for name, x, mask in commands(a, be):
            first = len(want)
            for q in range(8):
                b = {"QWs": 255 if mask >> q & 1 else 0, "Bytes": mask if x >> 3 & 7 == q else 0,
                     "LWs": (15 * (mask >> 2 * (q & 3) & 1) | 240 * (mask >> 2 * (q & 3) + 1 & 1)) if x >> 5 & 1 == q >> 2 else 0}[name]
                if b:
                    want.append((name, x, mask, q, b, sum(d[8 * q + i] << 8 * i for i in range(8) if b >> i & 1), io, 0))
            want[-1] = want[-1][:7] + (1,)                              # its last quadword
            assert len(want) > first
    got = []
    for x in out:
        if x[0] == "P":
            b = int(x[6], 16)
            data = int(x[7], 16) & sum(255 << 8 * i for i in range(8) if b >> i & 1)
            got.append((("Bytes", "LWs", "QWs")[int(x[2])], int(x[3], 16), int(x[4], 16), int(x[5]), b, data, int(x[9]), int(x[8])))
    for i, (g, w) in enumerate(zip(got + [None], want + [None])):
        assert g == w, "%s: transfer %d: %s, expected %s\n%s" % (what, i, g, w, "\n".join(lines))
    return len(got)


def test_combine(rng, count):
    """Table 9 line by line, then random stores."""
    d = 0x8877665544332211
    line = lambda k, a, be, io=0: (k, io, a, be, d)
    text = lambda s: "S %d %d %x %x %x" % s
    qw = lambda k, a: line(k, a, 255)
    cases = {
        "WC in any order": [line(WC, 0x1010, 15), line(WC, 0x1000, 240), qw(WC, 0x1038), line(WC, 0x1010, 240)],
        "WC over the same bytes": [qw(WC, 0x1000), (WC, 0, 0x1000, 60, 0)],
        "WC to another line": [qw(WC, 0x1000), qw(WC, 0x1040), qw(WC, 0x1008)],
        "WC, all 64 bytes": [qw(WC, 0x1000 + 8 * i) for i in (3, 1, 2, 0, 7, 6, 5, 4)] + [qw(WC, 0x1000)],
        "WC after a WT store": [line(WT, 0x1000, 15), line(WC, 0x1000, 240)],
        "WT after a WC store": [line(WC, 0x1000, 15), line(WT, 0x1000, 240)],
        "WT bytes upwards": [line(WT, 0x1000, 1 << i) for i in range(8)] + [line(WT, 0x1008, 1)],
        "WT, byte 7": [line(WT, 0x1000, 0xC0), line(WT, 0x1008, 3)],
        "WT with a gap": [line(WT, 0x1000, 1), line(WT, 0x1000, 4)],
        "WT downwards": [line(WT, 0x1000, 2), line(WT, 0x1000, 1)],
        "WT over the same bytes": [line(WT, 0x1000, 3), line(WT, 0x1000, 2)],
        "UC, nothing combined": [line(ONE, 0x1000, 1), line(ONE, 0x1000, 2), line(ONE, 0x1000, 2)],
        "UC between WC": [line(WC, 0x1000, 1), line(ONE, 0x2000, 1), line(WC, 0x1000, 2)],
        "memory and device": [line(WC, 0x1000, 1), line(WC, 0x1000, 2, 1)],
    }
    for name, s in cases.items():
        check([text(x) for x in s], s, Model(), name)
    s = [line(WC, 0x1000, 1), line(WC, 0x1000, 2)]
    check([text(s[0]), "C", text(s[1])], [s[0], None, s[1]], Model(), "closed from outside")
    # Time-out: 16 clocks for WT, never for WC
    for n in (0, 5, 14, 15, 16, 17, 40):
        for k in (WT, WC):
            s = [line(k, 0x1000, 1), line(k, 0x1000, 2), line(k, 0x1000, 4)]
            check([text(s[0]), "N %d" % (n // 2), text(s[1]), "N %d" % n, text(s[2])], s, Model(), "%d clocks between" % n)
    out = simulate(["R", text(line(WT, 0x1000, 1)), "N 30"])
    assert any(x[0] == "P" for x in out), "a WT store never leaves by itself"
    out = simulate(["R", text(line(WC, 0x1000, 1)), "N 300"])
    assert not any(x[0] == "P" for x in out), "a WC store left without a reason"
    n = 0
    for _ in range(max(count // 20, 10)):
        s, lines = [], []
        if rng.random() < 0.6:
            lines.append("Y %d" % rng.randrange(1 << 30))
        k, a = WC, 0x1000
        for _ in range(60):
            if rng.random() < 0.15:
                k = rng.choice((ONE, WC, WC, WT, WT))
            if rng.random() < 0.1:
                a = rng.choice((0x1000, 0x1040, 0x2000))
            size = rng.choice((1, 2, 4, 8))
            if k == WT and rng.random() < 0.8 and s and s[-1]:              # upwards
                x = s[-1]
                b = x[2] + x[3].bit_length()
                size = min(size, 8 - b % 8)
                a = b & ~7
                o = b & 7
            else:
                a = a & ~63 | rng.randrange(8) << 3
                o = rng.randrange(9 - size)
            s.append((k, int(rng.random() < 0.03), a, ((1 << size) - 1) << o & 255, rng.getrandbits(64)))
            lines.append(text(s[-1]))
            if rng.random() < 0.1:
                lines.append("N %d" % rng.randrange(25))
            if rng.random() < 0.03:
                lines.append("C")
                s.append(None)
        n += check(lines, s, Model(), "random")
    # What closes a buffer by itself does so at once, not only when the next store comes
    for name, stores, soon in (("last byte of a WT quadword", ["S 2 0 1000 80 0"], True), ("another byte of it", ["S 2 0 1000 40 0"], False),
                               ("a full WC line", ["S 1 0 %x ff 0" % (0x1000 + 8 * i) for i in range(8)], True), ("UC", ["S 0 0 1000 1 0"], True)):
        out = simulate(["R"] + stores + ["N 40"])
        wait = next(int(x[1]) for x in out if x[0] == "P") - max(int(x[1]) for x in out if x[0] == "S")
        assert (wait <= 4) == soon, "%s: closed after %d clocks" % (name, wait)
    out = simulate(["R"] + ["S 1 0 %x ff 0" % (0x1000 + 8 * i) for i in range(7)] + ["N 200"])
    assert not any(x[0] == "P" for x in out), "WC waits for more"
    print("PASS: combine, %d cases of table 9, %d quadwords of random stores" % (len(cases) + 17 + 5, n))


def test_commands(rng, count):
    """Table 10: buffers of every kind."""
    lines, stores, n = [], [], 0
    bufs = [1 << i for i in range(64)] + [((1 << 64) - 1) ^ 1 << i for i in range(0, 64, 5)]
    bufs += [sum(255 << 8 * i for i in range(8) if m >> i & 1) for m in range(1, 256)]                         # rule 1
    bufs += [sum(15 << 4 * i for i in range(16) if rng.random() < 0.5) or 15 for _ in range(200)]               # rule 2
    for _ in range(max(count // 5, 100)):                                                                       # rule 3
        bufs.append(sum(rng.choice((0, 0, 255, 255, 15, 240, 0x3C, rng.randrange(256))) << 8 * i for i in range(8)) or 1)
    for be in bufs:
        a = rng.randrange(1 << 30) << 6
        for i in rng.sample(range(8), 8):
            if be >> 8 * i & 255:
                stores.append((WC, 0, a + 8 * i, be >> 8 * i & 255, rng.getrandbits(64)))
                lines.append("S %d %d %x %x %x" % stores[-1])
        lines.append("C")
        stores.append(None)
    n = check(lines, stores, Model(), "commands")
    print("PASS: commands, %d buffers, %d quadwords" % (len(bufs), n))


def test_check(rng, count):
    """Check bits of the L2: every wrong bit is corrected, every pair is found."""
    out = simulate(["X %d" % max(count // 20, 10)])[0]
    assert len(out) == 2, out
    print("PASS: check, %s words with no, one or two wrong bits" % out[1])


def main():
    seed, count = int(sys.argv[2]), int(sys.argv[3])
    for part in sys.argv[4:] or "registers page combine commands check".split():
        globals()["test_" + part](random.Random("%d %s" % (seed, part)), count)


if __name__ == "__main__":
    main()
