# Final Report — TI TMS390S10 (microSPARC / Tsunami) (`sun_sparc/tms390s10`)

- **Chip**: Texas Instruments TMS390S10 (Sun part `STP1010` / `STP1010TAB-50`, codename **Tsunami**, unveiled November 10, 1992)
- **Family issue**: [#642](https://github.com/hevangel/ai_hw_engineer/issues/642)
- **Member issue**: [#651](https://github.com/hevangel/ai_hw_engineer/issues/651)
- **Branch**: `design/sun-sparc-tms390s10`

## Implemented Artifacts

- **RTL (`src/`)**:
  - `src/tms390s10_defs.svh` — Shared SPARC V8 opcodes, trap types (incl. `TT_DIV_ZERO = 8'h2A`), ASIs (`0x03`, `0x04`, `0x08`–`0x0B`, `0x20`, `0x36`, `0x37`), Tsunami masks/IDs (`TMS390S10_IMPL = 4'h4`, `TMS390S10_VER = 4'h1`, `TMS390S10_MMU_IMPLVER = 8'h41`), `eval_icc`, and `srmmu_check_perm` (Yosys 0.33 & Verilator 5.020 compatible).
  - `src/tms390s10_pkg.sv` — Package wrapper around `tms390s10_defs.svh`.
  - `src/tms390s10_regfile.sv` — Parameterized 3R1W windowed register file (`NWINDOWS = 7`, 120 32-bit regs padded to power-of-2 `DEPTH = 128`, `%g0 == 0` hardwired, no async reset on `mem[]`).
  - `src/tms390s10_alu.sv` — Combinational 32-bit ALU (`ADD`/`SUB`/`ADDX`/`SUBX`/`AND`/`ANDN`/`OR`/`ORN`/`XOR`/`XNOR` + `*cc`, `TADDcc`/`TSUBcc`/`TADDccTV`/`TSUBccTV`, `MULSCC`, `SLL`/`SRL`/`SRA`).
  - `src/tms390s10_muldiv.sv` — Synthesizable iterative 32-cycle `UMUL`/`SMUL` and 64-cycle 64÷32 restoring `UDIV`/`SDIV` with exact SPARC V8 overflow clamping and `div_zero`.
  - `src/tms390s10_core.sv` — Architectural SPARC V8 IU + integrated Tsunami SRMMU FSM (3-level Context→L1→L2→L3 table walk for 16 MB/256 KB/4 KB pages, Table H-6 permission checks, `R`/`M` writeback, `SFSR` `OW` + clear-on-read, `MCR.NF` no-fault data mode, diagnostic `0x1300`/`0x1400`, `STD`/`STDA` two-word writeback, traps, external IRQ `irl[3:0]`, sticky `error_mode` on trap with `ET=0`).
- **Verification (`tb/`)**:
  - `tb/sparc_v8_oracle.py` — Independent Python SPARC V8 + Tsunami SRMMU reference oracle (`SparcV8TsunamiOracle`).
  - `tb/tb_tms390s10.sv` — Verilator testbench (`256 KiB` big-endian RAM, `+HEX`, `+MAX_CYCLES`, `+HALT_PC`, `+IRQ_AT_RET`, `+IRQ_LVL`).
  - `tb/run_diff.py` — 25-scenario differential lockstep suite (24 directed IU/SRMMU/IRQ/trap scenarios + `clang_sparcv8_c_workload`).
  - `tb/sw/` — Freestanding SPARC V8 C workload (`crt0.S` with 7-window spill/fill trap handlers, `workload.c`, `link_sparc.py`, `build.sh`, committed `workload.hex`, `workload_meta.json`, `workload_expected.json`).
- **Formal (`formal/`)**:
  - `tms390s10_formal_alu.sv` / `.sby` (depth 2)
  - `tms390s10_formal_srmmu_perm.sv` / `.sby` (depth 2)
  - `tms390s10_formal_regfile.sv` / `.sby` (depth 5)
  - `tms390s10_formal_muldiv.sv` / `.sby` (depth 70)
- **Scripts (`scripts/`)**: `run_sim.sh`, `run_formal.sh`, `run_synth.sh`, `run_all.sh`.

## Verification Results

End-to-end command (inside `design/sun_sparc/tms390s10/`):

```sh
sh scripts/run_all.sh
```

Exited **0** (all three stages: simulation, formal, synthesis).

### 1. Verilator Lint & Build (`Verilator 5.020`)
- Command: `sh scripts/run_sim.sh`
- Result: **PASS** — 0 errors, 0 warnings (`-Wall -Wno-UNUSEDPARAM -Wno-UNUSEDSIGNAL` on RTL; `tb_tms390s10.sv` compiles cleanly after explicit `!= 0` / `== 0` comparisons on `int` plusarg flags).

### 2. Differential Simulation vs. Independent Oracle (`25 / 25 PASS`)

Command: `python3 tb/run_diff.py work/sim/sim_tms390s10` (invoked by `scripts/run_sim.sh`).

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
| `trap_bad_wrpsr` | 5 | Halt `0x00002020` | PASS |
| `traps_ticc` | 5 | Halt `0x00002830` | PASS |
| `windows_overflow` | 11 | Halt `0x00002050` | PASS |
| `windows_underflow` | 6 | Halt `0x00002060` | PASS |
| `trap_priv_user` | 5 | Halt `0x00002030` | PASS |
| `error_mode_et0` | 1 | `error_mode` | PASS |
| `clang_sparcv8_c_workload` | 5,899 | Halt `0x00000150` | PASS |

Total: **25 / 25 scenarios passed (`6,314` retired instructions matched oracle step-for-step).**

### 3. Clang SPARC V8 C Workload vs. Host GCC Reference

Built with `tb/sw/build.sh` using Ubuntu `clang` 18.1.3 (`--target=sparc-unknown-elf -mcpu=v8 -O2 -ffreestanding -fno-builtin`) and `tb/sw/link_sparc.py` (`1,704`-byte image, `entry = 0x00000000`, `workload_main = 0x000005bc`, `halt_pc = 0x00000150`). `build.sh` verified the compiler emitted `smul`/`umul`, `sdiv`/`udiv`, `save`, and `restore`, and `crt0.S` exercises authentic 7-window spill/fill traps (`tt = 0x05` / `0x06`) during `fib(12)` recursion.

All 8 result words matched both `sparc_v8_oracle.py` and native host `gcc -O2 -DHOST_REF` (`tb/sw/workload_expected.json`):

| Address | Value | Meaning |
| --- | --- | --- |
| `0x00020000` | `0x00000090` | `fib(12)` (`144`) |
| `0x00020004` | `0xf319c3d8` | `muldiv_stress(0x13579BDF)` |
| `0x00020008` | `0xcbf43926` | IEEE 802.3 CRC-32 of `"123456789"` |
| `0x0002000c` | `0x9814425e` | `sort_checksum()` (FNV-1a over sorted signed array) |
| `0x00020010` | `0x7a01e1c8` | `halfword_byte_test()` |
| `0x00020014` | `0xcafebabe` | sentinel magic |
| `0x00020018` | `0x1006e346` | XOR checksum of words 0–5 |
| `0x0002001c` | `0x00000001` | done flag |

Note: fixed a loader bug in `tb/run_diff.py` where `01000000` (`NOP`) lines were skipped when populating oracle RAM, leaving `0x00000004` as `0x00000000` (`UNIMP`).

### 4. Formal Verification (`Yosys 0.33` + `yosys-smtbmc -s z3 --unroll`)

SymbiYosys (`sby`) is not installed in this environment; `.sby` configurations are provided and updated to match `scripts/run_formal.sh`, which runs `prep -top <top>; flatten; async2sync; opt -fast; dffunmap; write_smt2 -wires` followed by `yosys-smtbmc -s z3 --unroll` (BMC and cover). Using `--unroll` resolves a Z3 4.8.12 step-0 hang on `QF_AUFBV` arrays (`regfile` RAM and `muldiv` `proc_rom`); `formal/tms390s10_formal_regfile.sv` also constrains cycles 2–3 writes to idle or `%g0` so saved `win_a` values remain valid for cycle-3 assertions.

| Harness | Depth | BMC | Cover | Observed Time |
| --- | ---: | --- | --- | --- |
| `tms390s10_formal_alu` | 2 | PASS | PASS (4/4 covers reached at step 1) | `<1 s` BMC / `<1 s` cover |
| `tms390s10_formal_srmmu_perm` | 2 | PASS | PASS (5/5 covers reached at step 1) | `<1 s` BMC / `<1 s` cover |
| `tms390s10_formal_regfile` | 5 | PASS | PASS (wrap `win_a==6` cover reached at step 4) | `<1 s` BMC / `<1 s` cover |
| `tms390s10_formal_muldiv` | 70 | PASS | PASS (3/3 covers reached at steps 37, 69, 69) | `37 s` BMC / `9 s` cover (in standalone `muldiv_flat` run; also passed inside `sh scripts/run_all.sh` exit 0) |

### 5. Synthesis Check (`Yosys 0.33`)

Command: `sh scripts/run_synth.sh` (`hierarchy -check -top tms390s10_core; proc; opt; fsm; opt; memory; opt; check -assert; stat`).

- `check -assert`: **`Found and reported 0 problems.`** (0 latches)
- CPU / Memory: `12.94 s` user, `0.11 s` system, `180.16 MB` peak
- Hierarchy totals:
  - Wires: `3,723` (`54,153` bits); memories: `0`; processes: `0`
  - Cells: **`3,473`** total — `$add`: 35, `$adff`: 5, `$adffe`: 67, `$and`: 294, `$dffe`: 128, `$eq`: 187, `$ge`: 4, `$gt`: 2, `$le`: 2, `$logic_and`: 80, `$logic_not`: 45, `$logic_or`: 65, `$lt`: 8, `$mux`: 2,035, `$ne`: 194, `$not`: 41, `$or`: 7, `$pmux`: 118, `$reduce_and`: 50, `$reduce_bool`: 28, `$reduce_or`: 54, `$shiftx`: 2, `$shl`: 1, `$shr`: 1, `$sshr`: 1, `$sub`: 13, `$xor`: 6
  - Per-module cell counts: `tms390s10_core`: `2,360`, `tms390s10_regfile (NWINDOWS=7)`: `861`, `tms390s10_muldiv`: `129`, `tms390s10_alu`: `126`.

## Known Limits and Verification Boundaries

- **M1 architectural RTL only; no silicon-equivalence claim**: Multi-cycle synchronous bus FSM does not model the 5-stage pipeline timing, interlocks, 0.8 µm CMOS electrical characteristics, or 288-pin TAB pinout/voltages.
- **On-chip Meiko FPU (`FSR.ver = 4`) omitted**: Floating-point instructions raise `fp_disabled` (`tt = 8'h04`).
- **On-chip caches omitted**: 4 KB I-cache and 2 KB D-cache arrays/tags are not modeled; `MCR.IE`/`MCR.DE` are writable register bits and cache flash-clear ASIs `0x36`/`0x37` complete as architectural no-ops.
- **No DRAM controller, SBus/DVMA interface, or system/OpenBoot ROM integration**.
- **No `qemu-sparc` cross-check in this environment**: `apt-get` DNS for `us-central1.gce.archive.ubuntu.com` was unreachable, so `qemu-user` could not be installed. Independent verification uses `tb/sparc_v8_oracle.py`, Clang SPARC V8 code generation, and native host GCC reference execution.
- **Repository-wide family test note**: `python3 -m unittest scripts/test_design_families.py` currently fails on `origin/main` due to a pre-existing JSON syntax error in `scripts/design_families.json` lines 112–113 (`dec_cvax`/`dec_vax`), outside this PR's scope. All relative Markdown links in `design/sun_sparc/README.md` and `design/sun_sparc/tms390s10/README.md` were checked and resolve cleanly.
