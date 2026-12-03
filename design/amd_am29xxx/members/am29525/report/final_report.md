# Am29525 Verification Report

## Result

All verification gates pass in `ai-hw-engineer:latest`.

| Gate | Command | Result |
| --- | --- | --- |
| Transcription guard | `python3 ../am29524/scripts/generate_oracle.py --variant-9525 --check-table` | PASS — 16-deep cascade flush, B/A stack shift, Hold, slot 7 (`A7`), slot 15 (`B7`), `OE#` |
| Lint | `verilator --lint-only -Wall --top-module amd_am29525 ...` | PASS (0 warnings) |
| Formal bmc / prove / cover | `sh scripts/run_formal.sh` (`smtbmc z3`, depth 12) | PASS — bmc, k-induction `prove`, and `cover` (`DONE (PASS, rc=0)`) |
| Lockstep simulation | `sh scripts/run_sim.sh` | PASS — `cases=4098 checks=6150 failures=0` |
| Synthesis | `sh scripts/run_synth.sh` (`yosys check -assert`) | PASS — `425 cells` (`128 $_DFFE_PP_` FFs), Yosys 0.71 (`0.19s`) |

## What is verified

- Instantiates `amd_am29524 #(.VARIANT_9525(1'b1))` with 16-deep cascaded push (`A0..A7 -> B0..B7`), independent B/A 8-deep shifts, and Hold.
- Output MUX slots `4'h7 -> A7` and `4'hF -> B7` asserted formally and checked across 4,098 lockstep simulation vectors.
- Synthesizes cleanly to exact `128` flip-flops (`16 x 8`).

## Known limits

- Inherits the instruction/MUX assumption ledger recorded in [`am29524/spec/spec.md`](../../am29524/spec/spec.md).
- Cycle-accurate RTL; no AC propagation timing modeled.
