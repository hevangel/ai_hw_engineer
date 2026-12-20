# IBM System/360 — M12 Hexadecimal Floating Point

- Date: 2026-12-01
- Milestone: M12 (hexadecimal floating point — 44 short and long RR/RX operations, 92 -> 136 total)
- Owning issues: [ai_engineer#379](https://github.com/hevangel/ai_engineer/issues/379), [ai_engineer#384](https://github.com/hevangel/ai_engineer/issues/384)
- Primary reference: IBM System/360 Principles of Operation, form A22-6821-7 (pp. 41–52, 68–70)
- Independent oracle: `luiscunhacsc/s360-model30-v01` commit `4c379fceda39250fad7385eac15630d99281debf` (`src/core.js` + `src/fp.js`, see [spec/sources.md](../spec/sources.md))

## 1. Summary of changes

M12 adds the complete IBM System/360 hexadecimal floating-point facility (44 instructions, both 32-bit short `P=6` and 64-bit long `P=14` formats) and the four floating-point program interruption causes (codes 12–15) plus floating-point specification checks (code 6), completing every non-channel-I/O instruction of A22-6821-7 (136 operations total).

### RTL
- [`src/ibm_s360_defs.svh`](../src/ibm_s360_defs.svh): widened `s360_op_e` from 7 to 8 bits, added opcodes `20`–`3F` (RR) and `60`–`7F` (RX) (`OP_LPDR`..`OP_SU`), and added `s360_fpu_op_e`.
- [`src/ibm_s360_fpu.sv`](../src/ibm_s360_fpu.sv): standalone hexadecimal floating-point execution unit implementing:
  - Sign manipulation (`LPDR`/`LPER`, `LNDR`/`LNER`, `LTDR`/`LTER`, `LCDR`/`LCER`) and unnormalized 1-bit right-shift halve (`HDR`/`HER`, CC unchanged).
  - Exact algebraic comparison (`CDR`/`CD`/`CER`/`CE`).
  - Normalized (`ADR`/`AD`/`SDR`/`SD`, `AER`/`AE`/`SER`/`SE`) and unnormalized (`AWR`/`AW`/`SWR`/`SW`, `AUR`/`AU`/`SUR`/`SU`) add/subtract with 1 hexadecimal guard digit during alignment.
  - Iterative radix-16 multiplication (`MDR`/`MD`, `MER`/`ME`, 6 cycles short / 14 cycles long; `MER`/`ME` always writes a 64-bit long product; CC unchanged).
  - Iterative restoring binary division (`DDR`/`DD`, `DER`/`DE`, 24 cycles short / 56 cycles long; zero divisor fraction raises code 15 suppressed; CC unchanged).
  - Program interruptions 12 (exponent overflow, unmasked, completed with wrapped characteristic), 13 (exponent underflow, gated by PSW bit 38 `pmask[1]`), 14 (significance, gated by PSW bit 39 `pmask[0]`), and 15 (FP divide by zero, suppressed).
- [`src/ibm_s360_cpu.sv`](../src/ibm_s360_cpu.sv): added 4×64-bit floating-point registers (`FPR 0, 2, 4, 6`), `fpr_dbg[255:0]` observation port, 5 FP sequencer states (`S_FP_LD0`, `S_FP_LD1`, `S_FP_WAIT`, `S_FP_ST0`, `S_FP_ST1`), FP specification checks (invalid FPR number `r[0] || r[3]`, 8-byte alignment for `60`–`6F`, 4-byte alignment for `70`–`7F`), addressing/protection checks for FP storage operands, and completed-exception PSW/FPR commit paths.

### Verification & Tooling
- [`tb/tb_ibm_s360_cpu.sv`](../tb/tb_ibm_s360_cpu.sv): connected `fpr_dbg`, added `check_fpr`, and added Tests 55–66 covering all 44 FP instructions, short right-half preservation, `MER`/`ME` 64-bit product, guard-digit subtraction, unnormalized `HER`, CC preservation on load/store/halve/multiply/divide, specification checks (code 6), exponent overflow (code 12), masked/unmasked exponent underflow (code 13), masked/unmasked significance (code 14), and FP divide by zero (code 15).
- [`formal/ibm_s360_fpu_props.sv`](../formal/ibm_s360_fpu_props.sv) and [`formal/ibm_s360_fpu.sby`](../formal/ibm_s360_fpu.sby): standalone SymbiYosys BMC (depth 8) and cover (depth 10) harness for `ibm_s360_fpu`; wired into [`scripts/run_formal.sh`](../scripts/run_formal.sh) and updated [`formal/ibm_s360_cpu_props.sv`](../formal/ibm_s360_cpu_props.sv) / [`formal/ibm_s360_cpu.sby`](../formal/ibm_s360_cpu.sby).
- [`tb/tb_oracle.sv`](../tb/tb_oracle.sv), [`tools/oracle/rtl_dump.py`](../tools/oracle/rtl_dump.py), [`tools/oracle/run_diff.py`](../tools/oracle/run_diff.py), [`tools/oracle/js_run.js`](../tools/oracle/js_run.js), [`tools/oracle/cases.py`](../tools/oracle/cases.py): preloaded `src/fp.js`, added 64-bit FPR dump/comparison across all 4 FPRs, and added 8 directed FP differential cases.

## 2. Measured verification results

All tool runs executed in `ai-hw-engineer:latest` (Verilator 5.054, Yosys 0.69, SymbiYosys + Yices / Z3) from the repository worktree root.

| Gate | Command | Result |
|---|---|---|
| RTL & TB lint | `sh design/ibm_system360/scripts/run_lint.sh` | **PASS** — 0 warnings on 7 RTL modules and testbench (`Verilator -Wall`) |
| Directed simulation | `sh design/ibm_system360/scripts/run_sim.sh` | **PASS** — `IBM S360 M12 CORE TESTS PASSED (430 checks)` across Tests 1–66 |
| Synthesis | `sh design/ibm_system360/scripts/run_synth.sh` | **PASS** — `Found and reported 0 problems`, `no latches inferred`; `ibm_s360_cpu`: 5,149 cells (excluding submodules), `ibm_s360_fpu`: 463 cells |
| Differential oracle | `ORACLE_ROOT=... python3 design/ibm_system360/tools/oracle/run_diff.py` | **PASS** — **67/67 cases agree** (43 directed including 8 FP cases + 24 randomized), comparing PSW, 16 GPRs, 4 FPRs, and memory |
| Formal: `ibm_s360_alu` | `sby -f ibm_s360_alu.sby bmc` / `cover` | **PASS** (depth 1, Z3) |
| Formal: `ibm_s360_addr` | `sby -f ibm_s360_addr.sby bmc` / `cover` | **PASS** (depth 1, Z3) |
| Formal: `ibm_s360_psw` | `sby -f ibm_s360_psw.sby bmc` / `prove` / `cover` | **PASS** (depth 12 BMC + k-induction proof + 5 covers, Z3) |
| Formal: `ibm_s360_fpu` | `sby -f ibm_s360_fpu.sby bmc` / `cover` | **PASS** (depth 8 BMC, depth 10 cover — all 8 cover points reached including codes 12/13/14/15 and iterative short multiply, Yices) |
| Formal: `ibm_s360_cpu` | `timeout 240 sby -f ibm_s360_cpu.sby bmc` | **BOUNDED / PARTIAL** — steps 0–2 checked with 0 assertion failures in 240s (solver timeout before depth 12 due to combined 64-bit integer divider, 32-digit BCD multiplier, and FPU state space) |

## 3. Emulator deviations observed and documented

Inspecting `s360-model30-v01/src/fp.js` against A22-6821-7 identified two emulator deviations from the IBM manual (recorded as assumption **A-14** in [`spec/spec.md`](../spec/spec.md)):

1. **Condition code on multiply and divide**: `fp.js` routes results through `fpStore`, which overwrites `psw.cc` on `MD`/`MDR`/`ME`/`MER`/`DD`/`DDR`/`DE`/`DER`. A22-6821-7 pp. 48–49 explicitly state that the condition code remains unchanged. Our RTL follows A22-6821-7; `fp_mul_div_long` and `fp_mul_div_short` in `cases.py` set `ignore_cc=True` while `tb_ibm_s360_cpu.sv` Tests 60–61 directly assert CC preservation.
2. **Halve normalization**: `fp.js` normalizes the result of `HDR`/`HER`, whereas A22-6821-7 p. 49 explicitly states that normalization and testing for zero fraction do not take place. Our RTL follows A22-6821-7; `fp_sign_hlv` in `cases.py` uses operands whose halved fraction is already normalized, while `tb_ibm_s360_cpu.sv` Test 56 directly verifies unnormalized `HER` (`4110_0000` -> `4108_0000`).

## 4. Remaining scope and limitations

- Channel I/O (`SIO`/`TIO`/`HIO`/`TCH`), CCW execution, I/O and machine-check interruptions, and IPL are not yet implemented (next milestone, #386).
- Full-CPU formal BMC (`ibm_s360_cpu [bmc]`) does not reach depth 12 within a 240s budget on this host; full-core verification relies on the 9 passing standalone module formal tasks (`alu`, `addr`, `psw`, `fpu`), the 430-check directed testbench, and the 67-case independent differential oracle.
- No historical IBM S/360 diagnostics or operating systems have been executed yet (#441, #429).
