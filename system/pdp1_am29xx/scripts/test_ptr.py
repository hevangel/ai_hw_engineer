#!/usr/bin/env python3
"""Paper-tape round trip with a historic tape (tests/ptr.pdp1): the RTL reads
the Spacewar! 3.1 RIM tape frame by frame (rpa), as binary words (rpb with
a completion pulse) and as binary words under program control (rpb, reader
flag, rrb), and punches what it read (ppa, ppb). The punched tape must equal
the frames predicted from the input tape, and SIMH's punch file (PDP1_BIN)
when available. The program must reach its final HLT."""
import os, re, subprocess, sys, pathlib
S = pathlib.Path(__file__).resolve().parents[1]
W = S / "work"
W.mkdir(exist_ok=True)
tape = (S / "tests/data/spacewar.rim").read_bytes()
NA = 300                       # leader and the RIM loader's first frames
rest = tape[NA:]
words, cur, n = [], 0, 0
for b in rest:
    if b & 0o200:
        cur = (cur << 6) | (b & 0o77); n += 1
        if n == 3:
            words.append(cur); cur = 0; n = 0
NB = 1000
NC = len(words) - NB - 1       # leave the last word unread: no read past the end
expect = tape[:NA] + b"".join(bytes([0o200 | (w >> 12) & 0o77, 0o200 | (w >> 6) & 0o77, 0o200 | w & 0o77])
                              for w in words[:NB + NC])
src = (S / "tests/ptr.pdp1").read_text()
src = src.replace("na:     .word 0", f"na:     .word 0o{NA:o}").replace("nb:     .word 0", f"nb:     .word 0o{NB:o}") \
         .replace("nc:     .word 0", f"nc:     .word 0o{NC:o}")
(W / "ptr.pdp1").write_text(src)
subprocess.run([sys.executable, str(S / "scripts/pdp1asm.py"), str(W / "ptr.pdp1"),
                "--hex", str(W / "ptr.hex"), "--listing", str(W / "ptr.lst")], check=True, capture_output=True)
(W / "ptr.tape").write_bytes(tape)
rtl = W / "ptr.rtl.ptp"
r = subprocess.run([str(W / "obj/Vpdp1_am29xx"), "--batch", "--image", str(W / "ptr.hex"),
                    "--tape", str(W / "ptr.tape"), "--ptp", str(rtl), "--max-micro", "50000000"],
                   check=True, capture_output=True, text=True)
got = rtl.read_bytes()
lst = (W / "ptr.lst").read_text()
end = int(re.search(r"^([0-7]+)\s+[0-7]+\s+end:", lst, re.M).group(1), 8)
ok, detail = True, ""
m = re.search(r'"pc":(\d+),.*"halted":1', r.stdout)
if not m or int(m.group(1)) != end + 1:
    ok = False
    detail += f" RTL did not halt at end ({end:o}): {(r.stdout + r.stderr).strip()[-120:]}"
if got != expect:
    ok = False
    k = next((i for i in range(min(len(got), len(expect))) if got[i] != expect[i]), min(len(got), len(expect)))
    detail += f" RTL punch differs from the input tape at frame {k} ({len(got)} vs {len(expect)} frames)"
simh = os.environ.get("PDP1_BIN")
if simh:
    ref = W / "ptr.simh.ptp"
    ref.unlink(missing_ok=True)
    lines = ["set cpu history=100", "set dpy disabled", f"attach ptr {W / 'ptr.tape'}", f"attach ptp {ref}"]
    lines += ["dep " + l.strip() for l in (W / "ptr.hex").read_text().split("\n") if l.strip()]
    lines += ["run", "e pc", "exit"]
    (W / "ptr.simh").write_text("\n".join(lines) + "\n")
    out = subprocess.run([simh, str(W / "ptr.simh")], capture_output=True, text=True, cwd=S, timeout=600).stdout
    pc = re.search(r"^PC:\s+([0-7]+)", out, re.M)
    if not pc or int(pc.group(1), 8) != end + 1:
        ok = False
        detail += " SIMH did not halt at end"
    if ref.read_bytes() != got:
        ok = False
        detail += f" RTL punch differs from SIMH's ({len(got)} vs {ref.stat().st_size} frames)"
print(f"ptr: {'PASS' if ok else 'FAIL'} ({len(got)} frames: {NA} rpa, {NB} rpb i words, {NC} rpb/rrb words"
      f"{'; identical to SIMH' if simh and ok else ''}){detail}")
sys.exit(0 if ok else 1)
