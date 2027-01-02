# Motorola MC68060 Implementation Plan

1. Branch `design/motorola-68060` in isolated worktree `worktree/motorola-68060` from `origin/main`.
2. Copy `motorola_68040.sv` as the baseline and rename module to `motorola_68060`.
3. Add MC68060 architectural registers: `pcr` (`32'h0430_0100` reset, read-only `[31:8]`, writable `[7:0] & 8'h83`), `buscr`, `plpa_cnt`, and `lpstop_q`.
4. Add `S_LPSTOP_EXT` and `S_LPSTOP_IMM` FSM states to decode and execute `LPSTOP #imm16` with privilege check, extension-word check, and `M`-bit clearing.
5. Update `4'hf` Line-F decode for `PLPAR`/`PLPAW` and `LPSTOP`.
6. Update `S_MOVEC_EXT` to add `BUSCR` (`0x008`) and `PCR` (`0x808`) and remove `MSP` (`0x803`), `ISP` (`0x804`), and `MMUSR` (`0x805`).
7. Write self-checking Verilator C++ testbench `tb/tb_m68060.cpp` (10 directed tests) and `scripts/run_all.sh`.
8. Run Verilator lint, testbench simulation, and Yosys hierarchy/check.
9. Document results in `README.md`, `report/final_report.md`, and `design/README.md`; commit, push, and open PR.
