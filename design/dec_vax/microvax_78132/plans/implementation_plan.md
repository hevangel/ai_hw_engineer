# MicroVAX 78132 Implementation Plan

1. **Package (`src/dec_78132_pkg.sv`):** define `F`/`D`/`G` middle-endian unpack/pack helpers, command enum, and trap codes.
2. **Add/Sub Unit (`src/dec_78132_addsub.sv`):** 67-bit fraction align/add/sub/normalize and VAX biased rounding (+0.5 ULP away from zero) with exact overflow/underflow/zero/reserved-operand handling.
3. **Shared Mul/Div Unit (`src/dec_78132_muldiv.sv`):** compact iterative 56×56 multiply and 57-bit restoring divide shared across `F`/`D`/`G` float ops and signed integer `MULL`/`DIVL`/`EMUL`/`EDIV`.
4. **Conversion & EMOD Unit (`src/dec_78132_cvt.sv`):** integer↔float (`B/W/L` ↔ `F/D/G`), `CVTR*L`, float↔float (`FD/DF/FG/GF`), and `EMOD` extension-bit multiply/integerize helper.
5. **Top-Level Coprocessor (`src/dec_78132.sv`):** synchronous valid/ready FSM dispatching ops, generating NZVC flags and trap codes, with inline `ifdef FORMAL` properties.
6. **Verification:** formal (`formal/dec_78132.sby`), Verilator differential suite vs real SIMH `vax` (`tb/simh_fpu_oracle.py`), lint (`verilator --lint-only -Wall`), and Yosys synthesis.
