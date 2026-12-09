# Implementation Plan — IBM System/360 Model 20

1. Implement `ibm_s360_m20_cpu.sv` in `design/ibm_system360/src/`.
2. Integrate 16 KiB core storage, 2020 panel, and integrated 2560/2203 I/O in `system/ibm_s360_model20/src/ibm_s360_model20.sv`.
3. Verify with Verilator `-Wall`, self-checking system simulation, and Yosys latch-free synthesis.
