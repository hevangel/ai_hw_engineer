# Am29524 Verification Report

## Result

All verification gates pass in `ai-hw-engineer:latest`.

| Gate | Command | Result |
| --- | --- | --- |
| Transcription guard | `python3 scripts/generate_oracle.py --check-table` | PASS — 14-deep cascade flush, B/A stack shift, Hold, slot 7 (`0x00`), slot 15 (`D` feedthrough), `OE#` |
| Lint | `verilator --lint-only -Wall --top-module amd_am29524 src/amd_am29524.sv` | PASS (0 warnings) |
| Formal bmc / prove / cover | `sh scripts/run_formal.sh` (`smtbmc z3`, depth 12) | PASS — bmc, k-induction `prove`, and all 8 `cover` points (`DONE (PASS, rc=0)`) |
| Lockstep simulation | `sh scripts/run_sim.sh` | PASS — `cases=4090 checks=6167 failures=0` |
| Synthesis | `sh scripts/run_synth.sh` (`yosys check -assert`) | PASS — `393 cells` (`112 $_DFFE_PP_` FFs), Yosys 0.71 (`0.18s`) |

## What is verified

- 14-deep cascaded push (`I1 I0 = 00`: `A0<-D`, `Ak<-A(k-1)`, `B0<-A6`, `Bk<-B(k-1)`).
- Independent B-stack shift (`01`) and A-stack shift (`10`) leaving the non-selected stack intact, plus Hold (`11`).
- Combinational 16:1 output MUX exposing `A0..A6` (`0..6`), constant `8'h00` (`7`), `B0..B6` (`8..14`), and combinational `d_i` feedthrough (`15`), gated by `y_oe_o = ~oe_i`.
- Inductive register equivalence against structural shadow (`prove`) and non-vacuous `cover` reachability.

## Known limits

- Binary `I1..I0` instruction codes and `S3..S0` left-to-right MUX order are documented assumptions in [`spec/spec.md`](../spec/spec.md) because Order # `07593A` does not print numeric tables.
- Cycle-accurate RTL; no AC propagation timing modeled. Power-up initialized to zero in simulation.
