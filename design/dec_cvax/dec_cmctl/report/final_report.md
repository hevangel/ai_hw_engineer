# DEC CMCTL (`DC357` / `DC557`, `78588-GA`) — Verification Report

## Scope

- **Design:** [`design/dec_cvax/dec_cmctl/src/dec_cmctl_pkg.sv`](../src/dec_cmctl_pkg.sv), [`design/dec_cvax/dec_cmctl/src/dec_cmctl_ecc.sv`](../src/dec_cmctl_ecc.sv), [`design/dec_cvax/dec_cmctl/src/dec_cmctl.sv`](../src/dec_cmctl.sv)
- **Issue:** `#669` (parent family `#643`)
- **Commands:** `./design/dec_cvax/dec_cmctl/scripts/run_lint.sh`, `run_formal.sh`, `run_sim.sh`, `run_synth.sh` (`run_all.sh`)
- **Status:** All required automated gates passed (lint, formal exhaustive ECC prove + controller BMC/cover, SIMH `16m`/`64m` differential + Python Hamming(39,32) ECC oracle + stress checks, Yosys synthesis).

## Gate Results

| Gate | Tool / Engine | Command / Mode | Result |
|---|---|---|---|
| Lint | Verilator 5.054 | `--lint-only -Wall --top-module dec_cmctl` | **PASS** — 0 warnings, 0 errors (`0.052 s`, `27.648 MB`) |
| Formal ECC prove | SymbiYosys + `read_slang` (`yices`) | `dec_cmctl_ecc_prove` (depth 1, exhaustive 0/1/2-bit flips) | **PASS** (`4 s`, `rc=0`) |
| Formal ECC cover | SymbiYosys + `read_slang` (`yices`) | `dec_cmctl_ecc_cover` (depth 1) | **PASS** — 4/4 cover statements reached (`1 s`, `rc=0`) |
| Formal BMC | SymbiYosys + `read_slang` (`yices`) | `dec_cmctl_cmctl_bmc` (depth 6, `NUM_BANKS=4`) | **PASS** (`2 s`, `rc=0`) |
| Formal cover | SymbiYosys + `read_slang` (`z3`) | `dec_cmctl_cmctl_cover` (depth 8, `NUM_BANKS=4`) | **PASS** — 6/6 cover statements reached (steps 2, 3, 4, 4, 4, 5; `15 s`, `rc=0`) |
| Simulation | Verilator 5.054 + host SIMH `/usr/bin/vax` V3.8-1 (KA655) + Python ECC oracle | [`simh_cmctl_oracle.py`](../tb/simh_cmctl_oracle.py) + `tb_dec_cmctl` | **PASS** — `56/56 SIMH(16m/64m)+ECC oracle checks matched, 0 mismatches (+ 3900 SBE + 500 DBE + RMW + diag + NXM passed)` |
| Synthesis | Yosys 0.71 (`read_slang`) | `synth -flatten -top dec_cmctl; check -assert; stat` | **PASS** — 0 errors, 0 warnings, 0 problems (`1.69 s`, `39.64 MB` peak) |

## Synthesis Statistics

- **Total cells:** 1,342
- **Flip-flops:** 211 (`16 $_DFFE_PP_`, `160 $_SDFFCE_PN0P_`, `32 $_SDFFE_PN0P_`, `3 $_SDFF_PN0_`)
- **Combinational cells:** 1,131 (`68 $_ANDNOT_`, `323 $_AND_`, `180 $_MUX_`, `88 $_NAND_`, `35 $_NOR_`, `34 $_NOT_`, `72 $_ORNOT_`, `89 $_OR_`, `191 $_XNOR_`, `51 $_XOR_`)
- **Wires / wire bits:** 1,060 / 1,949 (28 ports, 325 port bits)

## Notes & Known Limitations

- Differential probing against host SIMH KA655 caught that `64m` populates all 16 × 4 MB banks (`CMCNF0..15` return `0x17`, `NUM_BANKS=16`); `tb_dec_cmctl.sv` and `spec/spec.md` were updated accordingly (`4` = 16 MB, `8` = 32 MB, `16` = 64 MB).
- Uses a standard systematic Hamming(38,32)+overall-parity (39,32) SEC-DED check-bit matrix because SIMH models CMCTL CSRs without physical ECC bit arrays and proprietary DC357/DC557 XOR permutations are not pinned by the emulator (documented in `spec/spec.md`).
- DRAM refresh timers, RAS/CAS analog strobes, and multi-beat CDAL burst packing are abstracted to a synchronous single-cycle 39-bit backing DRAM port.
- 1987 Vol. 1 databook erratum: `DC5003` (`78584-GA` DYRC) was misprinted as `DC357` in that volume.
