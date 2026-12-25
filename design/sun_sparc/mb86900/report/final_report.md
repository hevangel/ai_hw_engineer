# Final Report — Fujitsu MB86900 (`sun_sparc/mb86900`)

- **Chip**: Fujitsu MB86900 (first SPARC V7 Integer Unit, 1986 silicon / 1987 Sun-4 launch)
- **Family issue**: [#642](https://github.com/hevangel/ai_hw_engineer/issues/642)
- **Member issue**: [#646](https://github.com/hevangel/ai_hw_engineer/issues/646)

## Implemented Artifacts

- `src/mb86900_pkg.sv` — SPARC V7 opcodes, `op2`/`op3`, condition codes, trap types, ASIs, `eval_icc`.
- `src/mb86900_alu.sv` — 32-bit combinational ALU (`ADD`/`SUB`/`AND`/`OR`/`XOR`/`XNOR`/`ANDN`/`ORN` + carry/cc, `SLL`/`SRL`/`SRA`, `TADDcc`/`TSUBcc`/`TADDccTV`/`TSUBccTV`, `MULSCC` step).
- `src/mb86900_core.sv` — Architectural MB86900 Integer Unit (`NWINDOWS=7`, 120 32-bit registers, `PSR.impl=4'h0`, `PSR.ver=4'h0`, `WIM`, `TBR`, `Y`, `PC`/`nPC`, delay-slot & annul handling, synchronous big-endian transaction bus with ASI and lock, traps, external interrupts `irl[3:0]`, sticky `error_mode` on trap with `ET=0`).
- `tb/sparc_v7_oracle.py` — Independent Python SPARC V7 ISA reference oracle derived from *The SPARC Architecture Manual* V7/V8.
- `tb/tb_mb86900.sv` & `tb/run_diff.py` — Differential simulation harness verifying exact step-by-step retire trace, memory writes, and sentinel halt PCs.

## Verification Results

### Verilator Lint (`Verilator 5.020`)
Command: `sh scripts/run_sim.sh`
- Result: **PASS** (0 errors, 0 warnings with `-Wall -Wno-UNUSEDSIGNAL -Wno-UNUSEDPARAM -Wno-BLKSEQ`).

### Differential Simulation vs. Independent SPARC V7 Oracle
| Scenario | Retired Steps | Halt PC | Result |
| --- | ---: | --- | --- |
| `alu_shift_tagged` | 25 | `0x000020a0` | PASS |
| `mulscc_32x32` (`47 × 13 = 611`) | 139 | `0x00000038` | PASS |
| `windows_overflow` (7 windows, `tt=0x05`) | 15 | `0x00002060` | PASS |
| `branches_delay_annul` (`BE`, `BNE,a`, `BA,a`, `CALL`, `JMPL`) | 16 | `0x00000040` | PASS |
| `ldst_asi_atomic` (`LD`/`ST`/byte/half/`LDD`/`STD`/`SWAP`/`LDSTUB`/`STA` ASI `0x2F`) | 22 | `0x00000054` | PASS |
| `traps_ticc` (`TA 3`, `tt=0x83`) | 5 | `0x00002830` | PASS |

Total: **6 / 6 scenarios passed (222 retired instructions matched oracle step-for-step).**

### Synthesis & Formal Limitations
- **Yosys 0.33 (Ubuntu apt)**: `scripts/run_synth.sh` stops at `import mb86900_pkg::*;` (`ERROR: syntax error, unexpected TOK_PACKAGESEP`) because Yosys 0.33's native `read_verilog -sv` frontend does not support SystemVerilog package imports without `yosys-slang` or `sv2v`.
- **SymbiYosys**: Not installed in this environment; no `.sby` formal proofs run yet.
- **No real-software regression yet**: Runs directed/authentic `MULSCC` sequence only; full Sun-4/SPARC V7 boot ROM / GCC-compiled software regression and gate-level synthesis remain follow-up work before final sign-off.
- **No silicon-equivalence claim**: Architectural RTL model does not capture 1.2 µm CMOS gate-array timing, pinout/voltage, or the external MB86910/Weitek FPU.
