#!/usr/bin/env python3
"""Console (front panel) test through the simulator's server interface:
START, the HALT switch, CONTINUE, single instruction step with HALT down,
and the switch register."""
import json
import subprocess
import sys
from pathlib import Path

SYSTEM = Path(__file__).resolve().parent.parent
SIM = SYSTEM / "work/obj/Vpdp11_am29xx"


def main():
    img = SYSTEM / "work/t/count.img"
    subprocess.run([sys.executable, str(SYSTEM / "scripts/pdp11asm.py"),
                    str(SYSTEM / "tests/count.s"), str(img)], check=True)
    p = subprocess.Popen([str(SIM), "--server", "--image", str(img)], stdin=subprocess.PIPE,
                         stdout=subprocess.PIPE, text=True)

    def cmd(c):
        p.stdin.write(c + "\n")
        p.stdin.flush()
        return json.loads(p.stdout.readline())

    fails = []

    def check(cond, what):
        if not cond:
            fails.append(what)

    s = cmd("STATE")
    check(s["halted"] == 1, "halted at power-up")
    cmd("START 1000")
    s = cmd("RUN 2000")
    check(s["halted"] == 0 and s["r"][0] > 10, "START runs the program")
    cmd("HALT 1")
    s = cmd("RUN 200")
    check(s["halted"] == 1, "HALT switch stops the machine")
    v = s["r"][0]
    s = cmd("RUN 2000")
    check(s["r"][0] == v, "halted machine does not run")
    check(s["r"][7] in (0o1000, 0o1002), f"PC at an instruction ({s['r'][7]:o})")
    pc = s["r"][7]
    s = cmd("STEP 1")
    check(s["halted"] == 1 and s["r"][7] != pc, "single step from a halt")
    steps = [cmd("STEP 1") for _ in range(4)]
    incs = steps[-1]["r"][0] - s["r"][0]
    check(incs == 2, f"4 single steps (INC, BR) add 2 to R0 (got {incs})")
    cmd("HALT 0")
    cmd("CONT")
    s = cmd("RUN 2000")
    check(s["halted"] == 0 and s["r"][0] > steps[-1]["r"][0] + 10, "CONTINUE resumes")
    s = cmd("SW 123456")
    check(s["sw"] == 0o123456, "switch register")
    p.stdin.write("QUIT\n")
    p.stdin.flush()
    p.wait(timeout=10)
    if fails:
        for f in fails:
            print("FAIL console:", f)
        sys.exit(1)
    print("PASS console")


if __name__ == "__main__":
    main()
