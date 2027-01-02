# Final Report — Ross hyperSPARC (RT620 / RT625 CMTU)

- **Family Issue**: [`hevangel/ai_hw_engineer#642`](https://github.com/hevangel/ai_hw_engineer/issues/642)
- **Member Issue**: [`hevangel/ai_hw_engineer#657`](https://github.com/hevangel/ai_hw_engineer/issues/657)
- **Design Path**: `design/sun_sparc/rt620_rt625/`
- **Branch**: `design/sun-sparc-rt620-rt625`
- **Milestone**: M1 architectural RTL (SPARC V8 IU + `%iccr` + RT625/RT626 CMTU 36-bit SRMMU)

## Summary

Implemented the M1 architectural SystemVerilog model of the **Ross hyperSPARC** (`RT620` CPU + `RT625`/`RT626` CMTU SRMMU) in `design/sun_sparc/rt620_rt625/`:

- **SPARC V8 IU (`rt620_rt625_core.sv`, `rt620_rt625_alu.sv`, `rt620_rt625_muldiv.sv`, `rt620_rt625_regfile.sv`)**
  - `PSR.impl = 4'h1` (Cypress/ROSS), `PSR.ver = 4'hF` (`RT620`, parameterized via `PSR_VER`), `NWINDOWS = 8` (136 registers).
  - Iterative 32-cycle `UMUL`/`SMUL` and 64-cycle `UDIV`/`SDIV` with V8 clamping and `TT_DIV_ZERO` (`8'h2A`), plus legacy `MULSCC`.
  - Ross **`%iccr` (`%asr31`)** register with `ICE` (bit 0) and `FTD` (bit 1); `FLUSH` raises `TT_UNIMP_FLUSH` (`8'h25`) when `FTD == 0` and acts as a no-op when `FTD == 1`.
- **RT625/RT626 CMTU 36-bit SRMMU**
  - `MCR[31:24] = 8'h17`, 36-bit physical bus `bus_addr[35:0]`, 65,536 contexts (`CTXR[15:0]`), 3-level page-table walk (16 MB / 256 KB / 4 KB), Table H-6 permission checks, `R`/`M` writeback, `SFSR` clear-on-read + `OW`, `MCR.NF`.
  - `MCR.BM` (bit 14, `0x4000`) Boot Mode routes I-fetch to `0xF_F000_0000 | pc[27:0]` while data accesses remain in low physical RAM.
  - `MCR.MID` (`[18:15]`, parameterized via `MBUS_MID`).
  - `AFSR` (`0x500`, clear-on-read) and `AFAR` (`0x600`) with diagnostic RW aliases at `0x1500` / `0x1600`.
  - `ASI 0x03` (flush/probe), `ASI 0x04` (MMU registers), `ASI 0x08..0x0B` (user/supervisor I/D), `ASI 0x20..0x2F` (36-bit bypass), `ASI 0x31` (`ASI_HICACHECLR` whole I-cache flash clear).

## Verification Results

### 1. Lint & Differential Simulation (`scripts/run_sim.sh`)

- `verilator --lint-only -Wall -Wno-UNUSEDPARAM -Wno-UNUSEDSIGNAL`: **0 errors, 0 warnings**
- `verilator --binary --timing -O2`: **clean build**
- `tb/run_diff.py` vs independent oracle `tb/sparc_v8_hypersparc_oracle.py`: **29/29 PASS (8,547 retired instructions)**
  - Core SPARC V8 / SRMMU / IRQ / trap / 8-window scenarios (24/24 PASS)
  - `hypersparc_id_and_regs` (52 steps PASS) — verifies `PSR = 0x1F000080`, `MCR = 0x17000000`, `CTPR`/`CTXR`/`TRCR`/`SFSR` masks & COR, `AFSR`/`AFAR` diag RW & COR at `0x500`, `ASI 0x31`
  - `hypersparc_iccr_flush_trap` (18 steps PASS) — verifies `%iccr` resets to `0`, `FLUSH` traps `TT_UNIMP_FLUSH` (`0x25`, `TBR = 0x2250`) when `FTD == 0`, handler writes `%iccr = 3`, subsequent `FLUSH` is a no-op
  - `hypersparc_36bit_bypass_and_pte` (28 steps PASS) — verifies 36-bit bypass (`ASI 0x22`) and 3-level high-PA PTE translation at `0x2_0000_0000+` in high context `CTXR = 0x0042`
  - `hypersparc_boot_mode` (8 steps PASS) — verifies `MCR.BM` bit 14 routes I-fetch to `0xF_F000_0000` while data writes target low RAM `0x0_0001_0000`
  - `clang_sparcv8_c_workload` (8,025 steps PASS, halted at exact `0x00000150`) — freestanding Clang `--target=sparc-unknown-elf -mcpu=v8` C workload (`fib(13) = 233`, `muldiv_stress`, IEEE CRC-32 `0xCBF43926`, insertion sort, halfword/byte tests) cross-checked against native host `gcc -O2 -DHOST_REF`

### 2. Formal Verification (`scripts/run_formal.sh`)

Run with Yosys 0.33 + `yosys-smtbmc -s z3 --unroll` (`sby` not installed in VM):

| Harness | Depth | BMC | Cover | Result |
| --- | ---: | --- | --- | --- |
| `rt620_rt625_formal_alu` | 2 | PASS | PASS | PASS |
| `rt620_rt625_formal_srmmu_perm` | 2 | PASS | PASS | PASS |
| `rt620_rt625_formal_regfile` (`NWINDOWS=8`) | 5 | PASS | PASS | PASS |
| `rt620_rt625_formal_muldiv` | 70 | PASS | PASS | PASS |

### 3. Synthesis (`scripts/run_synth.sh`)

Yosys 0.33 (`hierarchy -check -top rt620_rt625_core; proc; opt; fsm; opt; memory; opt; check -assert; stat`):

- **0 problems, 0 latches, 0 memories remaining**
- **Total cells**: `4,351`
  - `rt620_rt625_core`: `2,457`
  - `rt620_rt625_regfile` (`NWINDOWS=8`): `1,642`
  - `rt620_rt625_muldiv`: `129`
  - `rt620_rt625_alu`: `126`

## Reproduction

```sh
cd design/sun_sparc/rt620_rt625
sh tb/sw/build.sh
sh scripts/run_sim.sh
sh scripts/run_formal.sh
sh scripts/run_synth.sh
```

## Known Limitations & Out of Scope (M1)

No claim of silicon or cycle-exact equivalence is made. The following are intentionally out of scope for M1:

- 2-way superscalar pipeline timing and 18/37-cycle hardware mul/div latencies (uses single-issue multi-cycle FSM with 32/64-cycle iterative mul/div)
- FPU (`FSR.ver = 0`; floating-point instructions raise `TT_FP_DISABLED = 8'h04`)
- On-chip 8 KB I-cache array and external `RT627`/`RT628` L2 CDU cache arrays (`ASI 0x03` flush and `ASI 0x31` are architectural no-ops)
- Live asynchronous MBus fault injection into `AFSR`/`AFAR` (register storage, clear-on-read at `0x500`, and diagnostic RW at `0x1500`/`0x1600` are modeled)
- MBus electrical arbitration, SMP cache coherency, and OpenBoot ROM / SPARCstation 10/20 system integration
