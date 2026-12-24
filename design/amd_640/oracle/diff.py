#!/usr/bin/env python3
"""Differential comparison of the RTL with 86Box's AMD-640 and VT82C586B.

For every configuration byte the script writes 00h and then FFh to a freshly
reset model and records the reset, after-00 and after-FF values. Differences
between the RTL (data sheet) and 86Box must match oracle/expected_diffs.txt
line for line: a new difference, or a listed one that disappears, fails.
Random shadow-RAM and interrupt-routing programmings are compared directly.

The keyboard controller's scan code translation is compared with the table in
86Box's kbc_at.c, read from the submodule as data.

Usage: diff.py <oracle_86box> <tb> <sys> [--update]
"""
import os
import random
import re
import subprocess
import sys

HERE = os.path.dirname(os.path.abspath(__file__))


def run(cmd, lines):
    out = subprocess.run(cmd, input="\n".join(lines) + "\n", text=True,
                         capture_output=True, check=True, timeout=600)
    return out.stdout.split("\n")[:-1]


def probe(oracle, tb, prefix):
    """Reset value, value after writing 00h, value after writing FFh."""
    script = [f"{prefix[0]} r {prefix[1:]} {{o:x}}", f"{prefix[0]} w {prefix[1:]} {{o:x}} 0",
              f"{prefix[0]} r {prefix[1:]} {{o:x}}", f"{prefix[0]} w {prefix[1:]} {{o:x}} ff",
              f"{prefix[0]} r {prefix[1:]} {{o:x}}"]
    result = []
    for o in range(256):
        lines = [" ".join(s.format(o=o).split()) for s in script]
        # One process per byte: no write leaks into the next probe.
        result.append((run(oracle, lines), run([tb, "script"], lines)))
    return result


def main():
    oracle, tb = [sys.argv[1]], sys.argv[2]
    diffs = []
    compared = 0
    for name, prefix in (("640", "n"), ("645.0", "s0"), ("645.1", "s1"),
                         ("645.2", "s2"), ("645.3", "s3")):
        for offset, (ref, rtl) in enumerate(probe(oracle, tb, prefix)):
            compared += 3
            if ref != rtl:
                diffs.append(f"{name} {offset:02x} rtl={'/'.join(rtl)} 86box={'/'.join(ref)}")

    rng = random.Random(510)
    shadow_bad = []
    for _ in range(200):
        r = [rng.randrange(256) for _ in range(3)]
        r[2] &= 0xF0                        # 63h: shadow bits only
        lines = [f"n w {0x61 + i:x} {v:x}" for i, v in enumerate(r)] + ["m"]
        a, b = run(oracle, lines), run([tb, "script"], lines)
        compared += 16
        if a != b:
            shadow_bad.append((r, a, b))

    route_diffs = []
    fields = ["PIRQA", "PIRQB", "PIRQC", "PIRQD", "MIRQ0", "MIRQ1", "MIRQ2"]
    for reg in (0x55, 0x56, 0x57, 0x58):
        for nibble in (0, 4):
            value = 0x5 << nibble
            lines = [f"s w 0 {reg:x} {value:x}", "p"]
            a, b = run(oracle, lines)[0].split(), run([tb, "script"], lines)[0].split()
            compared += 7
            rtl = ",".join(f for f, v in zip(fields, b) if v not in ("0", "ff")) or "none"
            ref = ",".join(f for f, v in zip(fields, a) if v not in ("0", "ff")) or "none"
            if rtl != ref:
                route_diffs.append(f"route {reg:02x}.{nibble} rtl={rtl} 86box={ref}")
    diffs += route_diffs

    src = os.path.join(HERE, "../../../external/86box/86Box/src/device/kbc_at.c")
    with open(src, encoding="utf-8", errors="replace") as f:
        text = f.read()
    start = text.index("{", text.index("nont_to_t[256]"))
    table = re.findall(r"0x([0-9a-fA-F]{2})", text[start:text.index("}", start)])
    mine = run([sys.argv[3], "xlate"], [""])[-1].split()
    bad = [f"{i:02x}: rtl {a} 86box {b.lower()}"
           for i, (a, b) in enumerate(zip(mine, table[:128])) if a != b.lower()]
    compared += 128
    ok = len(mine) == 128 and not bad
    if not ok:
        print("scan code translation differs:", len(mine), bad[:8])

    path = os.path.join(HERE, "expected_diffs.txt")
    if "--update" in sys.argv:
        with open(path, encoding="utf-8") as f:
            header = [line for line in f.read().split("\n") if line.startswith("#")]
        with open(path, "w", encoding="utf-8") as f:
            f.write("\n".join(header + diffs) + "\n")
    with open(path, encoding="utf-8") as f:
        expected = [line.split("#")[0].strip() for line in f
                    if line.strip() and not line.startswith("#")]

    for line in diffs:
        if line not in expected:
            print("unexpected difference:", line)
            ok = False
    for line in expected:
        if line not in diffs:
            print("expected difference no longer seen:", line)
            ok = False
    for r, a, b in shadow_bad[:5]:
        print("shadow decode differs for", [hex(v) for v in r], "86box", a, "rtl", b)
        ok = False
    print(f"oracle: {compared} values compared, {len(diffs)} documented differences, "
          f"{len(shadow_bad)} shadow mismatches: {'PASS' if ok else 'FAIL'}")
    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main())
