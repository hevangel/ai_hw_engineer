#!/usr/bin/env python3
"""Device completion breaks: each drum operation requests one sequence break
(RTL count vs SIMH nosbs mode, or the expected 2 without SIMH)."""
import os, re, subprocess, sys, pathlib
S = pathlib.Path(__file__).resolve().parents[1]
W = S / "work"
subprocess.run([sys.executable, str(S / "scripts/pdp1asm.py"), str(S / "tests/drumsbs.pdp1"),
                "--hex", str(W / "drumsbs.hex"), "--listing", str(W / "drumsbs.lst")], check=True, capture_output=True)
subprocess.run([str(W / "obj/Vpdp1_am29xx"), "--batch", "--image", str(W / "drumsbs.hex"), "--max-micro", "100000",
                "--memout", str(W / "drumsbs.mem")], check=True, capture_output=True)
got = int((W / "drumsbs.mem").read_text().split()[0o100], 8)
want = 2
simh = os.environ.get("PDP1_BIN")
if simh:
    ref = W / "drumsbs.simh.bin"; ref.unlink(missing_ok=True)
    lines = ["set cpu nosbs", "set drm enabled", f"attach drm {ref}"]
    lines += ["dep " + l.strip() for l in (W / "drumsbs.hex").read_text().split("\n") if l.strip()]
    lines += ["run", "e 100", "exit"]
    (W / "drumsbs.simh").write_text("\n".join(lines) + "\n")
    out = subprocess.run([simh, str(W / "drumsbs.simh")], capture_output=True, text=True, cwd=S).stdout
    want = int(re.search(r"^100:\s+(\d+)", out, re.M).group(1), 8)
ok = got == want == 2
print(f"drum completion breaks: {'PASS' if ok else 'FAIL'} rtl={got} ref={want}")
sys.exit(0 if ok else 1)
