#!/usr/bin/env python3
"""Type 24 serial drum: memory and drum image vs SIMH (PDP1_BIN) or against
the expected pattern when SIMH is unavailable."""
import os, re, subprocess, sys, pathlib
S = pathlib.Path(__file__).resolve().parents[1]
W = S / "work"
subprocess.run([sys.executable, str(S / "scripts/pdp1asm.py"), str(S / "tests/drum.pdp1"),
                "--hex", str(W / "drum.hex"), "--listing", str(W / "drum.lst")], check=True, capture_output=True)
(W / "drum.rtl").unlink(missing_ok=True)
subprocess.run([str(W / "obj/Vpdp1_am29xx"), "--batch", "--image", str(W / "drum.hex"), "--max-micro", "400000",
                "--drum", str(W / "drum.rtl"), "--memout", str(W / "drum.mem")], check=True, capture_output=True)
mem = [int(x, 8) for x in (W / "drum.mem").read_text().split()]
img = (W / "drum.rtl").read_bytes()
simh = os.environ.get("PDP1_BIN")
ok = True
if simh:
    ref = W / "drum.simh.bin"; ref.unlink(missing_ok=True)
    lines = ["set cpu history=100", "set drm enabled", f"attach drm {ref}"]
    lines += ["dep " + l.strip() for l in (W / "drum.hex").read_text().split("\n") if l.strip()]
    lines += ["run", "e 0-7777", "detach drm", "exit"]
    (W / "drum.simh").write_text("\n".join(lines) + "\n")
    out = subprocess.run([simh, str(W / "drum.simh")], capture_output=True, text=True, cwd=S).stdout
    smem = [0] * 4096
    for m in re.finditer(r"^(\d+):\s+(\d+)\s*$", out, re.M):
        smem[int(m.group(1), 8)] = int(m.group(2), 8)
    sd = ref.read_bytes()
    ok = (mem == smem) and img[:len(sd)] == sd and not any(img[len(sd):])
# The scenario itself must have run, with or without SIMH.
pat = [(0o123 + i * 0o1001) & 0o777777 for i in range(256)]
ok = ok and mem[0o2000:0o2400] == pat and mem[0o3000:0o3400] == pat
print(f"drum: {'PASS' if ok else 'FAIL'}{' vs SIMH' if simh else ''}")
sys.exit(0 if ok else 1)
