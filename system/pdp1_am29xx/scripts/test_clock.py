#!/usr/bin/env python3
"""Type 32 clock (IOT 32): the counter follows the host 1 ms tick."""
import subprocess, sys, pathlib, json
S = pathlib.Path(__file__).resolve().parents[1]
W = S / "work"
subprocess.run([sys.executable, str(S / "scripts/pdp1asm.py"), str(S / "tests/clock.pdp1"),
                "--hex", str(W / "clock.hex"), "--listing", str(W / "clock.lst")], check=True, capture_output=True)
out = subprocess.run([str(W / "obj/Vpdp1_am29xx"), "--batch", "--image", str(W / "clock.hex"),
                      "--max-micro", "100000", "--tick", "500"], capture_output=True, text=True).stdout
st = json.loads(out.splitlines()[0])
ok = st["halted"] == 1 and st["io"] == 5
print(f"clock: {'PASS' if ok else 'FAIL'} io={st['io']}")
sys.exit(0 if ok else 1)
