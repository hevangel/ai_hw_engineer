#!/usr/bin/env python3
"""Type 23 parallel drum (tests/drp.pdp1 on --drp): memory and drum image vs
SIMH (PDP1_BIN, "set drp enabled", one-channel sequence break), or against
the expected transfers when SIMH is unavailable. Both machines start from a
zeroed full-size drum image (32 fields of 4096 words)."""
import os, re, subprocess, sys, pathlib
S = pathlib.Path(__file__).resolve().parents[1]
W = S / "work"
W.mkdir(exist_ok=True)
SIZE = 32 * 4096
subprocess.run([sys.executable, str(S / "scripts/pdp1asm.py"), str(S / "tests/drp.pdp1"),
                "--hex", str(W / "drp.hex"), "--listing", str(W / "drp.lst")], check=True, capture_output=True)
rtl = W / "drp.rtl"
rtl.write_bytes(bytes(4 * SIZE))
r = subprocess.run([str(W / "obj/Vpdp1_am29xx"), "--batch", "--drp", "--image", str(W / "drp.hex"),
                    "--max-micro", "3000000", "--drum", str(rtl), "--memout", str(W / "drp.mem")],
                   check=True, capture_output=True, text=True)
mem = [int(x, 8) for x in (W / "drp.mem").read_text().split()]
img = rtl.read_bytes()
words = [int.from_bytes(img[4 * i:4 * i + 4], "little") for i in range(SIZE)]
simh = os.environ.get("PDP1_BIN")
ok = True
detail = ""
if simh:
    ref = W / "drp.simh.bin"
    ref.write_bytes(bytes(4 * SIZE))
    lines = ["set cpu nosbs", "set drp enabled", f"attach drp {ref}"]
    lines += ["dep " + l.strip() for l in (W / "drp.hex").read_text().split("\n") if l.strip()]
    lines += ["run", "e 0-7777", "detach drp", "exit"]
    (W / "drp.simh").write_text("\n".join(lines) + "\n")
    out = subprocess.run([simh, str(W / "drp.simh")], capture_output=True, text=True, cwd=S).stdout
    smem = [0] * 4096
    for m in re.finditer(r"^(\d+):\s+(\d+)\s*$", out, re.M):
        smem[int(m.group(1), 8)] = int(m.group(2), 8)
    sd = ref.read_bytes()
    swords = [int.from_bytes(sd[4 * i:4 * i + 4], "little") for i in range(len(sd) // 4)]
    bad = [a for a in range(4096) if mem[a] != smem[a]]
    dbad = [a for a in range(SIZE) if words[a] != (swords[a] if a < len(swords) else 0)]
    ok = not bad and not dbad
    if bad:
        detail += " memory " + ", ".join(f"{a:04o}: rtl {mem[a]:06o} simh {smem[a]:06o}" for a in bad[:6])
    if dbad:
        detail += " drum " + ", ".join(f"{a >> 12:02o}/{a & 0o7777:04o}: rtl {words[a]:06o} "
                                       f"simh {swords[a] if a < len(swords) else 0:06o}" for a in dbad[:6])
# The scenario itself must have run, with or without SIMH: agreement alone
# would also pass a program that stopped early on both machines.
pat = [(0o123 + i * 0o1001) & 0o777777 for i in range(256)]
expected = (mem[0o2000:0o2400] == pat and words[3 * 4096 + 0o100:3 * 4096 + 0o500] == pat
            and mem[0o3000:0o3100] == pat[0o100:0o200] and mem[0o100] == 1
            and all(words[4096 + a] == mem[a] for a in range(4096)
                    if a not in (0o106, 0o113)))   # tmp and pos5 change after the copy
if not expected:
    detail += " expected transfers missing"
ok = ok and expected
print(f"parallel drum: {'PASS' if ok else 'FAIL'}{' vs SIMH' if simh else ''}{detail}")
sys.exit(0 if ok else 1)
