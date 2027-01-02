# Implementation Plan — Fujitsu MB86900 (`sun_sparc/mb86900`)

## Modules

1. `src/mb86900_pkg.sv` — SPARC V7 opcodes, `op2`/`op3` constants, condition codes, trap types, ASI constants, PSR bit-field helpers.
2. `src/mb86900_alu.sv` — Combinational 32-bit SPARC V7 ALU (`ADD/SUB/AND/OR/XOR/XNOR/ANDN/ORN` with carry/cc, `SLL/SRL/SRA`, `TADDcc/TSUBcc` tagged overflow, `MULSCC` step) and `icc` condition evaluator.
3. `src/mb86900_core.sv` — Top-level synthesizable MB86900 Integer Unit FSM (`S_FETCH`, `S_EXEC`, `S_MEM_RD`, `S_MEM_WR`, `S_MEM2_RD`, `S_MEM2_WR`, `S_TRAP_WAIT`, `S_ERROR`), `NWINDOWS=7` (120-register) windowed register file, `PSR`/`WIM`/`TBR`/`Y`/`PC`/`nPC`, delay-slot & annul control, trap entry, external interrupts (`irl[3:0]`), and synchronous big-endian transaction bus.

## Independent Reference Oracle

- `tb/sparc_v7_oracle.py` — Standalone Python SPARC V7 ISA reference simulator derived directly from *The SPARC Architecture Manual* (V7/V8), independent of the SystemVerilog RTL.

## Verification

1. **Verilator lint**: `verilator --lint-only -Wall -Wno-UNUSEDSIGNAL -Wno-UNUSEDPARAM` (or zero-warning clean where possible).
2. **Directed + lockstep simulation** (`tb/tb_mb86900.sv` + `tb/run_diff.py`):
   - All integer ALU, shifts, tagged add/sub (`TADDcc`/`TSUBcc`/`TADDccTV`), `MULSCC` full 32×32 software multiply loop (authentic SPARC V7 routine!).
   - Register window `SAVE`/`RESTORE` across all 7 windows including `window_overflow` and `window_underflow` trap handlers + `RETT`.
   - `CALL`, `JMPL`, `Bicc` (all 16 conditions, taken/not-taken, annulled/non-annulled delay slots).
   - Loads/stores (`LD`/`LDUB`/`LDSB`/`LDUH`/`LDSH`/`LDD`, `ST`/`STB`/`STH`/`STD`, `SWAP`, `LDSTUB`, `LDA`/`STA` alternate ASI).
   - Traps: `Ticc`, alignment fault, illegal instruction (`UNIMP`, odd `LDD`, bad `WRPSR.CWP`), privileged instruction, `fp_disabled`, `cp_disabled`, external `irl[3:0]` interrupt, `error_mode` on trap with `ET=0`.
   - Cycle-independent architectural trace comparison against `tb/sparc_v7_oracle.py` (checking every retired PC, instruction, `rd` write, `icc`, `Y`, `PSR`, `WIM`, `TBR`, memory write, and final halted/sentinel PC).
3. **Synthesis**: Yosys check (`read_verilog -sv; hierarchy -check -top mb86900_core; proc; opt; stat`) confirming clean synthesizable RTL with no latches or errors.
