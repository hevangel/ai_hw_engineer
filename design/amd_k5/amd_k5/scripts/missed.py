#!/usr/bin/env python3
"""List the coverage points of src/ that were never reached: missed.py MERGED.dat"""
import re
import sys

counts = {}                          # summed over the instances of a module
for line in open(sys.argv[1], errors="replace"):
    m = re.match(r"C '(.*)' (\d+)$", line)
    if not m:
        continue
    keys = dict(x.split("\2", 1) for x in m[1].split("\1") if "\2" in x)
    if keys.get("f", "").startswith("src/"):
        key = keys["f"], int(keys["l"]), keys.get("o", ""), keys.get("n", "")
        counts[key] = counts.get(key, 0) + int(m[2])
total = len(counts)
missed = [k[:3] for k, n in counts.items() if n == 0]
sources = {f: open(f).read().split("\n") for f in {x[0] for x in missed}}
for f, line, kind in sorted(set(missed)):
    print(f"{f}:{line} {kind}: {sources[f][line - 1].strip()[:130]}")
print(f"{total - len(missed)} of {total} points of src/ reached")
