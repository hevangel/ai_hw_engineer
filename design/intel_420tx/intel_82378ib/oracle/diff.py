#!/usr/bin/env python3
"""Differential comparison of the RTL with 86Box's Intel SIO.

Both sides run the same command scripts from a fresh reset. Every value read
is compared. The differences must match oracle/expected_diffs.txt line for
line: a new difference, or a listed one that disappears, fails.

Usage: diff.py <oracle_86box> <tb>
"""
import os
import random
import subprocess
import sys

HERE = os.path.dirname(os.path.abspath(__file__))


def run(cmd, lines):
    out = subprocess.run(cmd, input="\n".join(lines) + "\n", text=True,
                         capture_output=True, check=True, timeout=900)
    values = out.stdout.split()
    reads = sum(1 for line in lines if line.split()[0] in ("r", "rw", "cr"))
    if len(values) != reads:
        sys.exit(f"{cmd[0]}: {len(values)} values for {reads} reads")
    return values


class Compare:
    def __init__(self, oracle, tb):
        self.oracle, self.tb = [oracle], [tb, "script"]
        self.compared = 0
        self.diffs = []

    def both(self, lines):
        a, b = run(self.oracle, lines), run(self.tb, lines)
        self.compared += len(a)
        reads = [line for line in lines if line.split()[0] in ("r", "rw", "cr")]
        return zip(reads, b, a)

    def note(self, text):
        if text not in self.diffs:
            self.diffs.append(text)


def config_space(c):
    """Reset value, value after writing 00h, value after writing FFh."""
    for o in range(256):
        lines = [f"cr {o:x}", f"cw {o:x} 0", f"cr {o:x}", f"cw {o:x} ff", f"cr {o:x}"]
        got = list(c.both(lines))           # one process per byte
        rtl = "/".join(g[1] for g in got)
        ref = "/".join(g[2] for g in got)
        if rtl != ref:
            c.note(f"cfg {o:02x} rtl={rtl} 86box={ref}")


def dma_setup():
    return ["w d 0", "w da 0", "w c 0", "w d8 0"]


def reset_reads(c):
    ports = [0x08, 0xD0, 0x0F, 0xDE, 0x92]
    ports += list(range(0x80, 0xA0))
    ports += [0x480 + n for n in (1, 2, 3, 7, 9, 0xA, 0xB)]
    for line, rtl, ref in c.both([f"r {p:x}" for p in ports]):
        if rtl != ref:
            c.note(f"reset {int(line.split()[1], 16):03x} rtl={rtl} 86box={ref}")


def page_alias(c):
    """Write each location of 80h-9Fh with its own value, then read all."""
    ports = [p for p in range(0x80, 0xA0) if p != 0x92]
    for port in ports:
        lines = [f"w {port:x} {port ^ 0x5a:x}", f"r {port:x}", f"r {port ^ 0x10:x}"]
        got = list(c.both(lines))
        rtl = "/".join(g[1] for g in got)
        ref = "/".join(g[2] for g in got)
        if rtl != ref:
            c.note(f"page {port:02x} rtl={rtl} 86box={ref}")


ADDRESS = [(0, 0x00), (1, 0x02), (2, 0x04), (3, 0x06), (5, 0xC4), (6, 0xC8), (7, 0xCC)]
PAGE = {0: 0x87, 1: 0x83, 2: 0x81, 3: 0x82, 5: 0x8B, 6: 0x89, 7: 0x8A}


def dma_random(c, seeds=40):
    """Random programming of addresses, counts, pages and masks. High pages
    are read back at once: when they are cleared is compared separately."""
    bad = {}
    for seed in range(seeds):
        rng = random.Random(627 + seed)
        lines = dma_setup()
        for _ in range(60):
            ch, addr = rng.choice(ADDRESS)
            count = addr + (1 if ch < 4 else 2)
            port = rng.choice([addr, count])
            flip = "c" if ch < 4 else "d8"
            kind = rng.choice([0, 1, 2, 3, 5, 6])
            if kind == 0:
                lines += [f"w {flip} 0", f"w {port:x} {rng.randrange(256):x}",
                          f"w {port:x} {rng.randrange(256):x}"]
            elif kind == 1:
                lines += [f"w {flip} 0", f"r {port:x}", f"r {port:x}"]
            elif kind == 2:
                lines += [f"w {PAGE[ch]:x} {rng.randrange(256):x}", f"r {PAGE[ch]:x}"]
            elif kind == 3:
                lines += [f"w {PAGE[ch] + 0x400:x} {rng.randrange(256):x}",
                          f"r {PAGE[ch] + 0x400:x}"]
            elif kind == 5:
                mask = "a" if ch < 4 else "d4"
                lines += [f"w {mask} {rng.randrange(8):x}", "r f", "r de"]
            else:
                lines += [f"w {'f' if ch < 4 else 'de'} {rng.randrange(16):x}",
                          "r f", "r de"]
        for line, rtl, ref in c.both(lines):
            port = int(line.split()[1], 16)
            if rtl != ref:
                bad.setdefault(port, (seed, rtl, ref))
    for port, (seed, rtl, ref) in sorted(bad.items()):
        c.note(f"dma random reads of {port:03x} differ")
        print(f"  first: port {port:03x} seed {seed} rtl={rtl} 86box={ref}")


def high_page_clearing(c):
    for ch, addr in ADDRESS:
        high = PAGE[ch] + 0x400
        count = addr + (1 if ch < 4 else 2)
        master = "d" if ch < 4 else "da"
        for name, what in (("low page", f"w {PAGE[ch]:x} 1"),
                           ("address", f"w {addr:x} 10"),
                           ("count", f"w {count:x} 10"),
                           ("master clear", f"w {master} 0")):
            lines = dma_setup() + [f"w {high:x} 77", what, f"r {high:x}"]
            for _, rtl, ref in c.both(lines):
                if rtl != ref:
                    c.note(f"high page ch{ch} after {name} rtl={rtl} 86box={ref}")


def port_92(c):
    lines = []
    for v in (0x02, 0x00, 0x01, 0x03, 0xFC, 0xFF, 0x00):
        lines += [f"w 92 {v:x}", "r 92"]
    lines += ["cw 4f 0f", "r 92", "cw 4f 4f", "r 92"]
    got = list(c.both(lines))
    rtl = "/".join(g[1] for g in got)
    ref = "/".join(g[2] for g in got)
    if rtl != ref:
        c.note(f"port92 rtl={rtl} 86box={ref}")


def bios_timer(c):
    """Relocation, and the count after a delay (1 MHz or 1.04 MHz)."""
    lines = ["cw 80 79", "cw 81 0", "ww 78 1000", "t 1000", "rw 78",
             "ww 78 10", "t 100", "rw 78",
             "cw 80 1", "cw 81 12", "ww 1200 2000", "t 10", "rw 1200", "rw 78"]
    for line, rtl, ref in c.both(lines):
        # A few counts of slack: the two sides do not spend the same time on
        # the accesses themselves.
        if abs(int(rtl, 16) - int(ref, 16)) > 3:
            c.note(f"bios timer {line} rtl={rtl} 86box={ref}")


def main():
    c = Compare(sys.argv[1], sys.argv[2])
    config_space(c)
    reset_reads(c)
    page_alias(c)
    dma_random(c)
    high_page_clearing(c)
    port_92(c)
    bios_timer(c)

    path = os.path.join(HERE, "expected_diffs.txt")
    with open(path, encoding="utf-8") as f:
        expected = [x.strip() for x in f if x.strip() and not x.startswith("#")]
    ok = True
    for line in c.diffs:
        if line not in expected:
            print("unexpected difference:", line)
            ok = False
    for line in expected:
        if line not in c.diffs:
            print("expected difference no longer seen:", line)
            ok = False
    print(f"oracle: {c.compared} values compared, {len(c.diffs)} documented "
          f"differences: {'PASS' if ok else 'FAIL'}")
    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main())
