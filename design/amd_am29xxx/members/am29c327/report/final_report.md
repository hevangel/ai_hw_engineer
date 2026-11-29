# Am29C327 final report

## Result

All verification gates pass in [`scripts/run_all.sh`](../scripts/run_all.sh)
for [`amd_am29c327.sv`](../src/amd_am29c327.sv) and its modular ALU hierarchy:

| Gate | Command | Result |
| --- | --- | --- |
| Oracle self-check | `python3 scripts/generate_oracle.py --check-table` | PASS (`all IEEE/DEC/IBM/Int formats, Table 6 flags, and 8 I/O modes match`) |
| Lint | `verilator --lint-only -Wall --top-module amd_am29c327` across all 6 RTL SV files | PASS (0 warnings) |
| Formal bmc | `sby -f amd_am29c327.sby bmc` (`depth 8`, `smtbmc z3`, `clk2fflogic`, `$anyseq` ALU stub) | PASS (`27s`, `DONE (PASS, rc=0)`) |
| Formal prove | `sby -f amd_am29c327.sby prove` (`depth 8`, `smtbmc z3`, `clk2fflogic`, `$anyseq` ALU stub) | PASS (`26s`, `successful proof by k-induction.`, `DONE (PASS, rc=0)`) |
| Formal cover | `sby -f amd_am29c327.sby cover` (`depth 12`, `smtbmc z3`, `clk2fflogic`) | PASS (`3s`, all 14 mode/pipeline/pad/MSERR cover targets hit at step 3, `DONE (PASS, rc=0)`) |
| ALU differential sim | `Vamd_am29c327_alu` against `generate_oracle.py --alu-vectors --cases 50000` | PASS — `TEST PASSED: am29c327 ALU differential (50000 cases)` |
| Chip lockstep sim | `Vtb_top` against `generate_oracle.py` half-cycle oracle | PASS — `TEST PASSED: 17314 half-cycle cases, 86570 checks` |
| Synthesis | `sh scripts/run_synth.sh` (`yosys` native `-sv`: `hierarchy -check -top amd_am29c327; proc; flatten; opt; memory; opt; check -assert; stat`) | PASS — `Found and reported 0 problems.`, `6,174` cells (`120.86s`, `628.97 MB` peak, Yosys 0.71) |

## What is verified

- **ALU operations & formats (`50,000` random + directed differential cases)**: all IEEE SP/DP (normal, denormal, gradual underflow, `TRP` ±192/±1536, `SU`, `SAT`, affine/projective infinity, signaling/quiet NaNs), DEC `F`/`D`/`G` (reserved operands, overflow->R), IBM `SP`/`DP` (`BS`/`BU` significance & underflow masks), 32/64-bit integer/MAC/funnel-shift/conversions, `Table 6` flag placement (`S`, `Z`, `X`, `U`, `V`, `R`, `I`, `C`, `W`, `EQ`, `GT`, `LT`, `UN`), and all input/output sign-change blocks (`SIP`/`SIQ`/`SIT`/`SIF`).
- **Chip wrapper & half-cycle I/O (`17,314` half-cycle vectors, `86,570` checks + formal `bmc`/`prove`/`cover`)**: all 8 input bus demux modes (`M16..M14`), falling-edge (`M15=0`) vs rising-edge (`M15=1`) `RT`/`ST` capture, `R`/`S`/`I`/`Mode`/`F`/`Status`/`RF[0..7]` enables and holds, Flow-Through (`M20=0`), Single-Pipeline (`M20..19=10`), and Double-Pipeline MAC (`M20..19=11`) with Stage-2 `T` operand override, `M17`/`M18` feedthrough, `FSEL` 32-bit MSW/LSW mux, `OEF`/`OES`/`SLAVE` pad splits, and `MSERR` comparison.
- **Known verification boundary / limitation**:
  - Formal proofs abstract `amd_am29c327_alu` with a symbolic `$anyseq` blackbox stub (`formal/amd_am29c327_alu_stub_props.sv`) and pin `clk_i` to toggle deterministically so `clk2fflogic` + `z3` complete full k-induction (`prove`) within 30s without unrolling the 62×62 multiplier and 256-bit FP shifters inside SMT; the real ALU datapath is verified against the Python oracle across `50,000` randomized cases and inside the `17,314`-case chip lockstep simulation.
  - Synthesis (`scripts/run_synth.sh`) uses Yosys's coarse synthesis flow (`proc; flatten; opt; memory; opt; check -assert; stat`) without the `share` mux-sharing / `abc` technology-mapping passes, which otherwise enumerate exponentially many activation patterns over the wide 256-bit FP multiplexers.
