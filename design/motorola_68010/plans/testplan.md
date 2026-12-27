# Test Plan — Motorola MC68010

Directed self-checking Verilator C++ testbench (`tb/tb_m68010.cpp`):

1. `MOVEC` write/read `VBR`, `SFC`, `DFC`, `USP` in supervisor mode.
2. `MOVEC` in user mode → Privilege Violation (vector 8) through `VBR`.
3. `MOVEC` with invalid control register code → Illegal Instruction (vector 4) through `VBR`.
4. `MOVE from SR` in user mode → Privilege Violation (vector 8) through `VBR`.
5. `MOVE from SR` in supervisor mode → writes full `SR`.
6. `MOVE from CCR` in user mode → succeeds, writes `{8'h00, 3'b000, XNZVC}`.
7. `RTD #d16` (positive and negative displacement) → pops `PC` and adjusts `A7`.
8. `BKPT #0..7` → Illegal Instruction (vector 4) through `VBR`.
9. `MOVES.B/W/L` read and write → checks `fc_o` equals `SFC` on read and `DFC` on write; privilege trap in user mode.
10. Format `$0` exception stack frame + `RTE` round-trip (`TRAP #3` → handler checks `VBR`-relocated entry, Format/Vector word `0x008c`, `PC`, `SR` → `RTE` restores `SR`, `PC`, `SSP`).
11. `RTE` with invalid format nibble (`0x8000`) → Format Error (vector 14) through `VBR`.
12. Core ISA sanity: `MOVEQ`, `ADD.l`, `SUB.l`, `MULU`, iterative `DIVU`/`DIVS`.
