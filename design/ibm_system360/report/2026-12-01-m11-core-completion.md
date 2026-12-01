# IBM System/360 — M11: Core Non-FP ISA Completion and Instruction-Fetch Protection

Date: 2026-12-01
Scope: the shared S/360 engine, eleventh increment (program issue
[#379](https://github.com/hevangel/ai_engineer/issues/379), shared-engine issue
[#384](https://github.com/hevangel/ai_engineer/issues/384), protection/interrupts
issue [#385](https://github.com/hevangel/ai_engineer/issues/385)).
Author: coding agent working under `AGENTS.md`.

## 1. What this increment adds

Twenty-five instructions plus instruction-fetch protection (A22-6821-7
pp. 26-30, 32, 54-57, 64-70, 72-73), taking the implemented set from 67 to 92
operations and completing **every non-floating-point, non-channel-I/O
instruction** of the A22-6821-7 manual:

| Group | Instructions | Implementation |
|---|---|---|
| Branching & linkage (pp. 64-67) | `BALR` (`05`), `BAL` (`45`), `BCTR` (`06`), `BCT` (`46`), `BXH` (`86`), `BXLE` (`87`) | Link info `{ILC, CC, program mask, updated IA}` into `R1` with branch target captured before `R1` write; `BCT`/`BCTR` 32-bit decrement without overflow; `BXH`/`BXLE` signed comparison against `R3 \| 1` |
| Load/Store Multiple (pp. 26, 32) | `LM` (`98`), `STM` (`90`) | Multi-cycle word-per-cycle loops (`S_LM`, `S_STM`) wrapping registers `15 -> 0`; fullword alignment (`ea[1:0] == 0`), whole-range addressing, and whole-range protection checked up front |
| Sign/complement & logical add/sub (pp. 27-30) | `LPR` (`10`), `LNR` (`11`), `LCR` (`13`), `ALR` (`1E`), `AL` (`5E`), `SLR` (`1F`), `SL` (`5F`) | `LPR`/`LCR` fixed-point overflow on `0x8000_0000` (CC 3, mask bit 36); `AL`/`ALR`/`SL`/`SLR` 32-bit logical arithmetic with `CC = {carry, result != 0}` and no overflow interruption |
| Logical shifts (pp. 56-57) | `SRL` (`88`), `SLL` (`89`), `SRDL` (`8C`), `SLDL` (`8D`) | Zero-filled single/double logical shifts, CC unchanged, even-`R1` specification check (code 6) on `SRDL`/`SLDL` |
| Immediate logical & test-and-set (pp. 54-56, 73) | `NI` (`94`), `OI` (`96`), `XI` (`97`), `TS` (`93`) | Read-modify-write byte operations with fetch+store protection checks; `TS` sets CC from bit 0 of the byte and writes `0xFF` |
| Storage-key instructions & fetch protection (pp. 68-70, 72-73) | `SSK` (`08`), `ISK` (`09`), instruction-fetch protection | Privileged `SSK`/`ISK` access the 4-bit key (bits 24-27) and fetch-protect bit (bit 28) of the 2 KiB block in `R2` (code 6 if `R2[3:0] != 0`, code 5 if out of range); instruction fetch from a fetch-protected mismatched-key block raises code 4 with ILC 0 |

### Pre-existing defects fixed in this increment

1. **`operand_out_of_range` gating (`ibm_s360_cpu.sv`)**: previously checked
   `out_of_range(ea)` on every instruction, including RR operations, `LA`,
   branches, and shifts (which do not reference storage at `ea`, p. 34). Now
   gated strictly to storage-referencing operations; `OP_IC`, `OP_M`, `OP_D`,
   `OP_EX` were also added to `needs_operand_fetch` and `OP_STC` to
   `needs_store`.
2. **`ex_active_q` cleared on interruption entry (`S_INT_LOAD`)**: an exception
   raised inside an `EXECUTE` subject (such as `EX` of `EX`, code 3) previously
   left `ex_active_q` set during the handler's first instruction; also guarded
   `ex_active_q` branch override with `is_branch && branch_taken`.
3. **64-bit arithmetic shift sign bit (`shift_cc`)**: `SLDA`/`SRDA` previously
   tested bit 31 instead of bit 63 for CC 1 vs CC 2.
4. **Formal port width (`ibm_s360_cpu_props.sv`)**: widened `op` from `[5:0]`
   to `[6:0]` to match 7-bit `s360_op_e`.

## 2. Results

### 2.1 Lint

`verilator --lint-only -Wall` on the RTL and on RTL plus testbench: **0
warnings, 0 errors**.

### 2.2 Simulation

`tb_ibm_s360_cpu` reports `IBM S360 M11 CORE TESTS PASSED (360 checks)` — 294
from the M10 suite plus 66 new checks across tests 45-54 covering all 25 new
instructions, register wrap-around in `STM`/`LM`, `BALR` same-register linkage,
`BXH` odd-`R3` vs `BXLE` even-`R3`, `LCR` fixed-point overflow, `ALR`/`SLR`
carry/CC without overflow, `SLDL` odd-`R1` specification check, `SSK`/`ISK`
privileged and specification checks, and instruction-fetch protection (code 4,
ILC 0). Tests 24-25 (M8 operand-fetch protection) were updated to place their
protected data operand in block 1 (`0x0800`) rather than block 0 (`0x0200`)
because block 0 holds the executing instructions and is now checked for
instruction-fetch protection.

### 2.3 Synthesis

Yosys synthesis (`scripts/run_synth.sh`): **0 problems, no latches inferred**.

### 2.4 Differential oracle

`tools/oracle/run_diff.py`: **59/59 cases agree** with the independent Model 30
emulator (`s360-model30-v01`) — 35 directed cases (9 new: `balr_bal`,
`bct_bctr`, `bxh_bxle`, `stm_lm`, `lpr_lnr_lcr`, `al_sl`, `log_shifts`,
`ni_oi_xi_ts`, `ssk_isk`) plus 24 randomised cases.

### 2.5 Formal

All seven SymbiYosys jobs for `ibm_s360_alu` (bmc, cover), `ibm_s360_addr`
(bmc, cover), and `ibm_s360_psw` (bmc, prove, cover) **PASS**. For
`ibm_s360_cpu [bmc]` (depth 12, `smtbmc yices`), steps 0–8 passed with 0
assertion failures in 8m 11s before hitting the environment's 10-minute
single-command timeout; full depth-12 completion should be run on a host without
a 10-minute command cap (or with a faster SMT solver such as Bitwuzla).

## 3. Limits

- Floating point remains unimplemented (raises code 1) — the last instruction
  group outside channel I/O.
- Channel I/O (`SIO`/`TIO`/`HIO`/`TCH`), CCW/IPL, I/O and machine-check
  interruptions, and Model 67 DAT remain out of scope for this increment.
- Single-word RX operations (`L`/`ST`/`A`/`S`/`C`/`CL`/`N`/`O`/`X`/`AL`/`SL`/
  `M`/`D`) still do not check fullword alignment (deviation §5.3).
- `ibm_s360_cpu [bmc]` reached step 8 of 12 (0 failures) within the 10-minute
  remote command timeout.

## 4. Verification matrix

| Check | Result |
|---|---|
| `verilator --lint-only -Wall` (RTL; RTL + testbench) | 0 warnings, 0 errors |
| Self-checking testbench (54 groups) | PASS — 360 checks |
| Yosys synthesis | 0 problems, no latches inferred |
| Differential oracle (directed + random) | 59/59 agree |
| Formal ALU/address/PSW jobs (7 jobs) | PASS |
| Formal core BMC (`ibm_s360_cpu [bmc]`) | Steps 0–8/12 clean (0 failures; hit 10-min VM command timeout) |
