# DEC CFPA 78134 (`DC513` / `DC581` CFPA-60) — Final Verification Report

- **Canonical path:** `design/dec_cvax/dec_78134/`
- **GitHub issues:** `#664` (chip sub-issue), `#643` (CVAX family parent)
- **Branch:** `design/dec-cvax-78034-78134`
- **Date:** 2026-12-25
- **Independent oracle:** Host SIMH `/usr/bin/vax` V3.8-1 (KA655 CVAX 78034 + CFPA 78134)

## Summary of Implementation

SystemVerilog (IEEE 1800-2017) RTL for the DEC CFPA 78134 floating-point accelerator (`dec_78134`):
- `src/dec_78134_pkg.sv` — VAX `F_floating`, `D_floating`, and `G_floating` pack/unpack, reserved-operand detection, rounding, and trap codes.
- `src/dec_78134_addsub.sv` — Single-cycle F/D/G add, subtract, compare, and test datapath.
- `src/dec_78134_muldiv.sv` — **High-speed 4-cycle radix-16 (16-bit/cycle) 64×64 multiply** (slice 0 computed on the `start` cycle, 3 remaining cycles) and **32-cycle radix-4 (2-bit/cycle) 128/64 restoring divide**, with inline `` `ifdef FORMAL `` cycle-bound assertions (`count` in `1..3` for mul after launch, `1..32` for div).
- `src/dec_78134_cvt.sv` — Combinational integer ↔ F/D/G and F ↔ D / F ↔ G conversions (truncating and rounded `CVTR*L`).
- `src/dec_78134.sv` — Coprocessor top-level supporting F/D/G `ADD`/`SUB`/`MUL`/`DIV`/`CMP`/`TST`/`MOV`/`MNEG`/`CVT`/`EMOD` and integer `MULL`/`DIVL`/`EMUL`/`EDIV`.

## Verification Gates

| Gate | Command | Tool / Version | Result |
|---|---|---|---|
| Lint | `./design/dec_cvax/dec_78134/scripts/run_lint.sh` | Verilator 5.054 (`--lint-only -Wall`) | **PASS** — 0 warnings |
| Formal | `./design/dec_cvax/dec_78134/scripts/run_formal.sh` | SymbiYosys (`read_slang`), yices/z3 | **4/4 PASS** (details below) |
| Simulation (oracle) | `./design/dec_cvax/dec_78134/scripts/run_sim.sh` | Verilator 5.054 vs SIMH `/usr/bin/vax` V3.8-1 | **429/429 exact matches, 0 mismatches**; `max_mul_cyc=6`, `max_div_cyc=35` |
| Synthesis | `./design/dec_cvax/dec_78134/scripts/run_synth.sh` | Yosys 0.71 (`read_slang`, `synth -flatten`, `check -assert`) | **PASS** — 28,711 cells, 971 FFs, 0 problems |

### Formal Tasks (`formal/dec_78134.sby`)

| Task | Mode / Depth | Engine | Runtime | Result |
|---|---|---|---|---|
| `dec_78134_prove_cvt` | BMC depth 1 (comb) | `smtbmc yices` | 2 s | **PASS** |
| `dec_78134_prove_addsub` | BMC depth 1 (comb) | `smtbmc yices` | 211 s | **PASS** |
| `dec_78134_bmc_top` | BMC depth 6 | `smtbmc z3` | 40 s | **PASS** |
| `dec_78134_cover_top` | Cover depth 10 | `smtbmc z3` | 43 s | **PASS** (all 7 covers reached, including radix-16 completion `$past(!cmd_ready) && resp_valid`) |

### Yosys 0.71 Synthesis Statistics (`dec_78134`)

- **Total cells:** 28,711
- **Flip-flops:** 971 (`2 $_DFF_P_`, `965 $_SDFFE_PN0P_`, `3 $_SDFF_PN0_`, `1 $_SDFF_PP0_`)
- **Combinational breakdown:** `1156 $_ANDNOT_`, `6258 $_AND_`, `4213 $_MUX_`, `9338 $_NAND_`, `471 $_NOR_`, `475 $_NOT_`, `800 $_ORNOT_`, `1627 $_OR_`, `976 $_XNOR_`, `2426 $_XOR_`
- **Design checks:** `Found and reported 0 problems.`
- **Runtime / Peak memory:** `48.62s` (`user: 17.77s, system: 0.71s`), `202.75 MB` peak (`Logfile hash: a829ff8075`)

## Root Cause Found & Fixed During Verification

1. **Radix-16 multiply launch cycle:** The initial `dec_78134_muldiv.sv` loaded operands on cycle 0 and executed 4 cycles after, causing top-level latency to be 7 cycles (1 cycle over `tb_dec_78134.sv`'s `<= 6` check and missing `cover_top` depth 8). Muxing slice 0 onto `op_a`/`op_b` during `start && !busy` reduced the multiplier to 4 total cycles (`max_mul_cyc=6` end-to-end at `dec_78134` pins, and `cover_top` passed all 7 covers).
2. **Testbench hex opcode parsing:** `tb_dec_78134.sv` initially parsed the opcode column of `fpu_vecs.hex` with `%d` instead of `%h`, skipping vectors `91..194` (hex `a..f`). Switching to `%h` yielded `429/429` exact matches with `0` mismatches.

## Known Limitations & Scope Notes

- Implements the architectural CFPA F/D/G floating-point and integer multiply/divide coprocessor interface coupled to `dec_78034`; pin-level CFPA-to-CVAX electrical/multiplexed coprocessor bus timing (`DC513`/`DC581` physical protocol, `FPD` strobe skew, and die-level microsequencer timing) is abstracted into the synchronous `cmd_valid`/`cmd_ready`/`resp_valid` port interface.
- `H_floating` is not part of the CFPA 78134 hardware instruction set (trapped as emulated `SCB 0xC8` by `dec_78034`).
- `dec_78134_prove_addsub` proves `F_floating` combinational properties; `D_floating` and `G_floating` are verified via differential simulation against host SIMH `/usr/bin/vax` V3.8-1 rather than unbounded SMT proofs.
