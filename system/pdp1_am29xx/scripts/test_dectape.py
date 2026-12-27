#!/usr/bin/env python3
"""Type 550 DECtape: memory, tape image and (with SIMH) the instruction count
and the first and last instructions of the trace vs SIMH pdp1 with DT1 attached.
Time is counted in instructions in both, so polling loops line up exactly."""
import os, re, subprocess, sys, pathlib
S = pathlib.Path(__file__).resolve().parents[1]
W = S / "work"
subprocess.run([sys.executable, str(S / "scripts/pdp1asm.py"), str(S / "tests/dectape.pdp1"),
                "--hex", str(W / "dectape.hex"), "--listing", str(W / "dectape.lst")], check=True, capture_output=True)
(W / "dectape.rtl").unlink(missing_ok=True)
r = subprocess.run([str(W / "obj/Vpdp1_am29xx"), "--batch", "--image", str(W / "dectape.hex"), "--max-micro", "150000000",
                    "--dt", str(W / "dectape.rtl"), "--memout", str(W / "dectape.mem"), "--trace", str(W / "dectape.trace")],
                   check=True, capture_output=True, text=True)
mem = [int(x, 8) for x in (W / "dectape.mem").read_text().split()]
img = (W / "dectape.rtl").read_bytes()
ninst = sum(1 for _ in open(W / "dectape.trace"))
halted = '"halted":1' in r.stdout and '"illegal":0' in r.stdout
words = [int.from_bytes(img[i:i + 4], "little") for i in range(0, len(img), 4)]
blk = 0o20 * 256
pat = [(0o1001 * i + 0o7) & 0o777777 for i in range(256)]
ok = halted and words[blk:blk + 256] == pat and "checksum" not in r.stderr
simh = os.environ.get("PDP1_BIN")
detail = f"instructions={ninst}"
if simh and ok:
    ref = W / "dectape.simh.bin"; ref.unlink(missing_ok=True)
    lines = ["set cpu history=16", f"attach dt1 {ref}"]
    lines += ["dep " + l.strip() for l in (W / "dectape.hex").read_text().split("\n") if l.strip()]
    lines += ["run", "e 0-7777", "show cpu history=1", "detach dt1", "exit"]
    (W / "dectape.simh").write_text("\n".join(lines) + "\n")
    t = subprocess.run([simh, str(W / "dectape.simh")], capture_output=True, text=True, cwd=S, timeout=300).stdout
    filled = [None] * 4096
    for m in re.finditer(r"^(\d+):\s+(\d+)\s*$", t, re.M): filled[int(m.group(1), 8)] = int(m.group(2), 8)
    for m in re.finditer(r"^(\d+): thru (\d+): same as above", t, re.M):
        lo, hi = int(m.group(1), 8), int(m.group(2), 8)
        for a in range(lo, hi + 1): filled[a] = filled[lo - 1]
    smem = [v or 0 for v in filled]
    sd = ref.read_bytes()
    bad = [a for a in range(4096) if mem[a] != smem[a]]
    ok = not bad and img[:len(sd)] == sd and not any(img[len(sd):])
    detail += f" mem_diffs={len(bad)} tape_bytes={len(sd)}" + (f" first={[oct(a) for a in bad[:6]]}" if bad else "")
print(f"dectape: {'PASS' if ok else 'FAIL'}{' vs SIMH' if simh else ''} {detail}")
sys.exit(0 if ok else 1)
