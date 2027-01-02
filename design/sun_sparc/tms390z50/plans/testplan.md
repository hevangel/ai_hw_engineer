# Test Plan — SuperSPARC (`sun_sparc/tms390z50`)

1. **Verilator Lint & Build**: `verilator --lint-only -Wall -Wno-UNUSEDPARAM -Wno-UNUSEDSIGNAL` with 0 errors and 0 warnings, plus clean build of `tb_tms390z50.sv`.
2. **Independent Oracle Differential Suite (`tb/run_diff.py`, 29 scenarios)**:
   - 24 core SPARC V8 / SRMMU / IRQ / trap / 8-window scenarios (exact step-by-step retire trace, memory writes, exact halt PC or `error_mode`), with `PSR = 0x40xxxxxx`, `MCR = 0x01000800`, and `NWINDOWS = 8` (`trap_bad_wrpsr` writes `CWP = 8`, `windows_overflow` wraps 8 windows).
   - `viking_id_and_regs`: verifies `PSR.impl=4/ver=0`, `MCR=0x01000800`, `CTPR` mask `0xFFFFFFC0`, `CTXR` mask `0x0000FFFF`, `TRCR` mask `0xFFFFFFFF`, `SFSR`/`SFAR` diagnostic RW (`0x1300`/`0x1400`) and clear-on-read (`0x300`), `ASI 0x36`/`0x37` no-ops, `ASI 0x39` reads `0`.
   - `viking_36bit_bypass_and_pte`: verifies `ASI 0x22` bypass write/read at `PA 0x2_0000_0100` and 3-level PTW using high context `CTXR = 0x0042` mapping a 4 KB page via `PPN = 24'h200000` (`PA 0x2_0000_0000`).
   - `viking_boot_mode`: loads instruction stream into `mem_prom` (`0xF_F000_0000`), enables `MCR.BM`, verifies I-fetches come from PROM while data `ST` hits low RAM `0x0_0001_0000`, clears `MCR.BM`, and halts cleanly.
   - `viking_bp_and_action_asis`: verifies `ASI 0x38` 64-bit `STDA`/`LDDA` on 36-bit `bp_val`/`bp_mask`, 32-bit `STA`/`LDA` on `bp_ctl` (mask `0x7F`) and `bp_stat` (mask `0x0F`, clear-on-read), `ASI 0x49`–`0x4B`, and `ASI 0x4C` `VIKING_ACTION_MIX` (mask `0x1FFF`).
   - `clang_sparcv8_c_workload`: freestanding Clang SPARC V8 C workload (`fib(13)`, `muldiv_stress`, IEEE 802.3 CRC-32, insertion sort, halfword/byte test) with 8-window spill/fill handlers in `crt0.S`, verified step-for-step against `sparc_v8_viking_oracle.py` and all 8 output words against native host `gcc -O2 -DHOST_REF`.
3. **Synthesis**: Yosys 0.33 `hierarchy -check -top tms390z50_core; proc; opt; fsm; opt; memory; opt; check -assert; stat` with 0 problems and 0 latches.
4. **Family Test**: `python3 -m unittest scripts/test_design_families.py` must pass.
