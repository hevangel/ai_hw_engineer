#!/usr/bin/env python3
"""Compare a tb_top trace (decimal pc ac l per instruction) with a SIMH PDP-8
'show history' dump (octal PC L AC ...). Stops at the first difference.
Usage: pdp8_oracle_compare.py RTL.trace SIMH.out
"""
import re
import sys

LINE = re.compile(r"^([0-7]{5})\s+([01])\s+([0-7]{4})\s+([0-7]{4})")


def main() -> int:
    rtl = [tuple(int(x) for x in l.split()) for l in open(sys.argv[1]) if l.strip()]
    simh = []
    for l in open(sys.argv[2], errors="replace"):
        m = LINE.match(l)
        if m:
            simh.append((int(m.group(1), 8), int(m.group(3), 8), int(m.group(2))))
    n = min(len(rtl), len(simh))
    for i in range(n):
        if rtl[i] != simh[i]:
            print(f"MISMATCH at instruction {i}")
            for j in range(max(0, i - 3), min(n, i + 2)):
                print(f"  {j:7d} rtl pc={rtl[j][0]:04o} ac={rtl[j][1]:04o} l={rtl[j][2]} | "
                      f"simh pc={simh[j][0]:04o} ac={simh[j][1]:04o} l={simh[j][2]}")
            return 1
    print(f"{n} instructions match (rtl={len(rtl)} simh={len(simh)})")
    return 0


if __name__ == "__main__":
    sys.exit(main())
