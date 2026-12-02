# Implementation Plan — AMD Am29005

1. Parameterize `amd_am29000` (`HAS_MMU`, `HAS_BTC`, `CFG_PRL_VAL`) with defaults preserving exact Am29000 behavior.
2. Create `src/amd_am29005.sv` instantiating `amd_am29000 #(.HAS_MMU(1'b0), .HAS_BTC(1'b0), .CFG_PRL_VAL(8'h00))` so Yosys/SBY/Verilator omit the MMU and BTC sub-blocks completely.
3. Add Am29005-specific formal invariants (`mpgm_o == 2'b00`, `branch_btc_hit == 0`, `if_need_itlb == 0`, `exec_need_dtlb == 0`).
4. Verify with Verilator lint, SBY (`bmc`/`prove`/`cover`), 4-stage C++ differential + hardware + no-MMU/no-BTC + real 29K software (G11 boot ROM + compiled kernels) simulation, and Yosys generic synthesis (`check -assert`).
