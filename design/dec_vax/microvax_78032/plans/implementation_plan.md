# MicroVAX 78032 Implementation Plan

1. **Package (`src/dec_vax_pkg.sv`):** PSL bit definitions, IPR addresses, SCB vectors, addressing mode constants, and opcode decode structs.
2. **Decoder (`src/dec_78032_decode.sv`):** combinational table for all 1-byte (`0x00..0xFF`) and 2-byte (`0xFD`) opcodes mapping operand descriptors, data widths, execution class, and MicroVAX emulated-trap classification.
3. **Instruction Fetch Buffer (`src/dec_78032_ifetch.sv`):** 8-byte prefetch queue matching the DC333 I-buffer with virtual-to-physical fetch interface, unaligned pop, and flush.
4. **Integer ALU (`src/dec_78032_alu.sv`):** byte/word/long arithmetic, logical, shift, bit-field, `FFS`/`FFC`, and `INDEX` with exact VAX NZVC rules (borrow `C` on subtract/compare, preserved `C` on logical/move/shift).
5. **MMU + 8-Entry TB (`src/dec_78032_mmu.sv`):** `P0`/`P1`/`S0` 2-level 512-byte page tables, `S1` length violation, K/E/S/U protection check, `M`-bit update, 8-entry TB with `TBIA`/`TBIS`/`TBCHK`, and `PROBER`/`PROBEW`.
6. **Top-Level CPU (`src/dec_78032.sv`):** multi-cycle FSM with full 21-mode specifier evaluation + register rollback, kernel ISA execution, SCB exceptions/interrupts, `dec_78132` coprocessor handshake, and synchronous DAL bus.
7. **Verification:** formal (`formal/dec_78032.sby`), Verilator simulation vs real SIMH `vax` (`tb/simh_oracle.py`, `tb/run_programs.py`), lint (`verilator --lint-only -Wall`), and Yosys synthesis.
