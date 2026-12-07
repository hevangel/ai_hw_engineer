#!/usr/bin/env python3
"""Show the RTL trace rows around the first oracle mismatch of a test.

Usage: oracle_explain.py NAME [CONTEXT]
Prints pc, source instruction, AC, IO, OV from the RTL trace and the SIMH
history for the last CONTEXT rows before the divergence.
"""
import re
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import oracle_compare as oc  # noqa: E402

ROOT = Path(__file__).resolve().parents[1]


def main() -> int:
    name = sys.argv[1]
    ctx = int(sys.argv[2]) if len(sys.argv) > 2 else 4
    rtl = oc.read_rtl(ROOT / "work" / f"{name}.trace")
    simh = oc.read_simh(ROOT / "work" / f"{name}.simh.out")
    lst = {}
    for line in (ROOT / "work" / f"{name}.lst").read_text().splitlines():
        m = re.match(r"^([0-7]{4})\s+([0-7]{6})\s+(.*)$", line)
        if m:
            lst[int(m.group(1), 8)] = m.group(3).strip()
    bad = next((i for i in range(min(len(rtl), len(simh)))
                if (rtl[i]["pc"], rtl[i]["ac"], rtl[i]["io"], rtl[i]["ov"]) !=
                   (simh[i]["pc"], simh[i]["ac"], simh[i]["io"], simh[i]["ov"])), None)
    if bad is None:
        print("no mismatch")
        return 0
    for i in range(max(0, bad - ctx), bad + 1):
        a, b = rtl[i], simh[i]
        print(f"{i:4d} pc={a['pc']:04o} {lst.get(a['pc'], ''):<28} "
              f"rtl ac={a['ac']:06o} io={a['io']:06o} ov={a['ov']} | "
              f"simh ac={b['ac']:06o} io={b['io']:06o} ov={b['ov']}")
    return 1


if __name__ == "__main__":
    sys.exit(main())
