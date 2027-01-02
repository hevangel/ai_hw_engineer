# DEC CVAX 78034 (`DC341` / `DC580` CVAX-60) — Final Verification Report

- **Canonical path:** `design/dec_cvax/dec_78034/`
- **GitHub issues:** `#663` (CVAX chip sub-issue), `#643` (CVAX family parent), `#632` / `#629` (historical DEC VAX umbrella/tracking issues)
- **Branch:** `design/dec-cvax-78034-78134`
- **Date:** 2026-12-25
- **Independent oracle:** Host SIMH `/usr/bin/vax` V3.8-1 (KA655 / MicroVAX 3900: CVAX 78034 + CFPA 78134)

## Summary of Implementation

SystemVerilog (IEEE 1800-2017) RTL for the DEC CVAX 78034 CMOS VAX microprocessor (`dec_78034`):
- `src/dec_cvax_pkg.sv` — VAX constants, opcode classes, `IPR_CADR = 37`, `IPR_MSER = 39`, `CVAX_SID = 32'h0A00_0006`.
- `src/dec_78034_decode.sv` — 1-byte and `0xFD` 2-byte decoder; promotes CVAX hardware string instructions `CMPC3` (`0x29`), `CMPC5` (`0x2D`), `LOCC` (`0x3A`), `SKPC` (`0x3B`), `SCANC` (`0x2A`), and `SPANC` (`0x2B`) alongside `MOVC3`/`MOVC5` to native `CLS_STR` (`sub_op 0..7`); traps decimal/packed/CRC/EDITPC/H-float to `SCB 0xC8`.
- `src/dec_78034_ifetch.sv` — **12-byte** instruction prefetch buffer (fetches when `count <= 8`, inline `` `ifdef FORMAL `` inductive invariant `in_flight && !discard_resp -> count <= 8`).
- `src/dec_78034_alu.sv` — Byte/word/long/quad integer, logical, shift, and bitfield ALU with exact VAX signed `ALU_CMP` `N` flag (`$signed(src1) < $signed(src2)`).
- `src/dec_78034_mmu.sv` — 512-byte 2-level `P0`/`P1`/`S0` MMU with **28-entry** fully associative Translation Buffer (`rr_ptr[4:0]` wrapping `27 -> 0`).
- `src/dec_78034_cache.sv` — **1 KB 2-way set-associative physical write-through I/D cache** (parameterized `NUM_SETS = 64` × 2 ways × 8-byte blocks; `CADR` `S2E=7`, `S1E=6`, `ISE=5`, `DSE=4`; bypass on `cpu_lock`, disabled stream, disabled sets, or MMU page-table walks; tag flush on reset or `CADR` `0 -> 1` enable transition; `hit_count`/`miss_count` outputs; `CS_IDLE` read-miss bus-error ack fix).
- `src/dec_78034.sv` — Top-level CPU integrating all submodules plus coupled CFPA `dec_78134`, `CADR` (8-bit RW), `MSER` (32-bit W1C), `MFPR` VAX condition-code update (`N/Z/V`, `C` preserved), and `CLS_STR` `sub_op 0..7` matching SIMH register and NZVC semantics.

## Verification Gates

| Gate | Command | Tool / Version | Result |
|---|---|---|---|
| Lint | `./design/dec_cvax/dec_78034/scripts/run_lint.sh` | Verilator 5.054 (`--lint-only -Wall`) | **PASS** — 0 warnings |
| Formal | `./design/dec_cvax/dec_78034/scripts/run_formal.sh` | SymbiYosys (`read_slang`), yices/z3 | **8/8 PASS** (25/25 covers reached) |
| Simulation (oracle) | `./design/dec_cvax/dec_78034/scripts/run_sim.sh` | Verilator 5.054 vs SIMH `/usr/bin/vax` V3.8-1 (KA655) | **220/220 PASS, 0 failed** |
| Synthesis | `./design/dec_cvax/dec_78034/scripts/run_synth.sh` | Yosys 0.71 (`read_slang`, `synth -flatten`, `check -assert`) | **PASS** — 131,765 cells, 17,727 FFs, 0 problems |

### Formal Tasks (`formal/dec_78034.sby`)

| Task | Mode / Depth | Engine | Runtime | Result |
|---|---|---|---|---|
| `dec_78034_mmu_bmc` | BMC depth 6 (28-entry TB) | `smtbmc yices` | 86 s | **PASS** |
| `dec_78034_mmu_cover` | Cover depth 8 (28-entry TB) | `smtbmc yices` | 119 s | **PASS** (7/7 covers reached) |
| `dec_78034_alu_prove` | BMC depth 1 (comb) | `smtbmc yices` | 24 s | **PASS** |
| `dec_78034_alu_cover` | Cover depth 1 (comb) | `smtbmc yices` | 13 s | **PASS** (7/7 covers reached, incl. signed-overflow `ALU_CMP`) |
| `dec_78034_ifetch_prove` | Prove (k-induction) depth 4 (12B queue) | `smtbmc yices` | 7 s | **PASS** |
| `dec_78034_ifetch_cover` | Cover depth 10 (12B queue) | `smtbmc yices` | 7 s | **PASS** (5/5 covers reached, incl. `avail_bytes == 12` at step 8) |
| `dec_78034_cache_bmc` | BMC depth 6 (`NUM_SETS=4`) | `smtbmc yices` | 21 s | **PASS** |
| `dec_78034_cache_cover` | Cover depth 8 (`NUM_SETS=4`) | `smtbmc z3` | 44 s | **PASS** (6/6 covers reached: miss-fill→read-hit, write-through hit→read-hit, write-miss, lock bypass, disabled bypass, 2-miss/1-hit) |

> Note: `cache_bmc` and `cache_cover` instantiate `dec_78034_cache #(.NUM_SETS(4))` to keep SMT unrolling tractable while verifying the exact same FSM, bypass, write-through, tag-flush, and round-robin replacement logic. Full top-level CPU simulation and Yosys synthesis instantiate the real `NUM_SETS=64` (1 KB) cache.

### Differential Simulation vs SIMH `/usr/bin/vax` V3.8-1 (KA655)

Every differential program verifies the **exact final `HALT` PC** on both SIMH and RTL plus bit-exact equality on `R0..R11`, `AP`, `FP`, `SP`, `PC`, `PSL`, and dumped memory:

- **Suite A (8/8 PASS):** `a_addrmodes`, `a_alu_bw`, `a_quad_shift`, `a_branch_loop`, `a_subr_call_stk`, `a_str_queue`, `a_fpu_fdg`, `a_cvax_strings_iprs` (`CMPC3`/`CMPC5`/`LOCC`/`SKPC`/`SCANC`/`SPANC` edge cases incl. signed `0xFF` vs `0x01`, fill padding, `SID=0x0A00_0006`, `CADR=0xFF`, `MSER` W1C).
- **Suite B (5/5 PASS, cache enabled `CADR=0xF0`, DAL `wait=2`):**
  - `b_c_a_addrmodes` (`hits=35, misses=26`)
  - `b_c_a_str_queue` (`hits=54, misses=26`)
  - `b_c_d_fib_sort` (`hits=4454, misses=66`)
  - `b_c_d_mmu_tb28` (`hits=261, misses=59`)
  - `b_c_wt_flush` (`hits=12, misses=12` — byte/word/long write-through coherence + `CADR 0 -> 1` tag flush)
- **Suite C (200/200 PASS):** Randomized differential fuzz (seed `20261226`) including `CMPC3`/`LOCC`/`SKPC`.
- **Suite D (7/7 PASS):**
  - `d_sieve_cached` (`hits=2580, misses=29`, cache enabled `CADR=0xF0`)
  - `d_fib_sort` (recursive `fib(10)` + array sort via `CALLS`/`RET`)
  - `d_queue_tok` (kernel queue scheduler + string tokenizer using all 6 CVAX string instructions)
  - `d_bitfield_codec` (`INSV`/`EXTV`/`EXTZV`/`FFS`/`FFC`/`CMPZV`)
  - `d_sci_math` (`POLYF`/`POLYD`/`POLYG` + `ACBF`)
  - `d_mmu_tb28` (28-entry TB stress across 16 distinct P0 pages + `P0`/`P1`/`S0`, `PROBER`/`PROBEW`, `TBIS`, `SIRR`, `TNV` rollback, `CHMK`/`REI`, `ACV`)
  - `d_emul_hwirq_rtl` (RTL-only: `ADDP4` and `ADDH2` trapped to `SCB 0xC8` + external HW IRQ to `SCB 0xD0`; `CMPC3` executes natively on CVAX)

### Yosys 0.71 Synthesis Statistics (`dec_78034`, full 64-set 1 KB cache + coupled `dec_78134`)

- **Total cells:** 131,765
- **Flip-flops:** 17,727 (`754 $_DFFE_PP_`, `205 $_DFF_P_`, `13172 $_SDFFCE_PN0P_`, `3508 $_SDFFE_PN0P_`, `16 $_SDFFE_PN1P_`, `44 $_SDFFE_PP0P_`, `17 $_SDFF_PN0_`, `11 $_SDFF_PP0_`)
- **Design checks:** `Found and reported 0 problems.` (`Warnings: 69 unique messages, 138 total`)
- **Runtime / Peak memory:** `234.52s` (`user: 134.70s, system: 2.61s`), `680.64 MB` peak (`Logfile hash: c2ff68d018`)

## Root Causes Found & Fixed During Verification

1. **`MFPR` NZVC flags:** `a_cvax_strings_iprs` caught `PSL: simh=041f0004 rtl=041f0000` on `MFPR #IPR_MSER, R0`. Probing host SIMH confirmed `MFPR` updates `N=val[31]`, `Z=(val==0)`, `V=0`, preserving `C`. Added to `dec_78034.sv`; suite went `219/220 -> 220/220`.
2. **`ifetch_cover` depth:** Three consecutive 4-byte fills into the 12-byte prefetch buffer reach `avail_bytes == 12` at step 8; bumping `ifetch_cover` depth from `8` to `10` allowed all `5/5` covers to pass in 7 s.
3. **`cache_props` bus stability assumption:** `cache_bmc` initially allowed unconstrained `cpu_wr` to flip `0 -> 1` mid-fill on `CS_FILL_W1` ack; adding the synchronous DAL request-stability assumption (`hold request signals stable while cpu_req && !cpu_ack`) and parameterizing `NUM_SETS=4` in the formal wrapper yielded `cache_bmc` PASS (21 s) and `cache_cover` PASS (44 s, 6/6 covers).
4. **`dec_78034_cache` `CS_IDLE` bus error ack:** Added `cpu_ack=1; cpu_err=1;` when `ext_ack && ext_err` arrives on the first beat of a read-miss fill so the CPU cannot hang on a bus error.
5. **Testbench literal width:** `d_mmu_tb28` changed `lit(64)` to `imm(64, 4)` for `IPR_P0LR` (VAX short literal maximum is 63).

## Known Limitations & Scope Notes

- Pin-level CVAX DAL/CDAL multiplexed clock phases, bus retry/error reporting into `MSER` syndrome bits, and external second-level board cache (`CCTL`/MSSC on KA655) are not modeled.
- Decimal/packed, CRC, `EDITPC`, and `H_floating` opcodes are intentionally trapped to `SCB 0xC8` (emulated instruction vector) per MicroVAX/CVAX subset architecture.
- Formal verification checks module-level properties for MMU (28-entry TB), ALU, 12-byte ifetch, and cache (`NUM_SETS=4`); full-CPU instruction semantics are verified by differential simulation against host SIMH `/usr/bin/vax` V3.8-1 (KA655).
- Booting full VMS/NetBSD/Ultrix OS images on a complete KA655 system (`system/`) is outside this chip-level PR's scope.
