# Implementation Plan — Motorola MC68020

1. Copy `motorola_68010.sv` to `src/motorola_68020.sv` and rename module to `motorola_68020`.
2. Widen `bus_addr` to 32 bits (`[31:0]`), add `FM = 12`, `SR_MASK = 16'hf71f`, and registers `msp`, `cacr`, `caar`.
3. Update `get_a`/`set_a` to select `msp` when `SR.S && SR.M`, `ssp` (`ISP`) when `SR.S && !SR.M`, and `usp` when `!SR.S`.
4. Extend `MOVEC` for `CACR` (`0x002`), `CAAR` (`0x802`), `MSP` (`0x803`), `ISP` (`0x804`).
5. Apply `ext1[10:9]` index scale factor in `S_EA_IDX`.
6. Add `Bcc.L`/`BRA.L`/`BSR.L` (32-bit displacement when `ir[7:0] == 8'hff`).
7. Add `EXTB.L Dn` (`0100_1001_1100_0nnn`) and `LINK.L An, #d32` (`0100_1000_0000_1nnn`).
8. Add 32-bit `MULU.L`/`MULS.L` (`4c00..4c3f`) and `DIVU.L`/`DIVS.L` (`4c40..4c7f`).
9. Write self-checking Verilator C++ testbench (`tb/tb_m68020.cpp`), verify lint, simulation, and Yosys hierarchy check.
