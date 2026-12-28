# Implementation Plan — Motorola MC68010

1. Copy the verified MC68000 RTL core (`design/motorola_68000/src/motorola_68000.sv`) into `src/motorola_68010.sv` and rename module to `motorola_68010`.
2. Add `vbr` (32-bit), `sfc` (3-bit), `dfc` (3-bit) registers and `fc_o` (3-bit) output port.
3. Implement MC68010 instructions:
   - `MOVEC` (`SFC`, `DFC`, `USP`, `VBR`, privilege check, illegal `Rc` trap).
   - `MOVES.B/W/L` (privilege check, `fc_o` driven with `SFC`/`DFC`).
   - `RTD #d16`.
   - `MOVE from CCR` (unprivileged).
   - Make `MOVE from SR` privileged (vector 8 when `SR.S == 0`).
   - `BKPT #0..7` → Illegal Instruction (vector 4).
4. Update exception framing to MC68010 Format `$0` (push Format/Vector word `{4'h0, 2'b00, exc_vec, 2'b00}` below `PC`, then `SR`), look up vectors at `VBR + {vec, 2'b00}`, and update `RTE` to check the format nibble (vector 14 Format Error on nonzero format).
5. Write a self-checking Verilator C++ testbench (`tb/tb_m68010.cpp`) covering every MC68010 feature plus core MC68000 regression checks.
6. Verify with Verilator lint, Verilator simulation, and Yosys hierarchy check.
