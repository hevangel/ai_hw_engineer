#!/usr/bin/env python3
"""Light pen (flag 3 on a display plot near the pen) and the Spacewar! control
boxes (IOT 11 reads the host control word). SIMH needs its display library for
the pen, so this checks the RTL against the expected values directly."""
import subprocess, sys, pathlib
S = pathlib.Path(__file__).resolve().parents[1]
W = S / "work"
subprocess.run([sys.executable, str(S / "scripts/pdp1asm.py"), str(S / "tests/pen.pdp1"),
                "--hex", str(W / "pen.hex"), "--listing", str(W / "pen.lst")], check=True, capture_output=True)
subprocess.run([str(W / "obj/Vpdp1_am29xx"), "--batch", "--image", str(W / "pen.hex"),
                "--max-micro", "20000", "--memout", str(W / "pen.mem"),
                "--pen", "611,551", "--ctl", "040003"], check=True, capture_output=True)
mem = [int(x, 8) for x in (W / "pen.mem").read_text().split()]
got = mem[0o100:0o104] + mem[0o110:0o113]
# check status: typewriter-out done (100000) always; light pen (400000)
# only after the plot under the pen
want = [0, 1, 0, 0o40003, 0o100000, 0o500000, 0o100000]
ok = got == want
print(f"pen: {'PASS' if ok else 'FAIL'} results={[oct(v) for v in got]}")
sys.exit(0 if ok else 1)
