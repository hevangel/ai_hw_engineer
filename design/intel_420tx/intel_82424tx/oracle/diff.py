#!/usr/bin/env python3
"""Differential comparison of the RTL with 86Box's 82424TX.

Both sides run the same command scripts from reset. The differences must match
oracle/expected_diffs.txt line for line: a new difference, or a listed one that
disappears, fails.

Usage: diff.py <oracle_86box> <tb>
"""
import os
import random
import subprocess
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
DRB = range(0x60, 0x68)          # 86Box sizes these from installed memory


def run(cmd, lines):
    out = subprocess.run(cmd, input="\n".join(lines) + "\n", text=True,
                         capture_output=True, check=True, timeout=600)
    values = out.stdout.split()
    reads = sum(1 for line in lines if line == "m" or line.startswith("cr "))
    if len(values) != reads:
        sys.exit(f"{cmd[0]}: {len(values)} values for {reads} reads")
    return values


def main():
    oracle, tb = [sys.argv[1]], [sys.argv[2], "script"]
    diffs, compared = [], 0

    # Reset value, value after writing 00h, value after writing FFh.
    for o in range(256):
        if o in DRB:
            continue
        lines = [f"cr {o:x}", f"cw {o:x} 0", f"cr {o:x}", f"cw {o:x} ff", f"cr {o:x}"]
        ref, rtl = run(oracle, lines), run(tb, lines)   # one process per byte
        compared += 3
        if ref != rtl:
            diffs.append(f"cfg {o:02x} rtl={'/'.join(rtl)} 86box={'/'.join(ref)}")

    # Random PAM programming, comparing the registers and the resulting map.
    bad = []
    for seed in range(200):
        rng = random.Random(625 + seed)
        # 86Box's map starts as all off, so switching 512-640 KB off before
        # it was ever on does nothing there; program it once first.
        lines = ["cw 59 3"]
        for _ in range(20):
            reg = rng.randrange(0x59, 0x60)
            lines += [f"cw {reg:x} {rng.randrange(256):x}", f"cr {reg:x}", "m"]
        ref, rtl = run(oracle, lines), run(tb, lines)
        compared += len(ref)
        if ref != rtl:
            bad.append((seed, next(i for i, (x, y) in enumerate(zip(ref, rtl)) if x != y)))
    if bad:
        diffs.append("pam random programming differs")
        print("  first: seed %d, read %d; %d seeds differ" % (bad[0] + (len(bad),)))

    path = os.path.join(HERE, "expected_diffs.txt")
    with open(path, encoding="utf-8") as f:
        expected = [x.strip() for x in f if x.strip() and not x.startswith("#")]
    ok = True
    for line in diffs:
        if line not in expected:
            print("unexpected difference:", line)
            ok = False
    for line in expected:
        if line not in diffs:
            print("expected difference no longer seen:", line)
            ok = False
    print(f"oracle: {compared} values compared, {len(diffs)} documented "
          f"differences: {'PASS' if ok else 'FAIL'}")
    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main())
