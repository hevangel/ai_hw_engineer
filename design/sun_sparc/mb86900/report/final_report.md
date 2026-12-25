# Final Report — Fujitsu MB86900 (`sun_sparc/mb86900`)

- **Chip**: Fujitsu MB86900 (first SPARC V7 Integer Unit, 1986 silicon / 1987 Sun-4 launch)
- **Family issue**: [#642](https://github.com/hevangel/ai_hw_engineer/issues/642)
- **Member issue**: [#646](https://github.com/hevangel/ai_hw_engineer/issues/646)

## Implemented Artifacts

- `src/mb86900_defs.svh` — Shared SPARC V7 opcodes, `op2`/`op3`, condition codes, trap types, ASIs, and `eval_icc` (Yosys 0.33 & Verilator 5.020 compatible).
- `src/mb86900_pkg.sv` — SystemVerilog package definitions.
- `src/mb86900_alu.sv` — 32-bit combinational ALU (`ADD`/`SUB`/`AND`/`OR`/`XOR`/`XNOR`/`ANDN`/`ORN` + carry/cc, `SLL`/`SRL`/`SRA`, `TADDcc`/`TSUBcc`/`TADDccTV`/`TSUBccTV`, `MULSCC` step).
- `src/mb86900_core.sv` — Architectural MB86900 Integer Unit (`NWINDOWS=7`, 120 32-bit registers, `PSR.impl=4'h0`, `PSR.ver=4'h0`, `WIM`, `TBR`, `Y`, `PC`/`nPC`, delay-slot & annul handling, synchronous big-endian transaction bus with ASI and lock, traps, external interrupts `irl[3:0]`, sticky `error_mode` on trap with `ET=0`).
- `tb/sparc_v7_oracle.py` — Independent Python SPARC V7 ISA reference oracle derived from *The SPARC Architecture Manual* V7/V8.
- `tb/tb_mb86900.sv` & `tb/run_diff.py` — Differential simulation harness verifying exact step-by-step retire trace, memory writes, sentinel halt PCs, and `error_mode`.

## Verification Results

### Verilator Lint (`Verilator 5.020`)
Command: `sh scripts/run_sim.sh`
- Result: **PASS** (0 errors, 0 warnings with `-Wall -Wno-UNUSEDSIGNAL -Wno-UNUSEDPARAM -Wno-BLKSEQ`).

### Differential Simulation vs. Independent SPARC V7 Oracle (`16 / 16 PASS`)
| Scenario | Retired Steps | Termination | Result |
| --- | ---: | --- | --- |
| `alu_shift_tagged` | 25 | Halt `0x000020a0` | PASS |
| `mulscc_32x32` (`47 × 13 = 611`) | 139 | Halt `0x00000038` | PASS |
| `windows_overflow` (7 windows, `tt=0x05`) | 15 | Halt `0x00002060` | PASS |
| `branches_delay_annul` (`BE`, `BNE,a`, `BA,a`, `CALL`, `JMPL`) | 16 | Halt `0x00000040` | PASS |
| `ldst_asi_atomic` (`LD`/`ST`/byte/half/`LDD`/`STD`/`SWAP`/`LDSTUB`/`STA` ASI `0x2F`) | 22 | Halt `0x00000054` | PASS |
| `traps_ticc` (`TA 3`, `tt=0x83`) | 5 | Halt `0x00002830` | PASS |
| `windows_underflow` (`RESTORE`, `tt=0x06`) | 6 | Halt `0x00002060` | PASS |
| `trap_unimp` (`UNIMP`, `tt=0x02`) | 5 | Halt `0x00002020` | PASS |
| `trap_fp_disabled` (`FBfcc`, `tt=0x04`) | 5 | Halt `0x00002040` | PASS |
| `trap_cp_disabled` (`CBccc`, `tt=0x24`) | 5 | Halt `0x00002240` | PASS |
| `trap_align_ld` (`LD [2]`, `tt=0x07`) | 5 | Halt `0x00002070` | PASS |
| `trap_odd_ldd` (`LDD %g3, [0]`, `tt=0x02`) | 5 | Halt `0x00002020` | PASS |
| `trap_bad_wrpsr` (`CWP=7`, `tt=0x02`) | 5 | Halt `0x00002020` | PASS |
| `trap_priv_user` (user-mode `RDPSR`, `tt=0x03`) | 5 | Halt `0x00002030` | PASS |
| `trap_rett_roundtrip` (`TA 1` → `JMPL %l2` + `RETT %l2+4`) | 8 | Halt `0x00000014` | PASS |
| `error_mode_et0` (`UNIMP` with `ET=0`) | 1 | `error_mode` | PASS |

Total: **16 / 16 scenarios passed (273 retired instructions matched oracle step-for-step).**

### Synthesis & Formal Status
- **Yosys 0.33**: Updated RTL to use `mb86900_defs.svh` and removed `int'()` casts; `mb86900_alu` and `mb86900_core` parse cleanly in Yosys 0.33 native `-sv` frontend. (See note on `regfile` expansion time during `proc`.)
- **SymbiYosys**: Not installed in this environment; no `.sby` formal proofs run yet.
- **No real-software regression yet**: Runs directed/authentic `MULSCC` sequence only; full Sun-4/SPARC V7 boot ROM / GCC-compiled software regression remains follow-up work before final sign-off.
- **No silicon-equivalence claim**: Architectural RTL model does not capture 1.2 µm CMOS gate-array timing, pinout/voltage, or the external MB86910/Weitek FPU.
