#!/usr/bin/env python3
"""Check-status word (CKS) after punch, print and space completions
(tests/cks.pdp1): memory vs SIMH (PDP1_BIN), or the expected words when
SIMH is unavailable. The program must reach its final HLT on the RTL."""
import os, re, subprocess, sys, pathlib
S = pathlib.Path(__file__).resolve().parents[1]
W = S / "work"
W.mkdir(exist_ok=True)
subprocess.run([sys.executable, str(S / "scripts/pdp1asm.py"), str(S / "tests/cks.pdp1"),
                "--hex", str(W / "cks.hex"), "--listing", str(W / "cks.lst")], check=True, capture_output=True)
r = subprocess.run([str(W / "obj/Vpdp1_am29xx"), "--batch", "--image", str(W / "cks.hex"),
                    "--max-micro", "200000", "--lpt", str(W / "cks.rtl.lpt"),
                    "--memout", str(W / "cks.mem")], check=True, capture_output=True, text=True)
mem = [int(x, 8) for x in (W / "cks.mem").read_text().split()]
got = mem[0o100:0o105]
lst = (W / "cks.lst").read_text()
end = int(re.search(r"^([0-7]+)\s+[0-7]+\s+end:", lst, re.M).group(1), 8)
ok = True
detail = ""
m = re.search(r'"pc":(\d+),.*"halted":1', r.stdout)
if not m or int(m.group(1)) != end + 1:
    ok = False
    detail += f" did not halt at end ({end:o}): {(r.stdout + r.stderr).strip()[-120:]}"
simh = os.environ.get("PDP1_BIN")
if simh:
    lines = ["set cpu history=100", "set dpy disabled",
             f"attach ptp {W / 'cks.simh.ptp'}", f"attach lpt {W / 'cks.simh.lpt'}"]
    lines += ["dep " + l.strip() for l in (W / "cks.hex").read_text().split("\n") if l.strip()]
    lines += ["run", "e pc", "e 100-104", "exit"]
    (W / "cks.simh").write_text("\n".join(lines) + "\n")
    out = subprocess.run([simh, str(W / "cks.simh")], capture_output=True, text=True, cwd=S).stdout
    want = [0] * 5
    for mm in re.finditer(r"^(\d+):\s+(\d+)\s*$", out, re.M):
        a = int(mm.group(1), 8)
        if 0o100 <= a < 0o105:
            want[a - 0o100] = int(mm.group(2), 8)
    pc = re.search(r"^PC:\s+([0-7]+)", out, re.M)
    if not pc or int(pc.group(1), 8) != end + 1:
        ok = False
        detail += " SIMH did not halt at end"
else:
    # typewriter-out done throughout; punch done; print done; space done
    want = [0o100000, 0o120000, 0o120010, 0o120014, 0o120014]
ok = ok and got == want
print(f"cks: {'PASS' if ok else 'FAIL'}{' vs SIMH' if simh else ''} "
      f"rtl={[f'{v:06o}' for v in got]} want={[f'{v:06o}' for v in want]}{detail}")
sys.exit(0 if ok else 1)
