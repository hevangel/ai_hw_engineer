#!/usr/bin/env python3
"""Boot Spacewar! 3.1 from its RIM tape: the RIM loader (first 21 word pairs)
is deposited, the rest of the tape goes through the paper-tape reader (RPB I),
and the loaded core image at the program start (PC 4) must equal SIMH's."""
import os, re, subprocess, sys, pathlib
S = pathlib.Path(__file__).resolve().parents[1]
W = S / "work"
tape = (S / "tests/data/spacewar.rim").read_bytes()
words, cur, n, off = [], 0, 0, 0
for i, b in enumerate(tape):
    if b & 0o200:
        cur = (cur << 6) | (b & 0o77); n += 1
        if n == 3:
            words.append(cur); cur = 0; n = 0
            if len(words) == 43:
                off = i + 1; break
(W / "sw_loader.rim").write_bytes(tape[:off]); (W / "sw_tail.rim").write_bytes(tape[off:])
hexl = ["0 %o" % 0o607751]
for k in range(0, 42, 2):
    hexl.append("%o %o" % (words[k] & 0o7777, words[k + 1]))
(W / "sw.hex").write_text("\n".join(hexl) + "\n")
subprocess.run([str(W / "obj/Vpdp1_am29xx"), "--batch", "--image", str(W / "sw.hex"), "--tape", str(W / "sw_tail.rim"),
                "--stop-pc", "4", "--max-micro", "20000000", "--memout", str(W / "sw.mem")], check=True, capture_output=True)
mem = [int(x, 8) for x in (W / "sw.mem").read_text().split()]
simh = os.environ.get("PDP1_BIN")
if not simh:
    print("spacewar: loaded", sum(1 for v in mem if v), "nonzero words (set PDP1_BIN to compare with SIMH)")
    sys.exit(0 if sum(1 for v in mem if v) > 1000 else 1)
scr = ["load %s" % (W / "sw_loader.rim"), "attach ptr %s" % (W / "sw_tail.rim"), "break 4", "go", "e 0-7777", "exit"]
(W / "sw.simh").write_text("\n".join(scr) + "\n")
out = subprocess.run([simh, str(W / "sw.simh")], capture_output=True, text=True, cwd=S, timeout=300).stdout
smem = [0] * 4096
for m in re.finditer(r"^(\d+):\s+(\d+)\s*$", out, re.M):
    smem[int(m.group(1), 8)] = int(m.group(2), 8)
# "e 0-7777" collapses runs of identical words: expand by remembering the last value
cur_a, last = None, 0
filled = [None] * 4096
for m in re.finditer(r"^(\d+):\s+(\d+)\s*$", out, re.M):
    filled[int(m.group(1), 8)] = int(m.group(2), 8)
for m in re.finditer(r"^(\d+): thru (\d+): same as above", out, re.M):
    lo, hi = int(m.group(1), 8), int(m.group(2), 8)
    base = filled[lo - 1]
    for a in range(lo, hi + 1): filled[a] = base
smem = [v if v is not None else 0 for v in filled]
bad = [a for a in range(1, 4096) if mem[a] != smem[a]]
print(f"spacewar: {'PASS' if not bad else 'FAIL'} core image at start vs SIMH ({sum(1 for v in smem if v)} nonzero words)",
      "" if not bad else f"first diffs {[oct(a) for a in bad[:8]]}")
if bad:
    sys.exit(1)

# Display: the Type 30 points the game plots. PDP1_DPY_BIN is SIMH's PDP-1
# built with a logging display (system/_shared/simh_display/build.sh). The game
# runs twice: with no player input, and with both players' control boxes
# (IOT 11) driven by a script. The script changes the control word after given
# numbers of plotted points, so both machines get the same input at the same
# place in the game. The RTL's point stream must begin with every point SIMH
# plotted, in order, at the same screen position and with the matching
# intensity. SIMH waits for display completions in wall-clock time, so it plots
# fewer points per step; the comparison covers what SIMH plotted.
dsim = os.environ.get("PDP1_DPY_BIN")
if not dsim:
    print("spacewar display: not compared (set PDP1_DPY_BIN)")
    sys.exit(0)

# Control word (SIMH display.h): fire 01, thrust 02, clockwise 04,
# counterclockwise 010; the second player's bits are 14 places higher.
FIRE, THRUST, CW, CCW = 0o1, 0o2, 0o4, 0o10
def both(p1, p2): return p1 | p2 << 14
CTL = [(1500, both(CCW, 0)), (3000, both(THRUST, CW)), (5000, both(FIRE, THRUST)), (6500, 0),
       (7500, both(CW | THRUST, FIRE)), (9000, both(FIRE, CCW | THRUST)), (11000, 0),
       (12000, both(CW | CCW, 0)),      # both turn switches: hyperspace
       (13000, both(0, CW | CCW)), (14500, both(FIRE | THRUST, FIRE | THRUST))]
(W / "sw.ctl").write_text("".join("%d %o\n" % c for c in CTL))
# RTL intensity is the IOT's pulse bits 0-2; SIMH maps pulse 1 -> level 2,
# 2 -> 3, 3 -> 5 and anything else -> 7 (pdp1_dpy.c). Only exploding ships use 2.
LEVEL = {1: 2, 2: 3, 3: 5}


def points(path):
    return [tuple(map(int, l.split())) for l in path.read_text().splitlines()]


def start_display(name, ctl):
    """Start both machines; ctl is the control script or None."""
    r = subprocess.Popen([str(W / "obj/Vpdp1_am29xx"), "--batch", "--image", str(W / "sw.hex"), "--tape",
                          str(W / "sw_tail.rim"), "--max-micro", "40000000", "--dpy", str(W / f"{name}.rtl.dpy")]
                         + (["--ctl-script", str(ctl)] if ctl else []),
                         stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    log = W / f"{name}.simh.dpy"
    log.unlink(missing_ok=True)
    (W / f"{name}d.simh").write_text("\n".join(["set dpy enabled", "load %s" % (W / "sw_loader.rim"),
                                                "attach ptr %s" % (W / "sw_tail.rim"), "break 4", "go", "nobreak 4",
                                                "step 600000000", "exit"]) + "\n")
    env = dict(os.environ, DPY_LOG=str(log))
    env.pop("DPY_CTL", None)
    if ctl:
        env["DPY_CTL"] = str(ctl)
    s = subprocess.Popen([dsim, str(W / f"{name}d.simh")], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
                         stdin=subprocess.DEVNULL, cwd=S, env=env)
    return r, s


def compare_display(name, label, least):
    rtl, ref = points(W / f"{name}.rtl.dpy"), points(W / f"{name}.simh.dpy")
    n = len(ref)
    k = next((i for i in range(min(n, len(rtl))) if rtl[i][:2] != ref[i][:2] or LEVEL.get(rtl[i][2], 7) != ref[i][2]),
             min(n, len(rtl)))
    ok = n >= least and k == n
    print(f"{label}: {'PASS' if ok else 'FAIL'} {k} of SIMH's {n} points identical in order"
          f"{'' if ok else f'; first difference at {k}: rtl {rtl[k:k+1]} simh {ref[k:k+1]}'}")
    return ok, ref


procs = start_display("sw", None) + start_display("swc", W / "sw.ctl")
bad_rc = [p.args[0] for p in procs if p.wait(timeout=600)]
ok1, idle = compare_display("sw", "spacewar display", 10000)
# Past the last control change, so the whole script has acted on both machines.
ok2, played = compare_display("swc", "spacewar control boxes", CTL[-1][0] + 2000)
# The input must have changed the game, or the second run proves nothing.
split = next((i for i, (a, b) in enumerate(zip(idle, played)) if a != b), None)
ok3 = split is not None and split >= CTL[0][0]
print(f"spacewar control input: {'PASS' if ok3 else 'FAIL'} play departs from the idle game at point {split}")
if bad_rc:
    print("spacewar: a simulator failed:", bad_rc)
sys.exit(0 if ok1 and ok2 and ok3 and not bad_rc else 1)
