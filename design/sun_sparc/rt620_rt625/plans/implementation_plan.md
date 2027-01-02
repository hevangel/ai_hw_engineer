# Implementation Plan — Ross hyperSPARC (`sun_sparc/rt620_rt625`)

1. **Header & Package (`src/rt620_rt625_defs.svh`, `src/rt620_rt625_pkg.sv`)**: SPARC V8 opcodes, traps (incl. `TT_UNIMP_FLUSH = 8'h25`, `TT_DIV_ZERO = 8'h2A`), hyperSPARC IDs/masks (`PSR.impl=1`, `PSR.ver=0xF`, `MCR[31:24]=0x17`, `CTPR=0xFFFFFFC0`, `CTXR=0x0000FFFF`), `MCR` bit positions, `ASI 0x31`, `eval_icc`, and `srmmu_check_perm`.
2. **Windowed Register File (`src/rt620_rt625_regfile.sv`)**: 3R1W parameterized `NWINDOWS = 8` (136 regs padded to `DEPTH = 256`, no async reset on `mem[]`).
3. **ALU (`src/rt620_rt625_alu.sv`) & Iterative Mul/Div (`src/rt620_rt625_muldiv.sv`)**: SPARC V8 ALU + 32-cycle multiply / 64-cycle 64÷32 restoring divide.
4. **Core + RT625 CMTU SRMMU (`src/rt620_rt625_core.sv`)**: SPARC V8 IU + `%iccr` (`%asr31`) with `FTD`-gated `FLUSH` (`tt = 0x25`) + 36-bit `bus_addr[35:0]` + RT625/RT626 SRMMU (`MCR.BM` bit 14, `MCR.MID`, `AFSR`/`AFAR` clear-on-read + diag, `ASI 0x03/0x04/0x20..0x2F/0x31`).
5. **Verification (`tb/`, `formal/`, `scripts/`)**: independent Python oracle, 3-region 36-bit Verilator testbench, 8-window Clang SPARC V8 C workload vs host GCC, 29-scenario differential suite, 4 formal harnesses (BMC + cover with `flatten; async2sync; opt -fast; dffunmap` and `--unroll`), and Yosys 0.33 synthesis check.
