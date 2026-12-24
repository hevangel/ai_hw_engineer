#!/usr/bin/env python3
"""Type 340 display: the RTL against SIMH's PDP-7 with a logging display.

Builds a PDP-7 program that runs display lists on the Type 340 and records,
after each list, the display status (stopped, edge flags, light-pen hit)
and the display address. The program and lists are generated here: a
directed set (every mode, all vector directions and lengths, scale and
intensity, increment escapes, the Type 342 characters and their control
codes, edge violations, slave and subroutine stops, CAF), or random lists
with --fuzz SEED.

Both machines run the program to its final HLT. The plotted points (x, y,
intensity, in order), the final registers and all of memory must agree.
Instruction traces are not compared: SIMH services the display every 100
us of calibrated host time, so how often the processor's wait loops go
round differs from run to run (spec A11).

Usage: SIMH_PDP7_DPY=<pdp7dpy> python3 scripts/test_dpy.py [--fuzz SEED [--lists N]]
pdp7dpy is built by system/_shared/simh_display/build.sh.
"""
import os
import random
import sys
from pathlib import Path

SYSTEM = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(SYSTEM / "scripts"))
import oracle  # noqa: E402

PARAM, POINT, SLAVE, CHAR, VECTOR, VCONT, INCR, SUBR = range(8)
R, L, U, D = 0o10, 0o14, 0o02, 0o03          # increment-mode moves


def param(mode, intensity=None, scale=None, stop=False, stopint=False, lp=None):
    w = mode << 13
    if lp is not None:
        w |= 0o10000 | (0o4000 if lp else 0)
    if stop:
        w |= 0o2000 | (0o1000 if stopint else 0)
    if scale is not None:
        w |= 0o100 | (scale << 4)
    if intensity is not None:
        w |= 0o10 | intensity
    return w


def point(mode, x=None, y=None, show=False):
    if y is not None:
        return 0o200000 | (mode << 13) | (0o2000 if show else 0) | y
    return (mode << 13) | (0o2000 if show else 0) | x


def vec(dx, dy, show=True, esc=False):
    return ((0o400000 if esc else 0) | (0o200000 if show else 0) |
            (0o100000 if dy < 0 else 0) | (abs(dy) << 8) |
            (0o200 if dx < 0 else 0) | abs(dx))


def incr(moves, show=True, esc=False):
    w = (0o400000 if esc else 0) | (0o200000 if show else 0)
    for k, m in enumerate(moves):
        w |= m << (12 - 4 * k)
    return w


def chars(a, b, c):
    return (a << 12) | (b << 6) | c


# Type 342 codes (SIMH's table): letters 01-32, LF 33, CR 34, shift in 35,
# shift out 36, escape 37, space 40, digits 60-71.
def text(s):
    out = []
    for ch in s:
        if ch == "\n":
            out.append(0o33)
        elif ch == "\r":
            out.append(0o34)
        elif "A" <= ch <= "Z":
            out.append(ord(ch) - 0o100)
        elif "0" <= ch <= "9":
            out.append(0o60 + ord(ch) - ord("0"))
        elif ch == " ":
            out.append(0o40)
        else:
            out.append(ord(ch) & 0o77)
    while len(out) % 3:
        out.append(0o40)
    return [chars(*out[i:i + 3]) for i in range(0, len(out), 3)]


def directed():
    lists = []
    # 1: points, vectors in every direction and length, scale, intensity.
    w = [param(POINT, intensity=5, scale=0), point(POINT, x=100), point(VECTOR, y=200, show=True)]
    for dx, dy in [(127, 0), (0, 127), (-127, 0), (0, -127), (50, 30), (30, 50), (-50, 30),
                   (5, -77), (1, 1), (0, 0), (127, 127), (-100, -3), (3, 100), (64, 63),
                   (-2, 1), (7, -7), (13, 4), (4, -13), (1, 0), (0, 1), (2, 0), (3, 1), (5, 2)]:
        w.append(vec(dx, dy))
    w += [vec(20, 20, esc=True), param(VECTOR, intensity=7, scale=2),
          vec(30, 10), vec(-10, 30), vec(40, -1, show=False), vec(-30, -30, esc=True),
          param(VECTOR, intensity=0, scale=1), vec(25, 17), vec(-6, 40, esc=True),
          param(POINT, intensity=2, scale=3), point(POINT, x=300), point(VECTOR, y=300, show=True),
          vec(15, 9), vec(-9, 15), vec(11, -11, esc=True),
          param(INCR, intensity=3, scale=0),
          incr([R, R, U, U]), incr([R | U, R | U, L | D, L | D]), incr([U, U, U, U], show=False),
          incr([L, L, D, D]), incr([R | D, R, R, R], esc=True),
          param(INCR, scale=1), incr([R, U, L, D]), incr([R | U, R | U, R | U, R | U], esc=True),
          param(POINT, scale=0, intensity=6), point(POINT, x=50), point(CHAR, y=900, show=True)]
    w += text("HELLO\r\nWORLD 0123456789\r\n")
    w += [chars(0o36, 0o01, 0o07), chars(0o20, 0o31, 0o35),     # shift out: a g p y, shift in
          chars(0o01, 0o36, 0o72), chars(0o02, 0o35, 0o03),     # A, backspace, B, C
          chars(0o36, 0o77, 0o02), chars(0o73, 0o03, 0o35),     # superscript b, subscript c
          chars(0o36, 0o66, 0o05), chars(0o35, 0o40, 0o37),     # non-spacing grave over e, escape
          param(POINT, scale=1), point(POINT, x=40), point(CHAR, y=700, show=True)]
    w += text("SCALE 2") + [chars(0o37, 0, 0)]
    w += [param(POINT, scale=3), point(POINT, x=20), point(CHAR, y=500, show=True)]
    w += text("X8") + [chars(0o37, 0, 0), param(PARAM, stop=True)]
    lists.append(w)
    # 2: vector past the right edge: clamps, raises HEDGE and holds the display.
    lists.append([param(POINT, scale=0), point(POINT, x=1000), point(VECTOR, y=1000, show=True),
                  vec(127, 2), vec(1, 1), param(PARAM, stop=True)])
    # 3: vector below the bottom: VEDGE.
    lists.append([param(POINT), point(POINT, x=10), point(VECTOR, y=10, show=True),
                  vec(3, -100), param(PARAM, stop=True)])
    # 4: vector continue until an edge, then escape; then a stop.
    lists.append([param(POINT, intensity=4), point(POINT, x=500), point(VCONT, y=400, show=True),
                  vec(3, 1)])
    lists.append([param(POINT), point(POINT, x=500), point(VCONT, y=400, show=True),
                  vec(-1, -2, show=False)])
    # 5: increments off the left edge and off the top.
    lists.append([param(POINT, scale=0), point(POINT, x=1), point(INCR, y=1, show=True),
                  incr([L, L, L, L]), param(PARAM, stop=True)])
    lists.append([param(POINT, scale=0), point(POINT, x=5), point(INCR, y=1022, show=True),
                  incr([U, U, U, U]), param(PARAM, stop=True)])
    # 6: characters at the right edge: dots off the raster raise VEDGE.
    lists.append([param(POINT, scale=1), point(POINT, x=1010), point(CHAR, y=100, show=True)]
                 + text("ABC") + [param(PARAM, stop=True)])
    # 7: line feeds below the bottom.
    lists.append([param(POINT, scale=2), point(POINT, x=10), point(CHAR, y=30, show=True),
                  chars(0o33, 0o33, 0o01), chars(0o37, 0, 0), param(PARAM, stop=True)])
    # 8: slave mode stops; subroutine mode (no Type 347) stops.
    lists.append([param(SLAVE), 0o123456])
    lists.append([param(SUBR), 0o654321])
    # 9: stop with the stop-interrupt bit; points in point mode only.
    lists.append([param(POINT, intensity=1), point(POINT, x=700, show=True),
                  point(POINT, y=600, show=True), point(PARAM, x=650, show=True),
                  param(PARAM, stop=True, stopint=True, lp=True)])
    return lists


def fuzz(seed, nlists):
    rng = random.Random(seed)
    lists = []
    for _ in range(nlists):
        w = [param(POINT, intensity=rng.randrange(8), scale=rng.randrange(4)),
             point(POINT, x=rng.randrange(1024)), point(PARAM, y=rng.randrange(1024))]
        mode = PARAM
        for _ in range(rng.randrange(5, 40)):
            if mode == PARAM:
                mode = rng.choice([POINT, CHAR, VECTOR, VECTOR, VCONT, INCR, INCR])
                w.append(param(mode, intensity=rng.choice([None, rng.randrange(8)]),
                               scale=rng.choice([None, 0, 0, 1, 2, 3])))
            elif mode == POINT:
                mode = rng.choice([PARAM, POINT, POINT, VECTOR, INCR, CHAR])
                if rng.random() < 0.5:
                    w.append(point(mode, x=rng.randrange(1024), show=rng.random() < 0.7))
                else:
                    w.append(point(mode, y=rng.randrange(1024), show=rng.random() < 0.7))
            elif mode in (VECTOR, VCONT):
                dx, dy = rng.randrange(-127, 128), rng.randrange(-127, 128)
                if mode == VCONT and dx == 0 and dy == 0:
                    dx = 1
                esc = mode == VCONT or rng.random() < 0.2
                w.append(vec(dx, dy, show=rng.random() < 0.85, esc=esc))
                if esc:
                    mode = PARAM
            elif mode == INCR:
                esc = rng.random() < 0.2
                w.append(incr([rng.choice([0, R, L, U, D, R | U, R | D, L | U, L | D])
                               for _ in range(4)], show=rng.random() < 0.85, esc=esc))
                if esc:
                    mode = PARAM
            else:   # CHAR
                cs = [rng.randrange(0o100) for _ in range(3)]
                w.append(chars(*cs))
                if 0o37 in cs:
                    mode = PARAM
        if mode != PARAM:
            w.append({CHAR: chars(0o37, 0o37, 0o37), INCR: incr([0, 0, 0, 0], esc=True),
                      VCONT: vec(1, 0, show=False, esc=True),
                      POINT: point(PARAM, x=0), VECTOR: vec(0, 0, show=False, esc=True)}[mode])
        w.append(param(PARAM, stop=True))
        lists.append(w)
    return lists


def program(lists):
    """PDP-7 source: start each list, wait for a stop or an edge, record."""
    src = ["/ Generated by scripts/test_dpy.py", "*100", "start go", "go,\tcaf"]
    for k in range(len(lists)):
        src += [f"\tlaw a{k}", "\t700606\t\t/ DAC <- AC, resume", "\tjms wt",
                "\tcla", "\t700502\t\t/ AC |= DAC", f"\tdac r{k}"]
        for flag, iot in (("s", "700601"), ("v", "700501"), ("h", "701001"), ("p", "700701")):
            src += ["\tcla", f"\t{iot}", "\tskp", "\tcma", f"\tdac {flag}{k}"]
        if k == 4:
            # CAF resets position, scale, mode and status (not intensity).
            src += ["\tcaf"]
    # CAF first: 06 pulse 02 clears the status, and a running display would
    # fetch a word before the DAC is read.
    src += ["\t700704\t\t/ clear all status", "\tcaf", "\t700602\t\t/ DAC <- 0", "\tcla", "\t700502",
            "\tdac rz", "end,\thlt", "",
            "/ wait for the display to stop or to raise an edge flag",
            "wt,\t0", "wl,\t700601", "\tskp", "\tjmp i wt", "\t700501", "\tskp", "\tjmp i wt",
            "\t701001", "\tjmp wl", "\tjmp i wt", ""]
    for k in range(len(lists)):
        src += [f"r{k},\t0", f"s{k},\t0", f"v{k},\t0", f"h{k},\t0", f"p{k},\t0"]
    src += ["rz,\t0"]
    addr = 0o4000   # past the program (about 32 words per list from 100)
    for k, w in enumerate(lists):
        src.insert(3, f"a{k}=\t{addr:o}")
        src.append(f"*{addr:o}")
        src += [f"\t{x:o}" for x in w]
        addr += len(w) + 8
        assert addr < 0o10000
    return "\n".join(src) + "\n"


def points(path):
    return [tuple(map(int, l.split())) for l in Path(path).read_text().splitlines()]


def main(argv):
    dsim = os.environ.get("SIMH_PDP7_DPY")
    if not dsim:
        print("dpy: skipped (set SIMH_PDP7_DPY to SIMH's pdp7 with a logging display)")
        return 0
    seed = None
    nlists = 30
    if "--fuzz" in argv:
        seed = int(argv[argv.index("--fuzz") + 1])
    if "--lists" in argv:
        nlists = int(argv[argv.index("--lists") + 1])
    name = "dpy" if seed is None else f"dpy_fuzz{seed}"
    lists = directed() if seed is None else fuzz(seed, nlists)
    work = SYSTEM / "work" / name
    work.mkdir(parents=True, exist_ok=True)
    src = work / f"{name}.s"
    src.write_text(program(lists))
    img, sim_script = work / "prog.img", work / "prog.sim"
    import subprocess
    subprocess.run([sys.executable, str(SYSTEM / "scripts/pdp7asm.py"), str(src), str(img),
                    str(sim_script)], check=True)
    rdpy, sdpy = work / "rtl.dpy", work / "simh.dpy"
    sdpy.unlink(missing_ok=True)
    _, r_final, r_mem, _ = oracle.run_rtl(img, work, 0, ["--dpy", str(rdpy), "--max-micro", "400000000"])
    oracle.SIMH = dsim
    os.environ["DPY_LOG"] = str(sdpy)
    _, s_final, s_mem, _ = oracle.run_simh(sim_script, work, 0, 50000000, "set g2out disabled\nset g2in disabled\nset dpy enabled\n")
    s_mem.pop("tapes", None)
    rp, sp = points(rdpy), points(sdpy) if sdpy.exists() else []
    # SIMH's level is the intensity, at least 1 (type340.c point()).
    rp = [(x, y, max(1, i)) for x, y, i in rp]
    ok = True
    sys.path.insert(0, str(SYSTEM / "scripts"))
    import pdp7asm
    syms = pdp7asm.assemble(src.read_text())[2]
    if r_final[0] != (syms["end"] + 1) & 0o17777:
        print(f"{name}: RTL halted at {r_final[0] - 1:o}, not at end ({syms['end']:o})")
        ok = False
    if rp != sp:
        k = next((i for i in range(min(len(rp), len(sp))) if rp[i] != sp[i]), min(len(rp), len(sp)))
        print(f"{name}: points differ at {k} (rtl {len(rp)}, simh {len(sp)}): "
              f"rtl {rp[k:k + 3]} simh {sp[k:k + 3]}")
        ok = False
    if r_final != s_final:
        print(f"{name}: final state rtl={r_final} simh={s_final}")
        ok = False
    diff = [a for a in sorted(set(r_mem) | set(s_mem)) if r_mem.get(a, 0) != s_mem.get(a, 0)]
    if diff:
        print(f"{name}: memory differs at {[oct(a) for a in diff[:8]]}: rtl "
              f"{[oct(r_mem.get(a, 0)) for a in diff[:4]]} simh {[oct(s_mem.get(a, 0)) for a in diff[:4]]}")
        ok = False
    edges = sum(1 for k in range(len(lists)) for f in "vh" if r_mem.get(syms[f"{f}{k}"], 0))
    print(f"{name}: {'PASS' if ok else 'FAIL'} {len(lists)} display lists, {len(rp)} points "
          f"identical to SIMH, {edges} edge flags recorded")
    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main(sys.argv))
