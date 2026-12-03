# Intel 8080 verification report (issue #319 fidelity work)

This report covers the functional core `intel_8080`, the native machine-cycle
top `intel_8080_native`, and the evidence added for issue #319. All numbers
below come from the final run of `sh scripts/run_all.sh` on branch
`intel-8080-issue-319-fidelity` (log: `work/run_all.log`, ignored by git).
They are observed results of this design, not copied claims.

```sh
. /projects/sandbox/.tools/env.sh
export UVM_DIR=/projects/sandbox/ai_hw_engineer/libs/uvm/1800.2-2017/src
cd design/intel_8080 && sh scripts/run_all.sh     # about 6 min 46 s wall, rc=0
```

Long target, not part of the default run: `sh scripts/run_exerciser.sh`
(or `I8080_LONG=1 sh scripts/run_all.sh`), see "Open items".

## Tool versions

| Tool | Version |
|---|---|
| Verilator | 5.49 (`rev vUNKNOWN-built20260516-4e853d8`; simulation report banner); pip package `verilator 5.48.0` is also installed |
| Yosys | 0.71 (YoWASP `yowasp-yosys 0.71.0.0.post1285`, git `b4c586fd3`) |
| SymbiYosys | `sby` from `.tools/bin` (no `--version` flag; oss-cad-suite 2026-11-30 snapshot) with ABC `bmc3`, `smtbmc` |
| SMT solvers | Z3 5.4.1, Yices 2.8.0 |
| xezim (UVM runtime) | 0.11.3, built from source rev `058f2bba` |
| UVM library | 1800.2-2017 (`libs/uvm/1800.2-2017/src`) |
| Oracle | pinned, unmodified Intel emulator (hashes checked in `scripts/check_oracle.sh`) |

## Observed results

| Check | Result |
|---|---|
| Verilator `-Wall` lint, functional top and native top | Pass, no warnings (`work/lint/rtl.log`, `native.log`) |
| Formal, 9 SymbiYosys tasks (alu, core, native; bmc, prove, cover) | All PASS. Core and native BMC depth 32 with ABC `bmc3`, unbounded SMT induction for ALU/core, k-induction depth 14 for native, covers reached |
| Exhaustive ALU/flags vs oracle | 16,842,752 comparisons, 0 failures |
| 256-opcode oracle unit sweep (functional top) | 8,192 cases (256 opcodes x 32 flag combinations, incl. 12 aliases), 81,888 exact retirement/next-instruction/effect checks, 0 failures |
| Bus-order tests (`tb_bus_order`) | 35 tests, 0 failed (aliases, XTHL order, injected XTHL, injected operand status, HALT 8Ah/2Bh, EI/DI, reset retention) |
| Native timing (`tb_native`) | 2,462 cases, 0 failures. Sweep covers 256 opcodes plus 24 second conditional outcomes, each with 3 READY modes, plus READY stalls, HOLD at every offset, HALT/INT wake, EI delay, RESET. Two negative controls (wrong table row, wrong sequencer define) rejected |
| Native top, oracle unit bundle | 8,192 cases, 81,888 checks, 0 failures |
| Native top, TST8080 / 8080PRE | 661 / 1,071 retirement checks, 0 failures; original hashes and console verified |
| Native top, CPUTEST | 33,971,321 retirements; oracle 1 s, RTL 52 s; console and 33 checkpoints identical |
| Functional top, TST8080 / 8080PRE | 661 / 1,071 retirement checks, 0 failures |
| Functional top, CPUTEST | 33,971,321 retirements; oracle 1 s, RTL 22 s; console (`CPU IS 8080/8085`, `CPU TESTS OK`) and 33 checkpoints identical; parity-inverted RTL rejected |
| Mutation controls (`run_mutation.sh`) | 12 of 12 mutants killed: 9 by formal properties (6 native, 3 functional), 3 by native tests |
| Negative controls (`run_negative.sh`) | Old RTL (commit `b508385`) fails the new bus-order checks: 30 of 35 tests, 126 errors; old RTL on the native top and old unit sweep also rejected |
| UVM | 19 scenarios, 265 independent control snapshots, 953 clock steps, 485 transfers; UVM_ERROR 0, UVM_FATAL 0 |
| Synthesis (Yosys, `check -assert`) | `intel_8080` 4,097 cells including 390 ALU cells; `intel_8080_native` 4,508 cells; 0 problems, no inferred latches |

Earlier baseline (before #319, for comparison): 244 opcodes, 7,808 cases,
78,048 checks, 3,352 cells, 6 formal tasks, 19 UVM scenarios.

Tool diagnostics remain visible and are not suppressed: the xezim/UVM runtime
emits `UVM/COMP/NAME` warnings for valid component names and a DPI notice at
time zero, and ABC prints combinational-network and unconstrained-input
notices. Verilator `--binary` for the multi-file testbenches needs
`-MAKEFLAGS CFG_CXXFLAGS_PCH_I=-include`, and `tb_native` needs
`-Wno-fatal -Wno-WIDTH` (task argument widths); both are set inside the scripts.

## Issue #289 findings

#289 (Intel 8080 review) listed six findings against base commit `dfdc0db`.
Disposition on this branch:

| ID | Finding | Status | Evidence |
|---|---|---|---|
| R1 | 12 undocumented aliases (08 10 18 20 28 30 38 CB D9 DD ED FD) were faults | Resolved, scoped | `canonical_opcode()` at fetch; oracle unit sweep covers all 256 opcodes (8,192 cases); `tb_bus_order` alias tests (7 NOP, CB JMP, D9 RET, DD/ED/FD CALL); formal `op == canonical_opcode(raw_op)` and `!fault_o`. Behavior is the oracle's and the common 8080 community convention, not in the Intel manual. Marked ASSUMPTION in the ledger. Alias timing in the native top equals the canonical opcode (also ASSUMPTION) |
| R2 | XTHL stack write order | Resolved | Manual state table pp. 2-16..2-19: H to SP+1 first, then L to SP. Functional RTL reordered; `tb_bus_order` XTHL tests (SP=8000, SP=FFFF wrap, READY stalls and HOLD); formal XTHL-order property; native M4/M5 order test; mutants `func_xthl_order`, `native_xthl_order`, `t_xthl_order` killed. The oracle writes low first, so `tb_software` accepts either order and the order is asserted by the oracle-blind checks above |
| R3 | Injected XTHL raised a fault | Resolved | Fault term removed; `tb_bus_order` "injected XTHL" (acknowledged E3, two reads, H then L write, PC unchanged); UVM injected-XTHL scenario |
| R4 | HALT status | Resolved | Status 8Ah while halted (manual p. 2-15, fig. 2-14, table 2-1), 2Bh on interrupt wake; `tb_bus_order` HLT tests; formal halted-8Ah property; native halt cycle and wake tests |
| R5 | Injected operand reads reported status 02h | Resolved, scoped | Operand reads of injected multi-byte instructions use status 82h with the logical INTA strobe kept; `tb_bus_order` MVI/ADI/LXI/CALL/JMP injected tests. Scope: logical contract only; electrical 8228 INTA timing and operand-cycle timing on a real part are not modeled (ASSUMPTION in the native ledger) |
| R6 | Software evidence limited to TST8080/8080PRE | Resolved for CPUTEST, open for 8080EXM | CPUTEST passes on both tops (33,971,321 retirements, identical console and 33 checkpoints). 8080EXM is wired (`run_exerciser.sh`, SHA-256 `6e3286e1...44aeb`, `I8080_LONG=1` hook) but its full run (about 2.9e9 instructions, roughly 32 min at the measured 1.5M instr/s) was not completed in this sandbox, so it is open here. #289 independently reported all 25 groups passing at `dfdc0db` |

Also done from the issue: directed reset-retention test (35th bus test,
reset keeps A..L, SP and flags, clears PC, INTE, HLDA, halt), native T-state
table for all 256 encodings, native formal and mutation controls.

## Before and after traces

"Old" is the RTL at commit `b508385` (the base of this branch), run by
`scripts/run_negative.sh` (excerpts from `work/negative/bus_console.log` and
the directed tests). "New" is the final RTL.

Undocumented alias, `DD 00 20` (CALL alias) at 0003, SP=8000:

```
old: fetch 0003 a2 DD          then fault=1, no further transfers
new: fetch 0003 a2 DD
     rd 0004 82 00
     rd 0005 82 20
     wr 7FFF=00  (stack, status 04)
     wr 7FFE=06
     fetch 2000 a2
```

XTHL, SP=8000, HL=1234, memory 8000=AA 8001=BB:

```
old: wr 8000=34, wr 8001=12   (low first)         HL=BBAA
new: wr 8001=12, wr 8000=34   (high first, p. 2-16..2-19)   HL=BBAA
```

HALT:

```
old: status 02 while halted
new: status 8A while halted, req=0; wake by INT: status 2B, then PC pushed
```

Interrupt injection:

```
injected MVI B,55   old: operand read status 02 (intack)   new: 82 (intack)
injected XTHL (E3)  old: fault=1 after "fetch 0008 23 E3"
                    new: fetch ack E3, rd 8000, rd 8001, wr 8001=12, wr 8000=34, PC unchanged
```

Old-RTL results with the new checks: unit sweep fails at unit 256 (opcode 08,
variant 0, `fault=1`); bus-order 30 of 35 tests fail with 126 errors; new RTL
passes 8,192 units and 35 of 35 tests.

Native T-state table rows (`scripts/i8080_timing.csv`, manual pp. 2-16..2-19;
`tb_native` measures the native top against these rows for READY low-never,
stalled and HOLD cases):

| Opcode | Mnemonic | Machine cycles | T states per cycle | Total |
|---|---|---|---|---|
| 00 | NOP | M1 | 4 | 4 |
| 78 | MOV A,B | M1 | 5 | 5 |
| 7E | MOV A,M | M1, MEMR | 4, 3 | 7 |
| 09 | DAD B | M1, IDLE, IDLE | 4, 3, 3 | 10 |
| 76 | HLT | M1, HALT | 4, 3 | 7 |
| DD | CALL alias | M1, MEMR, MEMR, STACKW, STACKW | 5, 3, 3, 3, 3 | 17 |
| E3 | XTHL | M1, STACKR, STACKR, STACKW, STACKW | 4, 3, 3, 3, 5 | 18 |

## Files that changed for this issue (design/intel_8080)

`src/intel_8080.sv` (aliases, XTHL, HALT, injected status), new
`src/intel_8080_native.sv`; `tb/tb_bus_order.sv`, `tb/tb_native.sv`,
`tb/tb_native_directed.svh`, extended `tb/tb_software.sv`; formal
`intel_8080_native.sby` and props; `scripts/run_bus.sh`, `run_negative.sh`,
`run_native.sh`, `run_native_software.sh`, `run_mutation.sh`,
`run_exerciser.sh`, `gen_timing.py`, `i8080_timing.csv`;
`spec/timing_table.md`; the docs listed in the README.

## System-level regressions

`system/altair_8800` and `system/space_invaders` still instantiate the
functional top `intel_8080` (not the native top). Rerun after the core change:

| System | Check | Result |
|---|---|---|
| altair_8800 | `-Wall` lint | Pass |
| altair_8800 | board testbench (panel, SIO, sense switches) | PASS |
| space_invaders | `-Wall` lint | Pass |
| space_invaders | board testbench (boot, 207 interrupts, 108 frames, shift register, coin) | PASS |

Not rerun: the 4K BASIC panel/tape boot, the ROM-oracle comparison and the
backend API tests in those systems. Their build step uses
`verilator --trace-fst`, which needs `lz4.h`, missing in this sandbox (it
fails identically on the base commit). Their synthesis scripts were not rerun.

## Open items

1. **Physical-chip gate is open.** No physical 8080/8080A bus traces or
   die-level data were available. Nothing here claims equivalence to a
   physical chip. Timing is validated against the Intel manual tables and the
   assumptions in the native ledger.
2. **8080EXM.COM full run.** Not completed here (see R6). Run
   `sh scripts/run_exerciser.sh` on a host that keeps long jobs alive; expect
   25 `PASS!` lines, no `ERROR`, identical console and checkpoints.
3. **Altair 8K BASIC and CP/M boot with a real BIOS and disk**, WordStar and
   similar software: system-level, not done in this task.
4. **Space Invaders native-timing variant** and moving either system onto
   `intel_8080_native`: not done; both systems keep the functional top.
5. **System BASIC/ROM/backend regressions** blocked by missing `lz4.h`
   (above).
6. **No 8224 clock generator or 8228 system controller model.** The native top
   exposes the pins as documented; INTA and bus-control decode are logical.
7. **Unresolved timing cases** (all listed in the spec native ledger): INT
   sampling edge, HOLD resume state, HOLD during halt T2, address bus during
   DAD idle and halt cycles, WAIT during hold, data-bus drive in T4/T5 reads,
   RESET shorter than 3 clocks, operand-cycle timing for injected CALL, and
   alias timing.
8. **Undocumented flag and alias behavior beyond the oracle** is the oracle's
   convention (ASSUMPTION), not a manufacturer statement.
9. The risk note about page images: manual citations for the state table,
   HALT and reset were taken from page renders and the text layer; the
   per-row `source` column in the CSV names table sections, not single pages.

Scope remains the 8080 chip and chip-level verification. Historical
diagnostics are test stimulus. See the [specification](../spec/spec.md) for
the full ledger.
