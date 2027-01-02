# Implementation Plan — microSPARC (`sun_sparc/tms390s10`)

1. `src/tms390s10_defs.svh` & `src/tms390s10_pkg.sv`: SPARC V8 + Tsunami SRMMU constants, `eval_icc`, `srmmu_check_perm`.
2. `src/tms390s10_regfile.sv`: 3R1W parameterized `NWINDOWS=7` (120-reg) windowed register file, no async reset on memory array so Yosys infers `$mem_v2`.
3. `src/tms390s10_alu.sv`: Combinational 32-bit SPARC V8 integer ALU.
4. `src/tms390s10_muldiv.sv`: Iterative 32-cycle signed/unsigned multiplier and 64÷32 restoring divider with exact SPARC V8 overflow clamping.
5. `src/tms390s10_core.sv`: Multi-cycle FSM integrating IU, iterative mul/div, single-write-port regfile control, Tsunami SRMMU hardware 3-level page-table walker, `ASI 0x03`/`0x04`/`0x20`/`0x36`/`0x37`, traps, and `irl[3:0]` interrupts.
6. Formal harnesses in `formal/` (`alu`, `regfile`, `srmmu_perm`, `muldiv`) driven by `scripts/run_formal.sh`.
7. Independent Python oracle (`tb/sparc_v8_oracle.py`), Verilator testbench (`tb/tb_tms390s10.sv`), differential suite (`tb/run_diff.py`), and freestanding SPARC V8 C workload (`tb/sw/`).
8. Verification scripts (`run_sim.sh`, `run_formal.sh`, `run_synth.sh`, `run_all.sh`) and `report/final_report.md`.
