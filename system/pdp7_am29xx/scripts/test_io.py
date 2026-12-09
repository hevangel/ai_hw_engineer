#!/usr/bin/env python3
"""Keyboard and clock tests (functional: SIMH runs both from wall-clock
polling, so there is no instruction-exact oracle for them).

keyboard: "ab7" typed is read as the SIMH KSR codes (upper case, mark
parity) 0301 0302 0267, echoed to the teleprinter and stored at 1000-1002.
clock: location 7 starts at -3; three ticks overflow it, the flag
interrupts, the handler stops the clock with clof; M[7] is 0.
"""
import subprocess
import sys
from pathlib import Path

S = Path(__file__).resolve().parents[1]
W = S / "work"
SIM = W / "obj/Vpdp7_am29xx"


def run(name, *args):
    img = W / f"{name}.img"
    subprocess.run([sys.executable, str(S / "scripts/pdp7asm.py"), str(S / f"tests/{name}.s"),
                    str(img)], check=True)
    mem = W / f"{name}.mem"
    out = subprocess.run([str(SIM), "--image", str(img), "--memout", str(mem)] + list(args),
                         capture_output=True, text=True, timeout=300).stdout
    words = {}
    for line in mem.read_text().splitlines():
        a, w = line.split()
        words[int(a, 8)] = int(w, 8)
    return out, words


ok = True
tty = W / "kbd.tty"
out, m = run("kbd", "--kbd", "ab7", "--kbd-every", "50", "--tty", str(tty))
got = [m.get(0o1000 + i, 0) for i in range(3)]
echo = tty.read_bytes()
good = out.startswith("HALT") and got == [0o301, 0o302, 0o267] and echo == b"AB7"
print(f"keyboard: {'PASS' if good else 'FAIL'} stored={[oct(x) for x in got]} echo={echo!r}")
ok &= good

out, m = run("clock", "--tick-every", "500", "--max-micro", "200000")
good = out.startswith("HALT") and m.get(7, 0) == 0 and m.get(0o0, 0) != 0
print(f"clock: {'PASS' if good else 'FAIL'} M[7]={m.get(7, 0):o} {out.strip()}")
ok &= good
sys.exit(0 if ok else 1)
