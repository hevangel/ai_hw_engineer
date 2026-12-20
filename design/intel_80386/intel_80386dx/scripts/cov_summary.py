#!/usr/bin/env python3
"""Summarize a Verilator coverage.dat: covered/total points per source file
and metric (line, branch, toggle, ...), plus totals per metric.

  cov_summary.py merged.dat [--uncovered FILE]   (--uncovered lists the
  uncovered line and branch points of source files matching FILE)
"""
import collections
import os
import re
import sys


def points(path):
    rx = re.compile(r"^C '(.*)' (\d+)$")
    with open(path, encoding="latin-1") as fh:
        for line in fh:
            m = rx.match(line.rstrip("\n"))
            if not m:
                continue
            fields = dict(kv.split("\x02", 1) for kv in m[1].split("\x01")[1:] if "\x02" in kv)
            yield fields, int(m[2])


def main():
    path = sys.argv[1]
    want = sys.argv[sys.argv.index("--uncovered") + 1] if "--uncovered" in sys.argv else None
    tot = collections.defaultdict(lambda: [0, 0])
    per = collections.defaultdict(lambda: [0, 0])
    unc = []
    for f, n in points(path):
        metric = f.get("page", "?").split("/")[0].replace("v_", "")
        src = os.path.basename(f.get("f", "?"))
        for d in (tot[metric], per[(src, metric)]):
            d[1] += 1
            d[0] += n > 0
        if want and want in src and n == 0 and metric in ("line", "branch"):
            unc.append(f"{src}:{f.get('l')} {metric} {f.get('o', '')}")
    print(f"{'source':34s} {'metric':8s} {'covered':>9s} {'total':>9s} {'%':>6s}")
    for (src, metric), (c, t) in sorted(per.items()):
        print(f"{src:34s} {metric:8s} {c:9d} {t:9d} {100.0 * c / t:6.1f}")
    for metric, (c, t) in sorted(tot.items()):
        print(f"{'TOTAL':34s} {metric:8s} {c:9d} {t:9d} {100.0 * c / t:6.1f}")
    for u in unc:
        print("UNCOVERED", u)


if __name__ == "__main__":
    main()
