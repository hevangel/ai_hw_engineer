# Final Report — TI TMS390Z50 (SuperSPARC / Viking) (`sun_sparc/tms390z50`)

- **Chip**: Texas Instruments TMS390Z50 (Sun parts `STP1020NPGA` / `STP1020PGA` / `STP1020APGA`, codename **Viking**, 1992)
- **Family issue**: [#642](https://github.com/hevangel/ai_hw_engineer/issues/642)
- **Member issue**: [#654](https://github.com/hevangel/ai_hw_engineer/issues/654)
- **Branch**: `design/sun-sparc-tms390z50`

## Implemented Artifacts

- **RTL (`src/`)**:
  - `src/tms390z50_defs.svh` — Shared SPARC V8 opcodes, trap types (`TT_DIV_ZERO = 8'h2A`), Viking IDs/masks (`TMS390Z50_IMPL = 4'h4`, `TMS390Z50_VER_DEFAULT = 4'h0`, `TMS390Z50_MMU_IMPLVER = 8'h01`, `VIKING_CTPR_MASK = 32'hFFFF_FFC0`, `VIKING_CTXR_MASK = 32'h0000_FFFF`, `VIKING_SFSR_MASK = VIKING_TRCR_MASK = 32'hFFFF_FFFF`), `MCR` bit positions, Viking ASIs (`0x03`, `0x04`, `0x08`–`0x0B`, `0x20`–`0x2F`, `0x36`, `0x37`, `0x38`, `0x39`, `0x49`–`0x4C`), `eval_icc`, and `srmmu_check_perm`.
  - `src/tms390z50_pkg.sv` — Package wrapper around `tms390z50_defs.svh`.
  - `src/tms390z50_regfile.sv` — Parameterized 3R1W windowed register file (`NWINDOWS = 8`, 136 32-bit regs padded to power-of-2 `DEPTH = 256`, `%g0 == 0` hardwired, no async reset on `mem[]`).
  - `src/tms390z50_alu.sv` — Combinational 32-bit ALU (`ADD`/`SUB`/`ADDX`/`SUBX`/logic + `*cc`, `TADDcc`/`TSUBcc`/`TADDccTV`/`TSUBccTV`, `MULSCC`, shifts).
  - `src/tms390z50_muldiv.sv` — Synthesizable iterative 32-cycle `UMUL`/`SMUL` and 64-cycle 64÷32 restoring `UDIV`/`SDIV` with SPARC V8 saturation/clamping and `div_zero`.
  - `src/tms390z50_core.sv` — Architectural SPARC V8 IU (`NWINDOWS = 8`, `PSR_VER = 4'h0`, `MBUS_MODE = 1'b1`, `BOOT_MODE_RESET = 1'b0`) + full **36-bit** physical bus (`bus_addr[35:0]`) + integrated Viking SRMMU (`MCR[31:24] = 8'h01`, 65,536 contexts, Boot Mode `MCR.BM`, `ASI 0x20`–`0x2F` 36-bit bypass, 3-level walk for 16 MB/256 KB/4 KB pages, `ASI 0x03` flush/probe, Table H-6 permissions, `R`/`M` writeback, `SFSR` `OW` + clear-on-read, diagnostic `0x1300`/`0x1400`, `MCR.NF`) + Viking ASIs (`0x36`/`0x37` cache flash clear, `0x38` BP regs incl. 64-bit `LDDA`/`STDA` via `S_LDD_WB`/`S_INT_STDA` and clear-on-read `bp_stat`, `0x39` DCDR stub, `0x49`–`0x4B` counter BP regs, `0x4C` Breakpoint Action register).
- **Verification (`tb/`)**:
  - `tb/sparc_v8_viking_oracle.py` — Independent Python SPARC V8 + 36-bit Viking SRMMU oracle (`SparcV8VikingOracle`).
  - `tb/tb_tms390z50.sv` — 3-region 36-bit Verilator testbench (`mem_low` 256 KiB @ `0x0_0000_0000`, `mem_hi` 16 KiB @ `0x2_0000_0000`, `mem_prom` 16 KiB @ `0xF_F000_0000`, `bus_err = 1` elsewhere).
  - `tb/run_diff.py` — 29-scenario differential lockstep suite.
  - `tb/sw/` — Freestanding 8-window SPARC V8 C workload (`crt0.S`, `workload.c`, `link_sparc.py`, `build.sh`, committed `workload.hex`, `workload_meta.json`, `workload_expected.json`).
- **Formal (`formal/`)**: 4 harnesses + 4 `.sby` configs (`alu`, `srmmu_perm`, `regfile` `NWINDOWS=8`, `muldiv`).
- **Scripts (`scripts/`)**: `run_sim.sh`, `run_formal.sh`, `run_synth.sh`, `run_all.sh`.

## Verification Results

### 1. Verilator Lint & Build (`Verilator 5.020`)
Command: `sh scripts/run_sim.sh`
- RTL lint (`--lint-only -Wall -Wno-UNUSEDPARAM -Wno-UNUSEDSIGNAL`): **PASS** (0 errors, 0 warnings).
- Testbench build (`--binary --timing -O2 -Wall -Wno-UNUSEDPARAM -Wno-UNUSEDSIGNAL -Wno-TIMESCALEMOD -Wno-BLKSEQ`): **PASS** (0 errors, 0 warnings).

### 2. Differential Simulation vs. Independent Viking Oracle (`29 / 29 PASS`)

| Scenario | Retired Steps | Termination | Result |
| --- | ---: | --- | --- |
| `psr_id_and_v8_alu` | 16 | Halt `0x000020a0` | PASS |
| `v8_umul_smul` | 19 | Halt `0x00000048` | PASS |
| `v8_udiv_sdiv` | 20 | Halt `0x0000004c` | PASS |
| `v8_div_by_zero` | 5 | Halt `0x000022a0` | PASS |
| `v8_stbar_flush_rdy` | 11 | Halt `0x00002020` | PASS |
| `mulscc_compat` | 139 | Halt `0x00000038` | PASS |
| `branches_delay_annul` | 16 | Halt `0x00000040` | PASS |
| `ldst_asi_atomic` | 25 | Halt `0x00000060` | PASS |
| `srmmu_translate_4kb` | 25 | Halt `0x00000060` | PASS |
| `srmmu_large_pages` | 19 | Halt `0x00000048` | PASS |
| `srmmu_fault_prot_cor` | 25 | Halt `0x000020b4` | PASS |
| `srmmu_nofault_mode` | 22 | Halt `0x00000054` | PASS |
| `irq_external_pil` | 15 | Halt `0x00000028` | PASS |
| `trap_unimp` | 5 | Halt `0x00002020` | PASS |
| `trap_fp_disabled` | 5 | Halt `0x00002040` | PASS |
| `trap_cp_disabled` | 5 | Halt `0x00002240` | PASS |
| `trap_align_ld` | 5 | Halt `0x00002070` | PASS |
| `trap_odd_ldd` | 5 | Halt `0x00002020` | PASS |
| `trap_bad_wrpsr` (`CWP = 8`) | 5 | Halt `0x00002020` | PASS |
| `traps_ticc` | 5 | Halt `0x00002830` | PASS |
| `windows_overflow` (8 windows) | 12 | Halt `0x00002050` | PASS |
| `windows_underflow` | 6 | Halt `0x00002060` | PASS |
| `trap_priv_user` | 5 | Halt `0x00002030` | PASS |
| `error_mode_et0` | 1 | `error_mode` | PASS |
| `viking_id_and_regs` | 42 | Halt `0x000000a4` | PASS |
| `viking_36bit_bypass_and_pte` | 28 | Halt `0x0000006c` | PASS |
| `viking_boot_mode` | 8 | Halt `0x0000001c` | PASS |
| `viking_bp_and_action_asis` | 42 | Halt `0x000000a4` | PASS |
| `clang_sparcv8_c_workload` | 8,025 | Halt `0x00000150` | PASS |

Total: **29 / 29 scenarios passed (`8,561` retired instructions matched oracle step-for-step).**

### 3. Clang SPARC V8 8-Window C Workload vs. Host GCC Reference

Built with `sh tb/sw/build.sh` using `clang --target=sparc-unknown-elf -mcpu=v8 -O2 -ffreestanding -fno-builtin` and `tb/sw/link_sparc.py` (`1,704`-byte image, `halt_pc = 0x00000150`). `build.sh` confirmed `smul`/`umul`, `sdiv`/`udiv`, `save`, and `restore` emitted; `crt0.S` exercises 8-window spill/fill traps (`tt = 0x05`/`0x06`).

All 8 result words matched both `sparc_v8_viking_oracle.py` and native host `gcc -O2 -DHOST_REF`:

| Address | Value | Meaning |
| --- | --- | --- |
| `0x00020000` | `0x000000e9` | `fib(13)` (`233`) |
| `0x00020004` | `0xf319c3d8` | `muldiv_stress(0x13579BDF)` |
| `0x00020008` | `0xcbf43926` | IEEE 802.3 CRC-32 of `"123456789"` |
| `0x0002000c` | `0x9814425e` | `sort_checksum()` |
| `0x00020010` | `0x7a01e1c8` | `halfword_byte_test()` |
| `0x00020014` | `0xcafebabe` | sentinel magic |
| `0x00020018` | `0x1006e33f` | XOR checksum of words 0–5 |
| `0x0002001c` | `0x00000001` | done flag |

### 4. Formal Verification (`Yosys 0.33` + `yosys-smtbmc -s z3 --unroll`)

Command: `sh scripts/run_formal.sh` (exit **0**; `sby` is not installed in this VM, `.sby` configs match the script).

| Harness | Depth | BMC | Cover | Observed Time |
| --- | ---: | --- | --- | --- |
| `tms390z50_formal_alu` | 2 | PASS | PASS (4/4 covers at step 1) | `<1 s` / `<1 s` |
| `tms390z50_formal_srmmu_perm` | 2 | PASS | PASS (5/5 covers at step 1) | `<1 s` / `<1 s` |
| `tms390z50_formal_regfile` (`NWINDOWS=8`) | 5 | PASS | PASS (`win_a==7` wrap cover at step 4) | `<1 s` / `<1 s` |
| `tms390z50_formal_muldiv` | 70 | PASS | PASS (3/3 covers at steps 37, 69, 69) | `37 s` / `8 s` |

### 5. Synthesis (`Yosys 0.33`)

Command: `sh scripts/run_synth.sh` (`hierarchy -check -top tms390z50_core; proc; opt; fsm; opt; memory; opt; check -assert; stat`) — exit **0**, `check -assert` passed, 0 latches.

- CPU / Memory: `17.18 s` user, `0.22 s` system, `191.78 MB` peak.
- Hierarchy totals: `4,905` wires (`77,100` bits), `0` memories, `0` processes, **`4,647` cells** (`$adff`: 5, `$adffe`: 77, `$dffe`: 256, `$mux`: 2,715, `$pmux`: 126, etc.).
- Per-module cells: `tms390z50_core`: `2,753`, `tms390z50_regfile (NWINDOWS=8)`: `1,642`, `tms390z50_muldiv`: `129`, `tms390z50_alu`: `126`.

### 6. Family & Link Checks
- All relative Markdown links in `design/sun_sparc/README.md` and `design/sun_sparc/tms390z50/README.md` verified resolving cleanly.
- `python3 -m unittest scripts/test_design_families.py`: 3/5 PASS; 2 pre-existing unrelated failures on `origin/main` (`am29331` missing README, `design/intel_8008` still present) — zero Sun SPARC failures.

## Known Limits and Verification Boundaries

- **M1 architectural RTL only; no silicon-equivalence claim**: single-issue multi-cycle bus FSM does not model the 3-wide superscalar in-order grouping / cascaded-ALU pipeline timing, `MCR.SB` store-buffer latency, 0.8 µm BiCMOS electricals, or PGA package pinout/voltage/wattage.
- **On-chip IEEE-754 FPU (`FSR.ver = 0`) omitted**: FP instructions raise `fp_disabled` (`tt = 8'h04`).
- **Caches, TLB, and MXCC omitted**: 20 KB I-cache, 16 KB D-cache, 64-entry TLB arrays, and MXCC L2 cache controller (`ASI 0x02`) are not modeled (`ASI 0x36`/`0x37`/`0x39` are architectural stubs).
- **Breakpoint registers are storage-only**: `ASI 0x38` and `0x49`–`0x4C` store values and clear `bp_stat` on read without live bus-comparison trap injection.
- **No MBus/VBus electrical arbitration, SMP coherency, OpenBoot ROM / SPARCstation 10 system integration, or `qemu-sparc` cross-check** (apt DNS unreachable in this VM).
