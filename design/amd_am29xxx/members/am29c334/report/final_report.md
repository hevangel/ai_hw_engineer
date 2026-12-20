# Am29C334 final report

## Result

All verification gates pass in [`scripts/run_all.sh`](../scripts/run_all.sh)
for [`amd_am29c334.sv`](../src/amd_am29c334.sv):

| Gate | Command | Result |
| --- | --- | --- |
| Oracle self-check | `python3 scripts/generate_oracle.py --check-table` | PASS |
| Lint | `verilator --lint-only -Wall --top-module amd_am29c334 src/amd_am29c334.sv` | PASS (0 warnings) |
| Formal bmc | `sby -f amd_am29c334.sby bmc` (`WORDS=4` abstraction, depth 10, `smtbmc z3`, `clk2fflogic`) | PASS (3s, `DONE (PASS, rc=0)`) |
| Formal prove | `sby -f amd_am29c334.sby prove` (`WORDS=4` abstraction, depth 10, `smtbmc z3`, `clk2fflogic`) | PASS — successful proof by k-induction (`3s`, `DONE (PASS, rc=0)`) |
| Formal cover | `sby -f amd_am29c334.sby cover` (`WORDS=4` abstraction, depth 12, `smtbmc z3`, `clk2fflogic`) | PASS (all non-pipelined, pipelined, forwarding, and byte-lane reachability traces hit at step 0, `DONE (PASS, rc=0)`) |
| Lockstep simulation | `sh scripts/run_sim.sh` (full `WORDS=64` array) | PASS — `TEST PASSED: 38719 drive cases, 118755 checks` |
| Synthesis | `sh scripts/run_synth.sh` (`yosys synth -top amd_am29c334; check -assert`, full `WORDS=64`) | PASS — `Found and reported 0 problems.`, `19,546` cells (`5.67s`, `86.55 MB` peak, Yosys 0.71) |

## What is verified

- **Non-Pipelined Mode (`PIPE = 1`)**: asynchronous 64 × 18-bit dual-port RAM latches split by low/high 9-bit byte lanes, read/write address multiplexing on `WEAC`/`WEBC`, level-sensitive `YA`/`YB` output latches (`LEA`/`LEB`), and `OEA`/`OEB` output-enable pad splits.
- **Pipelined Mode (`PIPE = 0`)**: positive-edge clocked `CLKA`/`CLKB` register updates over a dual-clock XOR Live Value Table (LVT) array, `LEA`/`LEB` immunity, registered `YA`/`YB` outputs, and independent low/high-byte forwarding comparators (`A->A`, `B->A`, `B->B`, `A->B`).
- **Known verification boundary / limitation**: SymbiYosys formal proofs parameterize `WORDS = 4` via `hierarchy -top amd_am29c334 -chparam WORDS 4` (constraining addresses `ara_i`, `awa_i`, `arb_i`, `awb_i` and `anyconst` watched addresses to `0..3`) so `clk2fflogic` + `z3` finishes k-induction cleanly on two vCPUs; full 64-word address coverage (`0..63`) and multi-cell independence are verified in the 38,719-case lockstep simulation and Yosys synthesis. Electrical AC timings and board-level cascading are outside RTL scope.
