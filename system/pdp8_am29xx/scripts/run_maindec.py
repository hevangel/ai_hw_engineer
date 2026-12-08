#!/usr/bin/env python3
"""Run the authentic DEC MAINDEC-8E diagnostics on the Am29xx PDP-8 RTL and
cross-check against SIMH.

The diagnostic tapes ship in the SIMH source tree (PDP8/tests/diags). SIMH's own
pdp8_test.ini patches each test to halt after one pass and sets the switch
register to quiet the run; this script applies the same patches to the RTL image
and checks (1) the RTL halts at the address SIMH's script expects, (2) the first
instructions match SIMH's history exactly (pc, ac, link at every boundary), and
(3) SIMH halts in the same place with the same accumulator.

Usage: SIMH_PDP8=/path/to/pdp8 SIMH_DIAGS=/path/to/PDP8/tests/diags \
       run_maindec.py [test ...]
"""
import os
import re
import subprocess
import sys
from pathlib import Path

SYSTEM = Path(__file__).resolve().parents[1]
WORK = SYSTEM / "work"
TB = WORK / "obj_tb_top" / "Vtb_top"

# name -> (tape, patches, switch register, expected halt PC after HLT, max cycles)
TESTS = {
    "d0ab": ("maindec-8e-d0ab-pb.bin", {0o5276: 0o7402, 0o146: 0o7000}, 0o7777, 0o5277),
    "d0bb": ("maindec-8e-d0bb-pb.bin", {0o3740: 0o7402}, 0, 0o3741),
    "d0cc": ("maindec-8e-d0cc-pb.bin", {0o4561: 0o7402}, 0o0200, 0o4622),
    "d0db": ("maindec-8e-d0db-pb.bin", {}, 0o2400, 0o355),
    "d0eb": ("maindec-8e-d0eb-pb.bin", {0o6743: 0o7402}, 0o0400, 0o6744),
    "d0gc": ("maindec-8e-d0gc-pb.bin", {0o404: 0o7402}, 0, 0o405),
}


# Tests that run for hours even in SIMH: check a lockstep prefix only.
PREFIX_ONLY = {"d0cc": 20_000_000}


def run(cmd, **kw):
    return subprocess.run(cmd, capture_output=True, text=True, **kw)


def simh(script: str):
    path = WORK / "maindec_q.simh"
    path.write_text(script)
    return run([os.environ["SIMH_PDP8"], str(path)], timeout=3600).stdout


def main(names) -> int:
    diags = Path(os.environ["SIMH_DIAGS"])
    rc = 0
    for name in names or TESTS:
        tape, patches, sr, want_pc = TESTS[name]
        hexf = WORK / f"md_{name}.hex"
        args = [sys.executable, str(SYSTEM / "scripts/bin2hex.py"), str(diags / tape), str(hexf)]
        for a, v in patches.items():
            args += ["--patch", f"{a:o}={v:o}"]
        run(args)
        trace = WORK / f"md_{name}.trace"
        r = run([str(TB), f"+prog={hexf}", "+start=128", f"+sw={sr}", f"+maxcyc={PREFIX_ONLY.get(name, 2000000000)}",
                 f"+trace={trace}", "+tracemax=200000", f"+tty={WORK / ('md_' + name + '.tty')}"], timeout=36000)
        stopped = "PASS: stopped" in r.stdout or name in PREFIX_ONLY
        rows = [tuple(int(x) for x in l.split()) for l in trace.read_text().splitlines() if l.strip()]
        # The RTL trace logs the boundary at which an interrupt is taken as a
        # row of its own; SIMH history lists only executed instructions, so
        # drop the row that is immediately followed by the vector at 0001.
        rows = [r for i, r in enumerate(rows)
                if not (i + 1 < len(rows) and rows[i + 1][0] == 1 and r[0] != 1)]
        mm = re.search(r"LAST rows=(\d+) pc=(\d+)", r.stdout)
        total = int(mm.group(1)) if mm else len(rows)
        halt_pc = (int(mm.group(2)) + 1) & 0o7777 if mm else -1
        # SIMH: same patches, run to halt for the final state, and history for the prefix.
        pre = "set cpu 4k\nload {}\n".format(diags / tape)
        for a, v in patches.items():
            pre += f"dep {a:o} {v:o}\n"
        pre += f"dep sr {sr:o}\ndep pc 200\n"
        out = "" if name in PREFIX_ONLY else simh(pre + "go\nex pc\nex ac\nexit\n")
        m = re.search(r"^PC:\s+([0-7]+)", out, re.M)
        a = re.search(r"^AC:\s+([0-7]+)", out, re.M)
        simh_pc = int(m.group(1), 8) if m else -1
        # lockstep window: first N instructions
        n = min(len(rows), 60000)
        out = simh(pre + f"set cpu history=65536\nstep {n}\nshow history={n}\nexit\n")
        sim_rows = [(int(x.group(1), 8), int(x.group(3), 8), int(x.group(2)))
                    for x in re.finditer(r"^([0-7]{5})\s+([01])\s+([0-7]{4})", out, re.M)]
        bad = next((i for i in range(min(n, len(sim_rows)))
                    if rows[i] != sim_rows[i]), None)
        if name in PREFIX_ONLY:
            ok = bad is None and len(sim_rows) >= n
        else:
            ok = stopped and halt_pc == want_pc and simh_pc == want_pc and bad is None \
                and len(sim_rows) >= n
        print(f"{name}{' (lockstep prefix only)' if name in PREFIX_ONLY else ''}: {'PASS' if ok else 'FAIL'}  instructions={total} halt_pc={halt_pc:04o} "
              f"expected={want_pc:04o} simh_pc={simh_pc:04o} lockstep_rows={n} "
              f"{'' if bad is None else 'first mismatch at %d rtl=%s simh=%s' % (bad, rows[bad], sim_rows[bad] if bad < len(sim_rows) else None)}")
        rc |= 0 if ok else 1
    return rc


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
