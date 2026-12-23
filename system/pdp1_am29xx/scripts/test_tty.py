#!/usr/bin/env python3
"""Typewriter output with case and ribbon shifts (tests/tty.pdp1): the RTL's
typewriter codes, printed by the host typewriter model (host/fiodec.py),
must equal what SIMH's typewriter prints for the same program (PDP1_BIN),
and the program must reach its final HLT. Without SIMH the code stream is
checked against the program's expected sequence."""
import os, re, subprocess, sys, pathlib
S = pathlib.Path(__file__).resolve().parents[1]
W = S / "work"
W.mkdir(exist_ok=True)
sys.path.insert(0, str(S / "host"))
from fiodec import typewriter
subprocess.run([sys.executable, str(S / "scripts/pdp1asm.py"), str(S / "tests/tty.pdp1"),
                "--hex", str(W / "tty.hex"), "--listing", str(W / "tty.lst")], check=True, capture_output=True)
r = subprocess.run([str(W / "obj/Vpdp1_am29xx"), "--batch", "--image", str(W / "tty.hex"),
                    "--tty", str(W / "tty.rtl.codes"), "--max-micro", "2000000"],
                   check=True, capture_output=True, text=True)
codes = list((W / "tty.rtl.codes").read_bytes())
lst = (W / "tty.lst").read_text()
end = int(re.search(r"^([0-7]+)\s+[0-7]+\s+end:", lst, re.M).group(1), 8)
ok, detail = True, ""
m = re.search(r'"pc":(\d+),.*"halted":1', r.stdout)
if not m or int(m.group(1)) != end + 1:
    ok = False
    detail += f" RTL did not halt at end ({end:o})"
every = [c for c in range(64) if c not in (0o72, 0o74)]
want_codes = every + [0o74] + every + [0o72, 0o35, 0o61, 0o34, 0o62, 0o77]
if codes != want_codes:
    ok = False
    detail += f" code stream differs ({len(codes)} codes)"
got = typewriter(codes, ribbon_marks=True)
simh = os.environ.get("PDP1_BIN")
if simh:
    lines = ["set cpu history=100", "set tto et"]
    lines += ["dep " + l.strip() for l in (W / "tty.hex").read_text().split("\n") if l.strip()]
    lines += ["echo <<<", "run", "echo >>>", "e pc", "exit"]
    (W / "tty.simh").write_text("\n".join(lines) + "\n")
    out = subprocess.run([simh, str(W / "tty.simh")], capture_output=True, cwd=S, timeout=120).stdout.decode("latin-1")
    want = out[out.index("<<<") + 3:]
    want = want[want.index("\n") + 1:]
    want = want[:want.index("\nHALT instruction")] if "\nHALT instruction" in want else want[:want.index(">>>")]
    pc = re.search(r"^PC:\s+([0-7]+)", out, re.M)
    if not pc or int(pc.group(1), 8) != end + 1:
        ok = False
        detail += " SIMH did not halt at end"
    if got.replace("\r\n", "\n").rstrip("\n") != want.replace("\r\n", "\n").rstrip("\n"):
        ok = False
        detail += f"\n  rtl : {got!r}\n  simh: {want!r}"
print(f"tty: {'PASS' if ok else 'FAIL'} ({len(codes)} codes{', printed text identical to SIMH' if simh and ok else ''}){detail}")
sys.exit(0 if ok else 1)
