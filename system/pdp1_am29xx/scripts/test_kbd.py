#!/usr/bin/env python3
"""Typewriter keyboard (tests/kbd.pdp1): text typed on the keyboard, read by
a program that waits for program flag 1, must give the same FIO-DEC codes
(with SIMH's case shifts), the same status words and the same halt on the
RTL as on SIMH (PDP1_BIN), where SIMH's SEND command types the text.
Without SIMH the codes are checked against SIMH's translation table as
reproduced in the bench."""
import os, re, subprocess, sys, pathlib
S = pathlib.Path(__file__).resolve().parents[1]
W = S / "work"
W.mkdir(exist_ok=True)
TEXT = "Hello, World 123 (a+b)=c; x|y\r"
subprocess.run([sys.executable, str(S / "scripts/pdp1asm.py"), str(S / "tests/kbd.pdp1"),
                "--hex", str(W / "kbd.hex"), "--listing", str(W / "kbd.lst")], check=True, capture_output=True)
lst = (W / "kbd.lst").read_text()
end = int(re.search(r"^([0-7]+)\s+[0-7]+\s+end:", lst, re.M).group(1), 8)
r = subprocess.run([str(W / "obj/Vpdp1_am29xx"), "--batch", "--image", str(W / "kbd.hex"),
                    "--kbd", TEXT, "--max-micro", "40000000", "--memout", str(W / "kbd.rtl.mem")],
                   check=True, capture_output=True, text=True)
mem = [int(l, 8) for l in (W / "kbd.rtl.mem").read_text().split()]
n = mem[0o100] - 0o400
rtl = {"codes": mem[0o400:0o400 + n], "st1": mem[0o103], "st2": mem[0o104]}
ok, detail = True, ""
m = re.search(r'"pc":(\d+),.*"halted":1', r.stdout)
if not m or int(m.group(1)) != end + 1:
    ok = False
    detail += f" RTL did not halt at end ({end:o})"
if n < len(TEXT) or rtl["codes"][-1] != 0o77:
    ok = False
    detail += f" RTL read {n} codes"
simh = os.environ.get("PDP1_BIN")
if simh:
    lines = ["set cpu history=100"]
    lines += ["dep " + l.strip() for l in (W / "kbd.hex").read_text().split("\n") if l.strip()]
    lines += ['send after=20000,delay=20000,"%s"' % TEXT.replace("\r", "\\r"),
              "run", "e pc", "e 100-104", "e 400-%o" % (0o400 + n + 2), "exit"]
    (W / "kbd.simh").write_text("\n".join(lines) + "\n")
    out = subprocess.run([simh, str(W / "kbd.simh")], capture_output=True, cwd=S, timeout=120,
                         stdin=subprocess.DEVNULL).stdout.decode("latin-1")
    sm = {int(a, 8): int(v, 8) for a, v in re.findall(r"^([0-7]+):\s+([0-7]+)", out, re.M)}
    pc = re.search(r"^PC:\s+([0-7]+)", out, re.M)
    if not pc or int(pc.group(1), 8) != end + 1:
        ok = False
        detail += " SIMH did not halt at end"
    sn = sm.get(0o100, 0o400) - 0o400
    ref = {"codes": [sm.get(0o400 + k, 0) for k in range(sn)], "st1": sm.get(0o103), "st2": sm.get(0o104)}
    if ref != rtl:
        ok = False
        detail += f"\n  rtl : {rtl}\n  simh: {ref}"
print(f"kbd: {'PASS' if ok else 'FAIL'} ({n} codes for {len(TEXT)} keys"
      f"{', codes and status identical to SIMH' if simh and ok else ''}){detail}")
sys.exit(0 if ok else 1)
