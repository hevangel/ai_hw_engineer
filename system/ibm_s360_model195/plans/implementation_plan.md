# Implementation Plan — IBM System/360 Model 195

1. Instantiate the shared `ibm_s360_sys_chassis` configured for Model 195 (`MEM_WORDS=32768`, `MEM_SIZE_BYTES=24'h02_0000`, `DEV_EN_MASK=9'b1_1111_1111`, `ENABLE_CACHE=1`).
2. Use real 24-bit storage addressing.
3. Integrate `ibm_s360_tomasulo_fp` for authentic Tomasulo out-of-order floating-point execution.
4. Verify with Verilator `-Wall` lint, self-checking system simulation (`tb_ibm_s360_model195.sv`), and Yosys latch-free synthesis.
