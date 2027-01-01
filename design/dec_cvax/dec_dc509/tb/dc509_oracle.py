#!/usr/bin/env python3
"""Independent cycle-exact reference model and differential runner for DEC DC509."""

from __future__ import annotations

import random
import subprocess
import sys
from pathlib import Path

DESIGN_DIR = Path(__file__).resolve().parents[1]
WORK_DIR = DESIGN_DIR / "work"
REPO_ROOT = Path(__file__).resolve().parents[4]
DOCKER_IMG = "hevangel/ai-hw-engineer:latest"


def model_dc509(stim: list[tuple[int, int, int, int, int, int]]) -> list[tuple[int, ...]]:
    phase = 0
    reset_ff1 = reset_ff2 = 0
    err_ff1 = err_ff2 = 1
    rdy_ff1 = rdy_ff2 = 1
    stretch = 4
    reset_reg = 0
    err_sync = 1
    rdy_sync = 1
    out: list[tuple[int, ...]] = []
    for rst_n, pwr_ok, reset_in_n, err_in_n, rdy_in_n, clk_en in stim:
        phi1 = 1 if phase == 0 else 0
        phi2 = 1 if phase == 1 else 0
        phi3 = 1 if phase == 2 else 0
        phi4 = 1 if phase == 3 else 0
        if not rst_n:
            phase = 0
            reset_ff1 = reset_ff2 = 0
            err_ff1 = err_ff2 = 1
            rdy_ff1 = rdy_ff2 = 1
            stretch = 4
            reset_reg = 0
            err_sync = 1
            rdy_sync = 1
        else:
            if clk_en:
                phase = (phase + 1) & 3
            new_r1 = 1 if (pwr_ok and reset_in_n) else 0
            new_r2 = reset_ff1
            new_e1, new_e2 = err_in_n, err_ff1
            new_d1, new_d2 = rdy_in_n, rdy_ff1
            if (not pwr_ok) or (not reset_ff2):
                reset_reg = 0
                stretch = 4
            elif clk_en and phi4 and stretch != 0:
                stretch -= 1
                if stretch == 0:
                    reset_reg = 1
            if phi3:
                err_sync = err_ff2
            if phi4:
                rdy_sync = rdy_ff2
            reset_ff1, reset_ff2 = new_r1, new_r2
            err_ff1, err_ff2 = new_e1, new_e2
            rdy_ff1, rdy_ff2 = new_d1, new_d2
        op1 = 1 if phase == 0 else 0
        op2 = 1 if phase == 1 else 0
        op3 = 1 if phase == 2 else 0
        op4 = 1 if phase == 3 else 0
        cpu_clk = 1 if (op1 or op2) else 0
        sup_clk = 3 if cpu_clk else 0
        mos_clk = 0xF if (op2 or op3) else 0
        reset_sync = 1 if (pwr_ok and reset_reg) else 0
        out.append((op1, op2, op3, op4, op1, cpu_clk, cpu_clk, sup_clk, mos_clk, reset_sync, err_sync, rdy_sync))
    return out


def build_stim() -> list[tuple[int, int, int, int, int, int]]:
    stim: list[tuple[int, int, int, int, int, int]] = []
    # Initial sync reset
    stim.extend([(0, 0, 1, 1, 1, 1)] * 4)
    # Power-on ramp and 4-microcycle release
    stim.extend([(1, 1, 1, 1, 1, 1)] * 32)
    # Async reset_in_n pulses of width 1..6 across all 4 phases
    for w in range(1, 7):
        for pad in range(4):
            stim.extend([(1, 1, 1, 1, 1, 1)] * pad)
            stim.extend([(1, 1, 0, 1, 1, 1)] * w)
            stim.extend([(1, 1, 1, 1, 1, 1)] * 28)
    # Brownout pwr_ok drop
    stim.extend([(1, 0, 1, 1, 1, 1)] * 3)
    stim.extend([(1, 1, 1, 1, 1, 1)] * 28)
    # ERR and RDY pulses across phases
    for pad in range(4):
        stim.extend([(1, 1, 1, 1, 1, 1)] * pad)
        stim.extend([(1, 1, 1, 0, 1, 1)] * 2)
        stim.extend([(1, 1, 1, 1, 0, 1)] * 2)
        stim.extend([(1, 1, 1, 1, 1, 1)] * 8)
    # clk_en gating hold & resume
    stim.extend([(1, 1, 1, 1, 1, 0)] * 7)
    stim.extend([(1, 1, 1, 1, 1, 1)] * 12)
    # Randomized fuzz (250 cycles)
    rng = random.Random(20261231)
    for _ in range(250):
        pwr = 0 if rng.random() < 0.03 else 1
        ri = 0 if rng.random() < 0.05 else 1
        ei = 0 if rng.random() < 0.15 else 1
        di = 0 if rng.random() < 0.15 else 1
        en = 0 if rng.random() < 0.10 else 1
        stim.append((1, pwr, ri, ei, di, en))
    return stim


def main() -> int:
    WORK_DIR.mkdir(parents=True, exist_ok=True)
    stim = build_stim()
    exp = model_dc509(stim)
    stim_path = WORK_DIR / "stim.txt"
    out_path = WORK_DIR / "out.txt"
    stim_path.write_text("".join(f"{r} {p} {ri} {ei} {dy} {en}\n" for r, p, ri, ei, dy, en in stim))

    proc = subprocess.run(
        ["docker", "run", "--rm", "-v", f"{REPO_ROOT}:/workspace", "-w", "/workspace",
         DOCKER_IMG, "./design/dec_cvax/dec_dc509/work/obj_dir/Vtb_dec_dc509"],
        text=True, capture_output=True, timeout=60,
    )
    if proc.returncode != 0:
        print(proc.stdout + proc.stderr)
        return 1

    got_lines = [ln.strip() for ln in out_path.read_text().splitlines() if ln.strip()]
    assert len(got_lines) == len(exp), f"len mismatch {len(got_lines)} != {len(exp)}"
    mismatches = 0
    saw_release = 0
    prev_rs = 0
    for i, (ln, ev) in enumerate(zip(got_lines, exp)):
        toks = ln.split()
        gv = tuple(int(toks[k], 16 if k in (7, 8) else 10) for k in range(12))
        if gv != ev:
            if mismatches < 10:
                print(f"MISMATCH cycle={i} stim={stim[i]} exp={ev} got={gv}")
            mismatches += 1
        if prev_rs == 0 and gv[9] == 1:
            saw_release += 1
            if gv[0] != 1:
                print(f"ERROR cycle={i}: reset_sync_n rose off phi1!")
                mismatches += 1
        prev_rs = gv[9]

    print(f"SUMMARY: {len(exp) - mismatches}/{len(exp)} exact cycles, {mismatches} mismatches, reset_releases={saw_release}")
    return 0 if mismatches == 0 and saw_release >= 6 else 1


if __name__ == "__main__":
    sys.exit(main())
