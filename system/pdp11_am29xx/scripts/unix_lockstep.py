#!/usr/bin/env python3
"""Lockstep the First Edition UNIX boot on the RTL against SIMH.

Usage: SIMH_PDP11=<pdp11> unix_lockstep.py IMAGES_DIR WORK [--steps N]

IMAGES_DIR holds the TUHS images-20080625 files (rf0.dsk, rk0.dsk,
m792low.load). Both machines get fresh copies of the disks, 16K words of
memory, the switches at 173700, and start at the boot ROM (073700), which
reads the kernel from the RF11 and starts it; UNIX then initialises,
runs init from the disks and prints the login prompt.

SIMH runs N steps (default 30,000,000; idle WAIT passes count as steps
but leave no history row) in chunks of 250,000 with its instruction
history cleared between chunks, so every instruction is recorded. SIMH's
line clock runs from the host's wall clock, so its ticks are taken from
the history: each entry into the clock handler (the address in the 0100
vector) marks a tick, and the RTL gets its tick (bench --tick-insts) at
the same instruction count. Every instruction's PC, SP and PSW must then
agree, and both consoles must have printed the login prompt.

The history cannot show how many idle WAIT passes SIMH made before a tick
that ends a WAIT, so the RTL takes such a tick after fewer or more passes.
That matters only when a device completion (such as console output) is
pending across the tick: the completion then moves by those passes. Such a
run is repeated with fresh SIMH ticks, up to three attempts; a fault in the
RTL diverges on every attempt.
"""
import os
import shutil
import subprocess
import sys
from pathlib import Path

SYSTEM = Path(__file__).resolve().parent.parent
SIM = SYSTEM / "work/obj/Vpdp11_am29xx"
SIMH = os.environ.get("SIMH_PDP11", "pdp11")
CHUNK = 250000


def main():
    for attempt in range(1, 4):
        r = run_once()
        if r == 0:
            if attempt > 1:
                print(f"(passed on attempt {attempt})")
            return 0
        print(f"attempt {attempt} failed")
    return 1


def run_once():
    images, work = Path(sys.argv[1]).resolve(), Path(sys.argv[2]).resolve()
    steps = 30000000
    if "--steps" in sys.argv:
        steps = int(sys.argv[sys.argv.index("--steps") + 1])
    for d in ("simh", "rtl"):
        (work / d).mkdir(parents=True, exist_ok=True)
        for f in ("rf0.dsk", "rk0.dsk"):
            shutil.copyfile(images / f, work / d / f)

    # SIMH: the configuration of the TUHS simh.cfg (RF11 with two platters,
    # RK05, KE11-A, eight DC11 lines), without the TC11 it does not use.
    lines = ["set cpu 11/20", "set cpu 32K", "set rk0 enabled", "att rk0 rk0.dsk",
             "set rf 2p", "set rf enabled", "att rf rf0.dsk", "set ke enabled",
             "set dci enabled", "set dci lines=8",
             # Controllers whose addresses clash with the RF11, as simh.cfg.
             "set hk disabled", "set tm disabled", "set rx disabled", "set rl disabled",
             "set tq disabled",
             f"load {images / 'm792low.load'}", "dep system sr 173700", "dep pc 73700"]
    for _ in range((steps + CHUNK - 1) // CHUNK):
        lines += ["set cpu history=0", f"set cpu history={CHUNK}", f"step {CHUNK}",
                  "show cpu history"]
    lines += ["ex 100", "quit"]
    (work / "simh/boot.ini").write_text("\n".join(lines) + "\n")
    out = subprocess.run([SIMH, "boot.ini"], cwd=work / "simh", capture_output=True,
                         text=True, errors="replace", stdin=subprocess.DEVNULL,
                         timeout=3600).stdout
    rows, vec = [], None
    for line in out.splitlines():
        if len(line) > 20 and line[20] == "|":
            rows.append(tuple(int(x, 8) for x in line[:20].split()))
        elif line.startswith("100:"):
            vec = int(line.split()[1], 8)
    simh_login = ":login:" in out
    ticks = [i for i, r in enumerate(rows) if r[0] == vec]
    (work / "ticks.txt").write_text("".join(f"{t}\n" for t in ticks))
    print(f"SIMH: {len(rows)} instructions, {len(ticks)} clock ticks, "
          f"login prompt {'seen' if simh_login else 'missing'}")

    img = work / "boot.img"
    subprocess.run([sys.executable, "-I", str(SYSTEM / "scripts/abs2img.py"),
                    str(images / "m792low.load"), str(img)], check=True)
    with open(img, "a") as f:
        f.write("start 073700\n")
    r = subprocess.run([str(SIM), "--image", str(img), "--sw", "173700", "--memk", "32",
                        "--rf", "rf0.dsk", "--rf-platters", "2", "--rk", "rk0.dsk",
                        "--tick-insts", str(work / "ticks.txt"), "--trace", "rtl.trace",
                        "--tty", "rtl.tty", "--max-insts", str(len(rows)),
                        "--max-micro", str(len(rows) * 100 + 10000000)],
                       cwd=work / "rtl", capture_output=True, text=True)
    print("RTL:", r.stdout.strip())
    n = 0
    with open(work / "rtl/rtl.trace") as ft:
        for line, srow in zip(ft, rows):
            rrow = tuple(int(x, 8) for x in line.split()[:3])
            if rrow != srow:
                print("DIVERGE at instruction %d: RTL %06o %06o %06o, SIMH %06o %06o %06o"
                      % ((n,) + rrow + srow))
                print("FAIL")
                return 1
            n += 1
    rtl_login = ":login:" in (work / "rtl/rtl.tty").read_text(errors="replace")
    ok = n == len(rows) and simh_login and rtl_login and len(ticks) > 0
    print(f"{'PASS' if ok else 'FAIL'} UNIX boot: {n} instructions identical, "
          f"{len(ticks)} clock interrupts, login prompt on both consoles"
          if ok else f"FAIL: {n}/{len(rows)} compared, login simh={simh_login} rtl={rtl_login}")
    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main())
