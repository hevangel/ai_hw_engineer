# Implementation Plan — IBM System/360 Model 22

1. Instantiate the shared `ibm_s360_sys_chassis` configured for Model 22 (`MEM_WORDS=8192`, `MEM_SIZE_BYTES=24'h00_8000`, `DEV_EN_MASK=9'b0_0001_1111`, `ENABLE_CACHE=0`).
2. Use real 24-bit storage addressing.
3. Use the shared `ibm_s360_fpu` inside `ibm_s360_cpu`.
4. Verify with Verilator `-Wall` lint, self-checking system simulation (`tb_ibm_s360_model22.sv`), and Yosys latch-free synthesis.
