# DEC MicroVAX 78132 (`DC337`) — Final Verification Report

## 1. Summary

The DEC MicroVAX 78132 (`DC337` / `78132-GA`) floating-point accelerator RTL
model in `design/dec_vax/microvax_78132/src/` passed all four automated gates
via `./design/dec_vax/microvax_78132/scripts/run_all.sh` (exit code `0`,
`[microvax_78132] ALL GATES PASSED.`):

- **Lint:** Verilator 5.054 `--lint-only -Wall` — **0 warnings** (`LINT_CLEAN`).
- **Differential Simulation (Independent Oracle):** **429 / 429 exact bit-for-bit matches** (`0` mismatches) against host **SIMH `/usr/bin/vax` V3.8-1** across `F_floating`, `D_floating`, and `G_floating` arithmetic, rounding, conversions, `EMOD*`, integer `MULL`/`DIVL`/`EMUL`/`EDIV`, exceptions, and 300 randomized vectors.
- **Formal Verification:** SymbiYosys (`SBY v0.71-7-gb21f778`, `read_slang`) — **4 / 4 tasks PASS**, including **6 / 6 non-vacuity covers** reached in `cover_top`.
- **Synthesis:** Yosys 0.71 (`read_slang` frontend) — **0 problems**, **22,299 cells**, **972 flip-flops**, `20.47s`, `169.80 MB` peak RAM.

Tracked issues:
- Primary: [hevangel/ai_hw_engineer#631](https://github.com/hevangel/ai_hw_engineer/issues/631) (parent [#629](https://github.com/hevangel/ai_hw_engineer/issues/629))
- Overlapping tracker: [hevangel/ai_hw_engineer#655](https://github.com/hevangel/ai_hw_engineer/issues/655) (parent [#640](https://github.com/hevangel/ai_hw_engineer/issues/640))

## 2. Toolchain and Reproduction

| Tool | Version / Location |
| --- | --- |
| Container image | `hevangel/ai-hw-engineer:latest` (`sha256:6735df16a121ad5d2d09e87f89f0ebcf9ec521e03ad926e123e6b43bf3eb74d`) |
| Verilator | `5.054 2026-11-01 rev v5.054` (Docker) |
| Yosys | `0.71` (`git sha1 b4c586fd3`, `read_slang` frontend, Docker) |
| SymbiYosys | `v0.71-7-gb21f778` (Docker) |
| SMT solvers | `z3` 5.5.0 (`/opt/z3/bin/z3`), `yices-smt2` (`/opt/yices/bin/yices-smt2`) |
| Independent Oracle | Host `SIMH /usr/bin/vax` V3.8-1 (`simh 3.8.1-6.1build2`, Ubuntu 24.04) |

Reproduction command (from repository root):

```sh
./design/dec_vax/microvax_78132/scripts/run_all.sh
```

Individual gates: `run_lint.sh`, `run_formal.sh`, `run_sim.sh`, `run_synth.sh`.

## 3. RTL Architecture

- `src/dec_78132_pkg.sv`: Middle-endian VAX `F`/`D`/`G` unpack/pack helpers, dirty-zero detection, reserved-operand detection, round-half-away-from-zero packing, condition-code and trap enums.
- `src/dec_78132_addsub.sv`: Combinational exponent align, guard/round/sticky tracking, add/subtract, normalize, and pack for `F`/`D`/`G`.
- `src/dec_78132_muldiv.sv`: Multi-cycle 64×64 shift-add multiplier (128-bit right-shift accumulator) and 128÷64 restoring divider.
- `src/dec_78132_cvt.sv`: Integer↔float, float↔float, `CVTR*L`, and `EMOD*` normalization/truncation conversions (with SIMH-verified overflow truncation for `1 <= exp <= 87`).
- `src/dec_78132.sv`: Valid/ready coprocessor wrapper dispatching `F`/`D`/`G` ops, `EMODF`/`D`/`G`, and signed `MULL`/`DIVL`/`EMUL`/`EDIV`.

## 4. Verification Results

### 4.1 Lint (`run_lint.sh`)
- `verilator --lint-only -Wall --top-module dec_78132` across all 5 source files: exit `0`, **0 warnings**.

### 4.2 Differential Simulation vs SIMH `/usr/bin/vax` (`run_sim.sh`)
- Harness: `tb/tb_dec_78132.sv` + `tb/simh_fpu_oracle.py`.
- Total vectors: **429** (`design/dec_vax/microvax_78132/work/fpu_resp.hex`), **429/429 exact matches** on `res_lo`, `res_hi`, `cc_nzvc`, and `trap_code`, **0 mismatches**.
- Coverage:
  - Directed `F`/`D`/`G` `ADD`, `SUB`, `MUL`, `DIV`, `CMP`, `TST`, `MOV`, `MNEG`
  - VAX round-half-away-from-zero tie cases
  - `CVT*` / `CVTR*` across integer and float formats, including overflow truncation (`exp = 33, 36, 51, 56`)
  - `EMODF`/`EMODD`/`EMODG` (confirmed `EMODG` 11-bit `mulrx` resides in `op_c[15:5]`)
  - `MULL`, `DIVL`, `EMUL`, `EDIV` (including `EDIV` non-div0 overflow semantics)
  - Floating overflow (`FTRAP_FOVF`), underflow (`FTRAP_FUVF` with `FU=1` clearing `Z`), div-by-zero (`FTRAP_FDIVZ`), reserved operand (`FTRAP_RESOP`), and dirty-zero canonicalization
  - 300 randomized differential vectors

### 4.3 Formal Verification (`run_formal.sh` / `formal/dec_78132.sby`)

| Task | Mode / Depth | Engine | Result | Time (wall / proc) | Notes |
| --- | --- | --- | --- | --- | --- |
| `dec_78132_prove_cvt` | `bmc` depth `1` | `smtbmc yices` | `PASS` | `2s` / `1s` | `-DFORMAL_CVT` |
| `dec_78132_prove_addsub` | `bmc` depth `1` | `smtbmc yices` | `PASS` | `200s` / `219s` | `-DFORMAL_ADDSUB`, F-float commutativity |
| `dec_78132_bmc_top` | `bmc` depth `4` | `smtbmc z3` | `PASS` | `14s` / `25s` | `-DFORMAL_TOP` |
| `dec_78132_cover_top` | `cover` depth `6` | `smtbmc z3` | `PASS` | `7s` / `14s` | **6 / 6** covers reached at step 3 (`trace0`–`trace5`) |

### 4.4 Synthesis (`run_synth.sh`)
Command: `yosys -p "read_slang --top dec_78132 <sources>; hierarchy -check -top dec_78132; synth -flatten -top dec_78132; check -assert; stat"`
- Status: **0 problems** (`check -assert` clean), `20.47s`, `169.80 MB` peak RAM.
- Ports: `16` ports (`279` port bits).
- Wires: `19,665` (`25,926` wire bits).
- Total cells: **`22,299`** (`1,046 $_ANDNOT_`, `5,406 $_AND_`, `4,104 $_MUX_`, `6,116 $_NAND_`, `522 $_NOR_`, `503 $_NOT_`, `715 $_ORNOT_`, `1,518 $_OR_`, `798 $_XNOR_`, `599 $_XOR_`).
- Sequential flip-flops: **`972`** (`2 $_DFF_P_`, `960 $_SDFFE_PN0P_`, `6 $_SDFFE_PP0P_`, `3 $_SDFF_PN0_`, `1 $_SDFF_PP0_`).

## 5. Key Bugs Found and Fixed via SIMH Oracle

- `EMODG` `mulrx` 11-bit extension bits are MSB-aligned in `op_c[15:5]` (not `[10:0]`), confirmed against SIMH `/usr/bin/vax` and updated in `src/dec_78132.sv` and `spec/spec.md`.
- `FOVF` and `FUVF` (when `FU=1`) clear `Z=0` (`cc = 0000`) on SIMH arithmetic fault frames.
- `CVT{F,D,G}{B,W,L}` overflow writes low truncated bits for `1 <= exp <= 87`.
- `EDIV` non-div0 overflow writes `{32'd0, op_b[31:0]}` to quotient, `0` to remainder, and sets `{op_b[31], op_b[31:0]==0, 1, 0}`.
- Switched Yosys/SBY frontend to `read_slang` and removed `return` statements from `dec_78132_pkg.sv` functions for Yosys compatibility.

## 6. Assumption Ledger Status & Limitations

| ID | Status | Notes |
| --- | --- | --- |
| `A-FPU-1` | Active (documented) | Synchronous valid/ready coprocessor interface abstracts the physical 4-phase 40 MHz DAL pins. |
| `A-FPU-2` | Verified functionally | Multi-cycle shift-add / restoring-div latencies differ from physical ZMOS microcycles; outputs match SIMH bit-for-bit. |
| `A-FPU-3` | Verified vs SIMH | `CVT*` integer overflow truncated low bits and `V=1` match SIMH for `1 <= exp <= 87`. |
| `A-FPU-4` | Tested in `dec_78032` | `POLYF`/`POLYD`/`POLYG` Horner sequencing runs in host CPU `dec_78032` using `dec_78132` primitives (see `microvax_78032/report/final_report.md`). |
| `A-FPU-5` | Verified vs SIMH | Dirty zero (`E=0, S=0, frac!=0`) treated as `0.0` input and canonicalized to `0`. |

Limitations:
- Does not model original 4-phase 40 MHz clock pins, electrical timing, or exact microcycle counts.
- `dec_78132_prove_addsub` checks F-float commutativity at depth 1 (not full D/G equivalence against an independent SMT real-arithmetic model).
- `dec_78132_bmc_top` checks bounded depth 4; multi-cycle mul/div completion is covered by simulation (`429/429` SIMH vectors).
