#!/usr/bin/env python
"""Compare RTL and independent-oracle instruction traces.

Usage:
  uv run --no-project python system/mcm_70/scripts/compare_differential.py \
      rtl_trace.txt ref_trace.txt

Each trace line must contain the per-step CPU state tuple:
  RTL:  <idx> op=XX <pc> <A> <c z s p as 4 bits> <bank> ...
  ref:  op=XX <pc> <A> <c z s p as 4 bits> <bank> ...
The comparison checks op, pc, accumulator, flags and bank for every
common step, in order.
"""
import re
import sys

RTL_RE = re.compile(
    r"^\d+ op=([0-9a-fA-F]{2})\s+([0-9a-fA-F]{4})\s+([0-9a-fA-F]{2})\s+([01]{4})\s+(\d)")
REF_RE = re.compile(
    r"^op=([0-9a-fA-F]{2})\s+([0-9a-fA-F]{4})\s+([0-9a-fA-F]{2})\s+([01]{4})\s+(\d)")


def rtl_tuple(line):
    m = RTL_RE.match(line)
    if not m:
        return None
    op, pc, a, flags, bank = m.groups()
    return (op.upper(), pc.upper(), a.upper(), flags, bank)


def ref_tuple(line):
    m = REF_RE.match(line)
    if not m:
        return None
    op, pc, a, flags, bank = m.groups()
    return (op.upper(), pc.upper(), a.upper(), flags, bank)


def main():
    if len(sys.argv) != 3:
        print(__doc__)
        return 2
    rtl_path, ref_path = sys.argv[1], sys.argv[2]
    rtl = []
    with open(rtl_path) as f:
        for line in f:
            t = rtl_tuple(line)
            if t is not None:
                rtl.append(t)
    ref = []
    with open(ref_path) as f:
        for line in f:
            t = ref_tuple(line)
            if t is not None:
                ref.append(t)
    n = min(len(rtl), len(ref))
    for k in range(n):
        if rtl[k] != ref[k]:
            print("first mismatch at step %d" % k)
            print("rtl: %s" % (rtl[k],))
            print("ref: %s" % (ref[k],))
            return 1
    print("all %d common steps agree" % n)
    return 0


if __name__ == "__main__":
    sys.exit(main())
