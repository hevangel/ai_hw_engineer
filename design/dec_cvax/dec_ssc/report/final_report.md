# DEC SSC (`DC511` / `DC551`, `78322-GA` / `78332-GA`) — Verification Report

## Scope

- **Design:** [`design/dec_cvax/dec_ssc/src/dec_ssc_pkg.sv`](../src/dec_ssc_pkg.sv), [`design/dec_cvax/dec_ssc/src/dec_ssc.sv`](../src/dec_ssc.sv)
- **Issue:** `#667` (parent family `#643`)
- **Command:** `./design/dec_cvax/dec_ssc/scripts/run_all.sh`
- **Status:** All required automated gates passed (lint, formal BMC/cover, SIMH KA655 differential + directed simulation, Yosys synthesis with full 256×32 NVRAM).

## Gate Results

| Gate | Tool / Engine | Command / Mode | Result |
|---|---|---|---|
| Lint | Verilator 5.054 | `--lint-only -Wall --top-module dec_ssc` | **PASS** — 0 warnings, 0 errors (`0.031 s`, `25.875 MB`) |
| Formal BMC | SymbiYosys + `read_slang` (`yices`) | `dec_ssc_bmc` (depth 8, `NVRAM_WORDS=8`) | **PASS** (`1 s`, `rc=0`) |
| Formal cover | SymbiYosys + `read_slang` (`z3`) | `dec_ssc_cover` (depth 10, `NVRAM_WORDS=8`) | **PASS** — 10/10 cover statements reached (steps 3, 4×5, 5×2, 7, 8; `1 s`, `rc=0`) |
| Simulation | Verilator 5.054 + host SIMH `/usr/bin/vax` V3.8-1 (KA655) | [`simh_ssc_oracle.py`](../tb/simh_ssc_oracle.py) + `tb_dec_ssc` | **PASS** — `41/41 SIMH KA655 checks matched, 0 mismatches (+ directed RTL passed)` |
| Synthesis | Yosys 0.71 (`read_slang`) | `synth -flatten -top dec_ssc; check -assert; stat` | **PASS** — 0 errors, 0 warnings, 0 problems (`7.47 s`, `109.19 MB` peak) |

## Synthesis Statistics (Full `NVRAM_WORDS=256`)

- **Total cells:** 24,523
- **Flip-flops:** 8,583 (`8,192 $_SDFFCE_PN0P_`, `316 $_SDFFE_PN0P_`, `4 $_SDFFE_PN1P_`, `71 $_SDFF_PN0_`)
- **Combinational cells:** 15,940 (`282 $_ANDNOT_`, `2,688 $_AND_`, `6,436 $_MUX_`, `2,628 $_NAND_`, `669 $_NOR_`, `110 $_NOT_`, `1,267 $_ORNOT_`, `1,663 $_OR_`, `89 $_XNOR_`, `108 $_XOR_`)
- **Wires / wire bits:** 15,721 / 25,101 (35 ports, 257 port bits)

## Notes & Known Limitations

- Differential verification against host SIMH KA655 caught and fixed a 1 KB-alignment bug in `SSCBR` decode (mask `32'h3FFF_FC00` makes bit 10 writable); `dec_ssc.sv` now decodes `reg_half` (`+0x000..+0x3FF`) and `nvr_half` (`+0x400..+0x7FF`) independently with no wraparound at `32'h3FFF_FC00`, verified in formal and directed simulation (`SSCBR=0x2014_0400`).
- NVRAM resets to 0 on synchronous `rst_n` to match SIMH's unattached battery-backed NVR state; real hardware preserves NVRAM via an external lithium battery (documented in `spec/spec.md`).
- Console serial UART is abstracted to a synchronous byte-stream valid/ready handshake rather than asynchronous RS-232 framing; `DC511` vs `DC551` analog/timing differences and boot-ROM chip-select wait-state profiles are outside scope.
