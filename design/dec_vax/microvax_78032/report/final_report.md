# DEC MicroVAX 78032 (`DC333`) — Final Verification Report

## 1. Summary

The DEC MicroVAX 78032 (`DC333` / `78032-GA`) CPU RTL model in
`design/dec_vax/microvax_78032/src/` (integrating the companion
[`dec_78132`](../../microvax_78132/README.md) FPU) passed all four automated
gates via `./design/dec_vax/microvax_78032/scripts/run_all.sh` (exit code `0`,
`[microvax_78032] ALL GATES PASSED.`):

- **Lint:** Verilator 5.054 `--lint-only -Wall --top-module dec_78032` — **0 warnings**.
- **Formal Verification:** SymbiYosys (`SBY v0.71-7-gb21f778`, `read_slang`) — **6 / 6 tasks PASS**, with **7 / 7 ALU covers**, **7 / 7 MMU covers**, and **5 / 5 ifetch covers** reached.
- **Differential & Software Simulation (Independent Oracle):** **218 / 218 tests PASSED, 0 failed** (`7/7` Suite A directed ISA & all 21 addressing modes, `4/4` Suite B wait-state invariance at `wait=2`, `200/200` Suite C randomized differential fuzz programs, and `7/7` Suite D software benchmarks + MMU/SCB/SWI + RTL-only `SCB 0xC8`/HW IRQ). All 217 oracle-backed tests match host **SIMH `/usr/bin/vax` V3.8-1** bit-for-bit on exact final `HALT` PC, `R0..R11`, `AP`, `FP`, `SP`, `PC`, `PSL`, and dumped RAM.
- **Synthesis:** Yosys 0.71 (`read_slang` frontend) — **0 problems**, **89,603 cells**, **5,449 flip-flops**, `96.80s`, `532.05 MB` peak RAM.

Tracked issues:
- Primary: [hevangel/ai_hw_engineer#630](https://github.com/hevangel/ai_hw_engineer/issues/630) (parent [#629](https://github.com/hevangel/ai_hw_engineer/issues/629))
- Overlapping tracker: [hevangel/ai_hw_engineer#653](https://github.com/hevangel/ai_hw_engineer/issues/653) (parent [#640](https://github.com/hevangel/ai_hw_engineer/issues/640))

## 2. Toolchain and Reproduction

| Tool | Version / Location |
| --- | --- |
| Container image | `hevangel/ai-hw-engineer:latest` (`sha256:6735df16a121ad5d2d09e87f89f0ebcf9ec521e03ad926e123e6b43bf3eb74d`) |
| Verilator | `5.054 2026-11-01 rev v5.054` (Docker) |
| Yosys | `0.71` (`git sha1 b4c586fd3`, `read_slang` frontend, Docker) |
| SymbiYosys | `v0.71-7-gb21f778` (Docker) |
| SMT solvers | `z3` 5.5.0 (`/opt/z3/bin/z3`), `yices-smt2` (`/opt/yices/bin/yices-smt2`) |
| Independent Oracle | Host `SIMH /usr/bin/vax` V3.8-1 (`simh 3.8.1-6.1build2`, Ubuntu 24.04) |

Reproduction command (from repository root):

```sh
./design/dec_vax/microvax_78032/scripts/run_all.sh
```

Individual gates: `run_lint.sh`, `run_formal.sh`, `run_sim.sh`, `run_synth.sh`.

## 3. RTL Architecture

- `src/dec_vax_pkg.sv`: PSL, IPR, SIMH-verified SCB vector constants, operand access/dtype/ALU/class enums, `dec_info_t`, `dt_bytes`, `fp_short_lit`.
- `src/dec_78032_decode.sv`: 1-byte and `0xFD` 2-byte VAX decoder cross-verified against SIMH opcode disassembly, including `SCB 0xC8` emulated opcode classification.
- `src/dec_78032_ifetch.sv`: 8-byte instruction prefetch buffer with unaligned 4-byte peek, pop, branch/exception flush, and deferred speculative fault delivery only when `avail_bytes == 0`.
- `src/dec_78032_alu.sv`: Combinational byte/word/long/quad integer, logical, shift (`ASHL`/`ASHQ`/`ROTL`), and bit-field (`EXTV`/`EXTZV`/`CMPV`/`CMPZV`/`FFS`/`FFC`) ALU with exact VAX NZVC and borrow-`C` semantics.
- `src/dec_78032_mmu.sv`: 512-byte 2-level `P0`/`P1`/`S0` MMU (`S1` length violation), 16-entry `K`/`E`/`S`/`U` protection evaluator, M-bit writeback update, 8-entry Translation Buffer (`TBIA`/`TBIS`/`TBCHK`), and `PROBER`/`PROBEW`.
- `src/dec_78032.sv`: Multi-cycle CPU FSM integrating decode, ifetch, ALU, MMU, and `dec_78132`, plus DAL bus arbitration, specifier evaluation (all 21 VAX addressing modes), string/queue/call/exception/interrupt dispatch, and register snapshot rollback on faulting instructions.

## 4. Verification Results

### 4.1 Lint (`run_lint.sh`)
- `verilator --lint-only -Wall --top-module dec_78032` across all 11 source files (5 `microvax_78132` + 6 `microvax_78032`): exit `0`, **0 warnings**.

### 4.2 Formal Verification (`run_formal.sh` / `formal/dec_78032.sby`)

| Task | Mode / Depth | Engine | Result | Time (wall / proc) | Covers Reached |
| --- | --- | --- | --- | --- | --- |
| `dec_78032_mmu_bmc` | `bmc` depth `6` | `smtbmc yices` | `PASS` | `4s` / `10s` | — |
| `dec_78032_mmu_cover` | `cover` depth `8` | `smtbmc z3` | `PASS` | `4s` / `7s` | **7 / 7** (steps 3–5) |
| `dec_78032_alu_prove` | `bmc` depth `1` | `smtbmc yices` | `PASS` | `3s` / `5s` | — (`ADDL`, `SUBL`, `BIS/BIC/XOR`, `MNEGL`, `EXTV/EXTZV`, `CMPB/W/L`) |
| `dec_78032_alu_cover` | `cover` depth `1` | `smtbmc yices` | `PASS` | `4s` / `11s` | **7 / 7** (incl. `ALU_CMP` signed-overflow case) |
| `dec_78032_ifetch_prove` | `prove` depth `4` | `smtbmc yices` | `PASS` | `1s` / `1s` | — (full k-induction w/ `in_flight && !discard_resp -> count <= 4`) |
| `dec_78032_ifetch_cover` | `cover` depth `8` | `smtbmc z3` | `PASS` | `2s` / `4s` | **5 / 5** (steps 3–6) |

### 4.3 Simulation vs SIMH `/usr/bin/vax` (`run_sim.sh`)

Harness: `tb/tb_dec_78032.sv` (16 MB RAM, configurable `+wait`, `+irq_*`, `+dump_*`, watchdog), `tb/vax_asm.py`, `tb/simh_oracle.py`, `tb/run_programs.py`.

Total: **218 / 218 passed, 0 failed**.

- **Suite A — Directed ISA & all 21 addressing modes (7/7 PASS, bit-exact vs SIMH):**
  - `a_addrmodes` (`cyc=606`, `ret=24`, `halt_pc=0x27c`)
  - `a_alu_bw` (`cyc=713`, `ret=23`, `halt_pc=0x298`)
  - `a_quad_shift` (`cyc=387`, `ret=8`, `halt_pc=0x243`)
  - `a_branch_loop` (`cyc=960`, `ret=52`, `halt_pc=0x26a`)
  - `a_subr_call_stk` (`cyc=765`, `ret=30`, `halt_pc=0x243`)
  - `a_str_queue` (`cyc=878`, `ret=12`, `halt_pc=0x288`)
  - `a_fpu_fdg` (`cyc=606`, `ret=10`, `halt_pc=0x258`)
- **Suite B — DAL bus wait-state invariance at `wait=2` (4/4 PASS, bit-exact vs SIMH):**
  - `b_w2_a_addrmodes` (`cyc=722`, `ret=24`, `halt_pc=0x27c`)
  - `b_w2_a_str_queue` (`cyc=1148`, `ret=12`, `halt_pc=0x288`)
  - `b_w2_d_fib_sort` (`cyc=57856`, `ret=1717`, `halt_pc=0x242`)
  - `b_w2_d_mmu_exc` (`cyc=1461`, `ret=49`, `halt_pc=0x2ab`)
- **Suite C — Randomized differential fuzzing (200/200 PASS, seed `20261225`, bit-exact vs SIMH):**
  - 200 random instruction sequences across B/W/L ALU, converts, shifts, compares/branches, and memory accesses ending in exact `HALT` PC.
- **Suite D — Realistic VAX software & system scenarios (7/7 PASS):**
  - `d_sieve` (`cyc=26456`, `ret=1203`, `halt_pc=0x267`) — Sieve of Eratosthenes up to N=128
  - `d_fib_sort` (`cyc=46540`, `ret=1717`, `halt_pc=0x242`) — Recursive Fibonacci(10) via `CALLS`/`RET` + array sort
  - `d_queue_sched` (`cyc=1632`, `ret=50`, `halt_pc=0x270`) — Kernel doubly-linked queue (`INSQUE`/`REMQUE`) + `MOVC3`/`MOVC5`
  - `d_bitfield_codec` (`cyc=463`, `ret=13`, `halt_pc=0x273`) — Cross-word `INSV`/`EXTV`/`EXTZV`/`FFS`/`FFC`/`CMPZV`
  - `d_sci_math` (`cyc=1061`, `ret=16`, `halt_pc=0x25d`) — `POLYF`/`POLYD`/`POLYG` + `ACBF` loop
  - `d_mmu_exc` (`cyc=1181`, `ret=49`, `halt_pc=0x2ab`) — `MAPEN=1`, 2-level `P0`/`P1`/`S0` page tables, `TBIA`/`TBIS`, `PROBER`/`PROBEW`, `CHMK`/`REI`, User `ACV` (`0x20`), `TNV` (`0x24`), `(R1)+` rollback, `SIRR`/`SISR` SWI, exact `PSL` match (`0xFFFFFFFF` mask)
  - `d_emul_hwirq_rtl` (`RTL-only`, `cyc=695`, `ret=33`, `halt_pc=0x220`) — `SCB 0xC8` emulated opcode traps (`ADDP4`, `CMPC3`, `ADDH2`, asserted `R8 == 3`) and external hardware `irq_valid` delivery (asserted `R9 >= 1`)

### 4.4 Synthesis (`run_synth.sh`)
Command: `yosys -p "read_slang --top dec_78032 <11 sources>; hierarchy -check -top dec_78032; synth -flatten -top dec_78032; check -assert; stat"`
- Status: **0 problems** (`check -assert` clean), `96.80s` (`user 96.08s`, `sys 1.60s`), `532.05 MB` peak RAM, logfile hash `df29811dbf`.
- Warnings: `69` unique messages (`138` total).
- Ports: `40` ports (`820` port bits).
- Wires: `75,883` (`101,664` wire bits).
- Total cells: **`89,603`** (`3,746 $_ANDNOT_`, `23,343 $_AND_`, `16,213 $_MUX_`, `19,475 $_NAND_`, `3,696 $_NOR_`, `1,870 $_NOT_`, `1,976 $_ORNOT_`, `7,081 $_OR_`, `2,840 $_XNOR_`, `3,914 $_XOR_`).
- Sequential flip-flops: **`5,449`** (`690 $_DFFE_PP_`, `34 $_DFF_P_`, `1,332 $_SDFFCE_PN0P_`, `3,301 $_SDFFE_PN0P_`, `16 $_SDFFE_PN1P_`, `50 $_SDFFE_PP0P_`, `15 $_SDFF_PN0_`, `11 $_SDFF_PP0_`).

## 5. Key Bugs Found and Fixed via Independent SIMH Oracle

1. **SCB vector table corrections (`spec/spec.md` §7, `src/dec_vax_pkg.sv`):** Probed directly on SIMH `/usr/bin/vax` — `0x10` (`PRIVINST`), `0x14` (`XFC`), `0x18` (`RESOP`), `0x1C` (`RESADDR`), `0x20` (`ACV`), `0x24` (`TNV`), `0x28` (Trace), `0x2C` (`BPT`), `0x34` (`ARITH`), `0x40..0x4C` (`CHMK/E/S/U`), `0xC8` (emulated instruction).
2. **`RSB` missing `sub_step == 4'd0` guard (`src/dec_78032.sv`):** Returning from `S_MEM_XLATE1`/`S_MEM_BUS` to `CLS_SUBR` re-entered the pop branch indefinitely; caught by `a_subr_call_stk`.
3. **`ACBF`/`ACBD`/`ACBG` sum overwritten across `CMP` (`src/dec_78032.sv`):** `S_FPU_WAIT` overwrote `tmp_q` with `CMP`'s zero result before writeback; moved saved sum to `poly_acc`. Caught by `d_sci_math`.
4. **`ALU_CMP` and `CASE` signed-compare `N` flag overflow bug (`src/dec_78032_alu.sv`, `src/dec_78032.sv`):** Using `(src1 - src2)[MSB]` inverted `N` on signed subtraction overflow; fixed both to evaluate `$signed(src1) < $signed(src2)` directly, and added formal proofs + an overflow-case cover statement in `formal/dec_78032_alu_props.sv`. Caught by Suite C fuzzing (improved from `184/200` to `200/200`).
5. **Prefetch inductive invariant (`src/dec_78032_ifetch.sv`):** Added inline `` `ifdef FORMAL `` assertion `in_flight && !discard_resp -> count <= 4` enabling full k-induction proof of `avail_bytes <= 8`.
6. **Testbench / generator fixes:** Fixed Verilator `$finish` loop exit in `tb/tb_dec_78032.sv`, aligned SCB handlers to 4 bytes in `d_mmu_exc` / `d_emul_hwirq_rtl`, fixed short literals > 63 and stack-pop vs saved-PC skip in `tb/run_programs.py`, and fixed `build_suite_c` arity (`MNEGL`/`MCOML` 2-op) and B2/W2 immediate sizes.

## 6. Verification Boundaries & Repository Notes

- **SIMH KA655 vs MicroVAX 78032 `SCB 0xC8` emulation:** Host `/usr/bin/vax` models a MicroVAX 3900 (`KA655`), where `CMPC3` executes natively, `ADDH2` (`FD 60`) traps to `SCB 0x10`, and `ADDP4` (`0x20`) behaved differently than 78032 `SCB 0xC8`. Accordingly, `SCB 0xC8` emulation traps and external bus `irq_valid` delivery are verified directly in RTL via `d_emul_hwirq_rtl` (`rtl_only=True`).
- **Context switch / interlock scope:** `LDPCTX`/`SVPCTX` implement a minimal PCB stack-pointer subset (`KSP`, `ESP`, `SSP`, `USP` at offsets `0..12`); `ADAWI`/interlocked queues assert `dal_lock` on a single-CPU bus model without SMP bus snooping.
- **Unbooted full OS:** Full MicroVAX II VMS/Ultrix/NetBSD ROM and OS boot (requiring `KA630` system board peripherals, console UART, `Q-bus`, and ROM images) is out of scope for the standalone chip design and deferred to the system tracker.
- **Repository index test baseline:** Running `python3 -m unittest scripts/test_design_families.py` passed 3/5 tests including `test_static_design_source_references_resolve` (and `dec_vax` specifically passed family/member README and static reference checks); 2 pre-existing unrelated failures remain on `main` (`am29331` missing README and legacy `design/intel_8008` directory still present).
- **No physical timing/pin reproduction:** Does not model the original 4-phase 200 ns ZMOS clock pins, microcode ROM layout, or electrical pad characteristics.
