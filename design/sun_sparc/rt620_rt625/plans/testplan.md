# Test Plan — Ross hyperSPARC (`sun_sparc/rt620_rt625`)

1. **Verilator Lint & Build**: clean lint (`-Wall -Wno-UNUSEDPARAM -Wno-UNUSEDSIGNAL`) and simulation binary build (`tb_rt620_rt625.sv`).
2. **Differential Simulation (`tb/run_diff.py`, 29 scenarios)**:
   - 24 core SPARC V8 / SRMMU / IRQ / trap / 8-window scenarios (with `PSR = 0x1Fxxxxxx`, `MCR = 0x17000000`, `ICCR.FTD = 1` in `v8_stbar_flush_rdy`).
   - `hypersparc_id_and_regs`: verifies `PSR.impl=1/ver=F`, `MCR=0x17000000`, `CTPR`/`CTXR`/`TRCR`, `SFSR`/`SFAR` diag & COR, `AFSR`/`AFAR` diag (`0x1500`/`0x1600`) & COR (`0x500`), and `ASI 0x31` flash clear.
   - `hypersparc_iccr_flush_trap`: verifies `%iccr` (`%asr31`) resets to `0`, `FLUSH` traps with `TT_UNIMP_FLUSH` (`0x25`) when `FTD == 0`, then setting `FTD = 1` via `WRASR` allows `FLUSH` to retire without trapping.
   - `hypersparc_36bit_bypass_and_pte`: verifies `ASI 0x22` → `0x2_0000_0100` and 3-level PTW in `CTXR = 0x0042` mapping to `PA 0x2_0000_0000`.
   - `hypersparc_boot_mode`: verifies `MCR.BM` (bit 14 = `0x4000`) routes I-fetches to `0xF_F000_0000` while data writes stay in low RAM `0x0_0001_0000`.
   - `clang_sparcv8_c_workload`: 8-window freestanding Clang SPARC V8 C workload (`fib(13) = 233`, mul/div, CRC-32, sort, halfword/byte) checked step-for-step against `sparc_v8_hypersparc_oracle.py` and host `gcc -O2 -DHOST_REF`.
3. **Formal**: 4 harnesses (`alu`, `srmmu_perm`, `regfile` `NWINDOWS=8`, `muldiv`) BMC + cover via `yosys` + `yosys-smtbmc -s z3 --unroll`.
4. **Synthesis**: Yosys 0.33 `check -assert` 0 problems, 0 latches.
