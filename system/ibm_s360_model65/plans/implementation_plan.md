# Implementation Plan — IBM System/360 Model 65

1. Instantiate the shared `ibm_s360_sys_chassis` configured for Model 65 (`MEM_WORDS=32768`, `MEM_SIZE_BYTES=24'h02_0000`, `DEV_EN_MASK=9'b1_1111_1111`, `ENABLE_CACHE=0`).
2. Use real 24-bit storage addressing.
3. Use the shared `ibm_s360_fpu` inside `ibm_s360_cpu`.
4. Verify with Verilator `-Wall` lint, self-checking system simulation (`tb_ibm_s360_model65.sv`), and Yosys latch-free synthesis.
