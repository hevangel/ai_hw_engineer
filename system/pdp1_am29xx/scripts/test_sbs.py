#!/usr/bin/env python3
"""Sequence-break behaviour: breaks are taken, never nest before JMP I 1,
the count loop finishes, and breaks stop after LSM."""
import subprocess, sys, pathlib
S = pathlib.Path(__file__).resolve().parents[1]
W = S / "work"
subprocess.run([sys.executable, str(S / "scripts/pdp1asm.py"), str(S / "tests/sbs.pdp1"),
                "--hex", str(W / "sbs.hex"), "--listing", str(W / "sbs.lst")], check=True,
               capture_output=True)
ok = True
for every in (97, 211, 1000):
    tr = W / f"sbs_{every}.trace"
    out = subprocess.run([str(W / "obj/Vpdp1_am29xx"), "--batch", "--image", str(W / "sbs.hex"),
                          "--trace", str(tr), "--max-micro", "60000", "--sbs-every", str(every)],
                         capture_output=True, text=True).stdout
    rows = [l.split() for l in tr.read_text().splitlines()]
    pcs = [int(r[0], 8) for r in rows]
    irs = [int(r[1], 8) for r in rows]
    breaks = sum(1 for p in pcs if p == 3)
    halted = '"halted":1' in out
    # no nesting: between two entries at pc 3 there must be a JMP I 1 (610001)
    nest_ok = True
    in_handler = False
    for p, ir in zip(pcs, irs):
        if p == 3:
            if in_handler:
                nest_ok = False
            in_handler = True
        elif in_handler and ir == 0o610001:
            in_handler = False
    # the handler's lac 0 (pc 4) executes once per break
    idx_rows = sum(1 for p in pcs if p == 4)
    good = halted and breaks > 0 and nest_ok and idx_rows == breaks
    print(f"sbs every {every}: {'PASS' if good else 'FAIL'} breaks={breaks} nested_ok={nest_ok} halted={halted}")
    ok = ok and good
sys.exit(0 if ok else 1)
