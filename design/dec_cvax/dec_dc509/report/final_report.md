# DEC CVAX Clock (`DC509` / `78135-GA`) — Verification Report

## Scope

- **Design:** [`design/dec_cvax/dec_dc509/src/dec_dc509.sv`](../src/dec_dc509.sv)
- **Issue:** `#666` (parent family `#643`)
- **Command:** `./design/dec_cvax/dec_dc509/scripts/run_all.sh`
- **Status:** All required automated gates passed (lint, formal, simulation vs. independent Python cycle-exact oracle, Yosys synthesis).

## Gate Results

| Gate | Tool / Engine | Command / Mode | Result |
|---|---|---|---|
| Lint | Verilator 5.054 | `--lint-only -Wall --top-module dec_dc509` | **PASS** — 0 warnings, 0 errors (`0.024 s`, `24.539 MB`) |
| Formal prove | SymbiYosys + `read_slang` (`yices`) | `dec_dc509_prove` (k-induction, depth 8) | **PASS** — basecase + induction (`0 s`, `rc=0`) |
| Formal cover | SymbiYosys + `read_slang` (`z3`) | `dec_dc509_cover` (depth 28) | **PASS** — 6/6 cover statements reached (steps 3, 5, 6, 6, 18, 19; `1 s`, `rc=0`) |
| Simulation | Verilator 5.054 + [`dc509_oracle.py`](../tb/dc509_oracle.py) | Directed + fuzz (`tb_dec_dc509`) | **PASS** — `1182/1182 exact cycles, 0 mismatches, reset_releases=29` |
| Synthesis | Yosys 0.71 (`read_slang`) | `synth -flatten -top dec_dc509; check -assert; stat` | **PASS** — 0 errors, 0 warnings, 0 problems (`0.29 s`, `33.48 MB` peak) |

## Synthesis Statistics

- **Total cells:** 42
- **Flip-flops:** 14 (`2 $_SDFFE_PN0P_`, `2 $_SDFFE_PN1P_`, `3 $_SDFFE_PP0P_`, `1 $_SDFFE_PP1P_`, `2 $_SDFF_PN0_`, `4 $_SDFF_PN1_`)
- **Combinational cells:** 28 (`2 $_ANDNOT_`, `8 $_AND_`, `1 $_NAND_`, `2 $_NOR_`, `7 $_NOT_`, `2 $_ORNOT_`, `3 $_OR_`, `2 $_XNOR_`, `1 $_XOR_`)
- **Wires / wire bits:** 46 / 59 (19 ports, 23 port bits)

## Known Limitations

- Models the synchronous 4-phase digital clock divider, reset stretch/synchronization, and `err`/`rdy` synchronizers rather than analog crystal oscillator startup, PLL/RC electrical skew, or package pad delays.
- `dec_dc509` has no software-visible CSRs, so simulation uses a cycle-exact Python reference model (`tb/dc509_oracle.py`) rather than SIMH `/usr/bin/vax`.
