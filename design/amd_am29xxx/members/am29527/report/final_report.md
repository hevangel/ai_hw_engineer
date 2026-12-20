# Am29527 Verification Report

## Result

All verification gates pass in `ai-hw-engineer:latest`.

| Gate | Command | Result |
| --- | --- | --- |
| Transcription guard | `generate_oracle.py --check-table` | PASS — Q15 sample points (`0, 512, 1024, 1536, 2047`) & half-wave symmetry verified |
| Lint | `verilator --lint-only -Wall --top-module amd_am29527` | PASS (0 warnings) |
| Formal bmc / prove / cover | `sh scripts/run_formal.sh` (`smtbmc z3`, depth 2) | PASS — bmc, prove, cover (`DONE (PASS, rc=0)`) |
| Exhaustive simulation | `sh scripts/run_sim.sh` | PASS — `cases=16384 checks=18432 failures=0` |
| Synthesis | `sh scripts/run_synth.sh` (`yosys check -assert -noabc`) | PASS — `1841 cells`, `0` flip-flops, Yosys 0.71 (`0.86s`) |

## What is verified

- Exhaustive byte accuracy across all `2,048` 11-bit addresses (`0..2047`)
  and all `8` enable combinations (`e1_n_i`, `e2_i`, `e3_i`).
- Combinational formal assertions verifying `f_oe_o == (~e1_n_i) & e2_i & e3_i`,
  all datasheet sample constants, and full-table MS-byte sign invariants.

## Known limits

- Combinational functional model; no AC timing delays (`50 ns` tPLH/tPHL spec).
- Uses `-noabc` in `run_synth.sh` (`synth ... -noabc; check -assert`).
