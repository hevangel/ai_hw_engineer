#!/usr/bin/env python3
"""The floating-point unit against the x87 of this computer (x87.cpp).

usage: test_fpu.py SIMULATOR SEED COUNT [part ...]      parts: latency random-0 random-1 ...; COUNT programs have 100 instructions each
"""
import subprocess
import sys


def run(*args):
    p = subprocess.run([SIM, *map(str, args)], capture_output=True, text=True)
    lines = p.stdout.strip().splitlines()
    wrong = [l for l in lines if ": " in l and not l.startswith(" ")]
    assert p.returncode == 0, (wrong or ["the simulator stopped"])[0] + "\n" + "\n".join(l[:400] for l in lines[:12])
    return lines


SIM, SEED, COUNT = sys.argv[1], int(sys.argv[2]), int(sys.argv[3])
for part in sys.argv[4:] or ["latency"] + ["random-%d" % i for i in range(4)]:
    if part == "latency":
        print("PASS: latency, %d cases of OPT table 22 and OBE table 1" % (len(run("latency")) - 1))
    else:
        last = run(1000 * SEED + int(part.split("-")[1]), 100 * COUNT)[-1]
        assert " 0 wrong" in last and " 298 forms" in last or COUNT < 1000, "not every form has run: " + last
        print("PASS: %s, %s" % (part, last))
