#!/usr/bin/env python3
"""Type 64 line printer: RTL output vs SIMH pdp1 (needs PDP1_BIN, else RTL-only
check against the expected text)."""
import os, subprocess, sys, pathlib
S = pathlib.Path(__file__).resolve().parents[1]
W = S / "work"
subprocess.run([sys.executable, str(S / "scripts/pdp1asm.py"), str(S / "tests/lpt.pdp1"),
                "--hex", str(W / "lpt.hex"), "--listing", str(W / "lpt.lst")], check=True, capture_output=True)
rtl = W / "lpt.rtl.txt"
subprocess.run([str(W / "obj/Vpdp1_am29xx"), "--batch", "--image", str(W / "lpt.hex"),
                "--max-micro", "200000", "--lpt", str(rtl)], check=True, capture_output=True)
got = rtl.read_bytes()
simh = os.environ.get("PDP1_BIN")
if simh:
    ref = W / "lpt.simh.txt"
    ref.unlink(missing_ok=True)
    lines = ["set cpu history=100", "set dpy disabled", f"attach lpt {ref}"]
    for l in (W / "lpt.hex").read_text().split("\n"):
        if l.strip():
            lines.append("dep " + l.strip())
    lines += ["run", "exit"]
    (W / "lpt.simh").write_text("\n".join(lines) + "\n")
    subprocess.run([simh, str(W / "lpt.simh")], capture_output=True, cwd=S)
    want = ref.read_bytes()
else:
    want = b"123JKL]|[\nABCABC\r123\n\n\n\n\n\nJKL\f\n\n\n"
ok = got == want
print(f"lpt: {'PASS' if ok else 'FAIL'} ({len(got)} bytes{' vs SIMH' if simh else ''})")
sys.exit(0 if ok else 1)
