#!/usr/bin/env python3
"""16-channel sequence break (SIMH 'set cpu sbs'): break order log, halt PC and
OV vs SIMH, or vs the expected log without SIMH."""
import os, re, subprocess, sys, pathlib, json
S = pathlib.Path(__file__).resolve().parents[1]
W = S / "work"
subprocess.run([sys.executable, str(S / "scripts/pdp1asm.py"), str(S / "tests/sbs16.pdp1"),
                "--hex", str(W / "sbs16.hex"), "--listing", str(W / "sbs16.lst")], check=True, capture_output=True)
out = subprocess.run([str(W / "obj/Vpdp1_am29xx"), "--batch", "--sbs16", "--image", str(W / "sbs16.hex"),
                      "--max-micro", "100000", "--memout", str(W / "sbs16.mem")], check=True, capture_output=True, text=True).stdout
st = json.loads(out.splitlines()[0])
mem = [int(x, 8) for x in (W / "sbs16.mem").read_text().split()]
got = (mem[0o140:0o154], st["pc"], st["ov"])
want = ([2, 1, 2, 3, 3, 3, 1, 1, 0, 0, 0, 0], 0o230, 0)
simh = os.environ.get("PDP1_BIN")
if simh:
    lines = ["set cpu sbs"] + ["dep " + l.strip() for l in (W / "sbs16.hex").read_text().split("\n") if l.strip()]
    lines += ["run", "e 140-153", "e ov", "exit"]
    (W / "sbs16.simh").write_text("\n".join(lines) + "\n")
    t = subprocess.run([simh, str(W / "sbs16.simh")], capture_output=True, text=True, cwd=S, timeout=60).stdout
    vals = {}
    for m in re.finditer(r"^(\d+):\s+(\d+)\s*$", t, re.M): vals[int(m.group(1), 8)] = int(m.group(2), 8)
    for m in re.finditer(r"^(\d+): thru (\d+): same as above", t, re.M):
        for a in range(int(m.group(1), 8), int(m.group(2), 8) + 1): vals[a] = vals[int(m.group(1), 8) - 1]
    pc = int(re.search(r"HALT instruction, PC: (\d+)", t).group(1), 8)
    ov = int(re.search(r"^OV:\s+(\d)", t, re.M).group(1))
    want = ([vals.get(a, 0) for a in range(0o140, 0o154)], pc, ov)
ok = got == want
print(f"sbs16: {'PASS' if ok else 'FAIL'}{' vs SIMH' if simh else ''} log={got[0][:8]} pc={got[1]:o}")
sys.exit(0 if ok else 1)
