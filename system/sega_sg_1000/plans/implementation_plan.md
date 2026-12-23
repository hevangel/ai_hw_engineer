# Implementation plan: sega_sg_1000

1. Add a clock enable and an instruction-timed wrapper to the existing Z80.
2. New chip designs for the TMS9918A and SN76489AN.
3. Board top (`src/sega_sg_1000.sv`) and memories (`src/sg_memory.sv`).
4. Persistent Verilator simulator and `sim_host` panel.
5. MAME-based regression, board testbench, backend test, synthesis.

No system-level formal plan: the chips carry the formal properties and the
board is decode logic covered by `tb/tb_top.sv`.
