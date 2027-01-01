# DEC CQBIC (`DC527` / `78711-GA`) — Verification Report

## Scope

- **Design:** [`design/dec_cvax/dec_cqbic/src/dec_cqbic_pkg.sv`](../src/dec_cqbic_pkg.sv), [`design/dec_cvax/dec_cqbic/src/dec_cqbic.sv`](../src/dec_cqbic.sv)
- **Issue:** `#671` (parent family `#643`)
- **Command:** `./design/dec_cvax/dec_cqbic/scripts/run_all.sh`
- **Status:** All required automated gates passed (lint, formal, SIMH KA655 differential + directed simulation, Yosys synthesis).

## Gate Results

| Gate | Tool / Engine | Command / Mode | Result |
|---|---|---|---|
| Lint | Verilator 5.054 | `--lint-only -Wall --top-module dec_cqbic` | **PASS** — 0 warnings, 0 errors (`0.037 s`, `25.500 MB`) |
| Formal BMC | SymbiYosys + `read_slang` (`yices`) | `dec_cqbic_bmc` (depth 8) | **PASS** (`1 s`, `rc=0`) |
| Formal cover | SymbiYosys + `read_slang` (`z3`) | `dec_cqbic_cover` (depth 10) | **PASS** — 7/7 cover statements reached (steps 2, 2, 3, 3, 4, 5, 6; `1 s`, `rc=0`) |
| Simulation | Verilator 5.054 + host SIMH `/usr/bin/vax` V3.8-1 (KA655) | [`simh_cqbic_oracle.py`](../tb/simh_cqbic_oracle.py) + `tb_dec_cqbic` | **PASS** — `15/15 SIMH KA655 checks matched, 0 mismatches (+ Q22/DMA/fault/IRQ directed passed)` |
| Synthesis | Yosys 0.71 (`read_slang`) | `synth -flatten -top dec_cqbic; check -assert; stat` | **PASS** — 0 errors, 0 warnings, 0 problems (`0.84 s`, `37.33 MB` peak) |

## Synthesis Statistics

- **Total cells:** 1,297
- **Flip-flops:** 178 (`3 $_DFF_P_`, `141 $_SDFFE_PN0P_`, `34 $_SDFF_PN0_`)
- **Combinational cells:** 1,119 (`90 $_ANDNOT_`, `331 $_AND_`, `274 $_MUX_`, `233 $_NAND_`, `35 $_NOR_`, `14 $_NOT_`, `39 $_ORNOT_`, `103 $_OR_`)
- **Wires / wire bits:** 1,006 / 1,826 (40 ports, 407 port bits)

## Known Limitations

- `QBEAR` captures `{10'd0, qaddr[21:0]}` and `DEAR` captures `{2'd0, phys_addr[29:0]}` as full aligned byte addresses (documented in `spec/spec.md` assumption ledger).
- `DSER` models `QNXM` (bit 7), `QBM` (bit 5), and `DMAM` (bit 4); electrical Q22 strobes, analog power-ok debouncing, and 4-beat burst buffering are abstracted to synchronous request/ack handshakes.
