# Am29C325 final report

## Result

All verification gates pass via the shared `Am29325` verification suite
([`scripts/run_all.sh`](../scripts/run_all.sh), delegating to
`../../am29325/scripts/run_all.sh`). `Am29C325` shares identical logical,
pin, register-control, and IEEE/DEC floating-point behavior with
[`Am29325`](../../am29325/README.md) while fabricated in CMOS with reduced
standby/active power (1988 *Am29C300/29300 Data Book*, pp. 4-78..4-132).

| Gate | Command | Result |
| --- | --- | --- |
| Transcription guard | `python3 ../../am29325/scripts/generate_oracle.py --check-table` | PASS |
| Vector generation | `python3 ../../am29325/scripts/generate_oracle.py` | 16,389 half-cycle vectors (488 independently verified) |
| Lint | `verilator --lint-only -Wall --top-module amd_am29325` | PASS |
| Lockstep simulation | `sh ../../am29325/scripts/run_sim.sh` | PASS — `cases=16389 checks=49163 failures=0` |
| Formal bmc | `sby -f amd_am29325.sby bmc` (depth 20, `smtbmc z3`, `clk2fflogic`) | PASS (`PASS 0 1130`) |
| Formal cover | `sby -f amd_am29325.sby cover` (`smtbmc z3`, `clk2fflogic`) | PASS (`PASS 0 25`) |
| Formal prove | — | DROPPED (dual-edge `clk2fflogic` holding register state space; see `am29325/report/final_report.md`) |
| Synthesis | `sh ../../am29325/scripts/run_synth.sh` (`yosys check -assert`) | PASS — 0 problems, 12,064 cells (`29.41s`, Yosys 0.71) |

## What is verified

- Shared RTL [`amd_am29325.sv`](../../am29325/src/amd_am29325.sv) implements
  all 8 operations (`R+S`, `R-S`, `S-R`, `R*S`, `2-S`, `INT-TO-FP`,
  `FP-TO-INT`, `IEEE<->DEC`), all 4 rounding modes, `ENR`/`ENS`/`ENF`,
  `FT0`/`FT1` feedthrough, `I3`/`I4` internal feedback paths, 32-bit
  single-bus falling-edge `S` holding register, and 16-bit two-bus
  demultiplexing (`OE_N` pad split).
- Complete pin and functional parity between bipolar `Am29325` and CMOS
  `Am29C325`; electrical timing/power specifications remain outside digital
  RTL scope.
