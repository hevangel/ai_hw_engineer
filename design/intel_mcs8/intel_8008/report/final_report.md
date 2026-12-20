# Intel 8008 verification report

Environment: `ai-hw-engineer:latest`, Verilator 5.052, Yosys, SymbiYosys.

| Check | Result |
|---|---|
| `verilator --lint-only -Wall` | Pass, zero warnings |
| Directed exact-PC regression | Pass: ALU (register, immediate, memory), memory, conditional jumps/calls/returns in both senses, call/return, I/O, HLT entry/wake/re-halt, interrupt RST, undefined INR/DCR M NOP |
| Authentic SCELBAL versus independent SIMH-derived oracle | Pass: 200,000 retired instructions; 396,409 reads, 63 writes, 475 inputs, 637 outputs; full register/flag/PC/stack and final memory agreement |
| Opcode-family coverage | 15/19 families from authentic SCELBAL; union with directed tests 19/19 (see [coverage report](coverage_report.md)) |
| SymbiYosys PDR safety proof (partitioned, ring core; earlier timings in this report predate the ring) | Pass for: retirement contract per opcode class (all classes except the ALU result/flags of ADD, ADC, SUB, SBB, CP and XOR r, which are bounded only: BMC depth 16 plus the 256-encoding differential, unbounded PDR deferred to the long `formal_alu_*` steps), RET-alias/conditional-return stack behavior, RST push, CAL push, bus strobe/address correctness, ready freeze, undefined INR/DCR M no-effect ([formal plan](../plans/formal_plan.md)) |
| SymbiYosys cover | Pass: all cover points reached, including RTc/RFc fetch, injection from HLT, RST under interrupt |
| Yosys generic synthesis and structural check | Pass, zero problems |

The independent model was translated from the downloaded SIMH 8008 implementation, not from the RTL. The real software binary comes from the SCELBI archive. The directed suite checks exact next PC, with no padding to tolerate ambiguous landing positions.

## Review corrections applied (2026-10-23, issue #59)

- **Undefined INR/DCR M (octal 070/071)** indexed one past the register array while still updating flags. The core now commits register writes through a single guarded write port, making the out-of-range write structurally impossible; the encodings retire as NOPs with no flag change, and both a directed test and a formal property pin that behavior.
- **True-sense conditional returns (RTc, octal 2xx family: 0x23/0x2b/0x33/0x3b) decoded as NOPs** — the previous mask fixed opcode bit 5 to zero, so only RFc decoded; the SIMH-derived oracle implements both senses, and the manual defines RTc as `001 c4c3 011`. The mask now reads the sense bit. The defect was invisible to the SCELBAL regression because its single RTc executes not-taken; the directed test now covers both senses.
- **Formal proof scope** was labeled honestly and strengthened: the proof previously checked only strobe mutual exclusion and ready freezing; it now proves the per-opcode-class retirement contract above. The report table previously read "Pass" where the content was structural-only.
- Sequencer rewritten to the 4004's single-write-per-element discipline: next state is computed combinationally and committed once; no blocking locals, no side-effecting tasks inside the clocked block.

Known shared-modeling deviations are documented in the spec (stack wrap depth, undefined INR/DCR M flag behavior in SIMH).

The implementation models the programming interface and synchronous transactions. Original two-phase pins, multiplexed bus timing, analog READY behavior, and board-specific interrupt injection timing remain outside scope; see [the specification](../spec/spec.md).

## Issue #318 P0: address ring (evidence)

Tool versions for these runs (pip-installed, see `scripts/setup_tools.sh`): Verilator 5.48.0 (PyPI wheel), Yosys 0.71 (yowasp), SymbiYosys via yowasp, yosys-abc 1.01 (pyosys wheel), Z3 5.4.1. The numbers in the table above predate these runs and used a different image.

| Check | Command | Result |
|---|---|---|
| Strict lint | `sh scripts/run_lint.sh` | Pass |
| Directed, SCELBAL 200k | `sh scripts/run_sim.sh` | Pass, 200,000 instructions, ring model agrees with the SIMH-derived trace (call depth 5) |
| Ring differential | same script, `tb_ring` | Pass: 52 programs, 481,578 instructions, PC, pointer, A..L, flags, all 8 address registers, output latch, HALT, final memory, 256/256 encodings, both outcomes of every conditional |
| Old-RTL witness | same script, `tb/legacy` | Fails as required (first mismatch at a deep call sequence in program 0) |
| Formal prove (pre-ring, full property set) | `sby -f intel_8008.sby prove` | PASS (abc pdr, about 17 min). Note: in the current .sby the `prove` task defines `FORMAL_SKIP_ALU`, so it omits the ALU result/flags checks |
| Formal cover | `sby -f intel_8008.sby cover` | PASS |
| Synthesis | `sh scripts/run_synth.sh` | Pass |

Before/after exact PC trace, program `nest8` (eight nested CALLs, then returns). PC after each retired instruction:

- ring (this RTL and the manual-derived model): 0100 0200 0300 0400 0500 0600 0700 0800 0802 0703 0705 0603 0605 0503 0505 0403 0405 0303 0305 0203 0205 0103 0105 **0803** 0804 ...
- legacy (separate PC plus eight slots): ... 0103 0105 **0003** 0005 0006

The eighth CALL overwrites the register holding main's PC, so the final RET lands in the callee's code in the ring; the legacy model kept main's return one level too long.

Not done in the P0 slice: native pin-level top and T-state ledger (done in P1 below), strengthened formal properties and mutation controls, system regressions on the ring core. Open hardware-evidence items: the value left in a popped register, INR/DCR M and the other five undefined encodings, power-on state, and multi-byte interrupt jams. All agreement here is oracle agreement, not silicon evidence.

## Issue #318 P1: native pin-level top (evidence)

| Check | Command | Result |
|---|---|---|
| Lint, native top | `sh scripts/run_lint.sh` | Pass (`-Wall`, zero warnings) |
| Synthesis, native top | `sh scripts/run_synth.sh` | Pass |
| Pin-level test | `sh scripts/run_native.sh` (`tb_native`) | Pass: 32 programs, 440,764 states (two phases each), 86,345 reads, 479 writes (one per PCW), 1,340 OUT events, 89,012 WAIT states, 2,161 T1I jams, 1,589 STOPPED states, all eight S codes |
| Native SCELBAL | same, `tb_native_scelbal` | Pass: 200,000 instructions, 3,178,975 clocks, same trace as the functional core (PC, A..L, flags, ring pointer, final memory) |
| SIM8-01 style address path | same, `USE_SIM8=1` | Pass with intel_3205 + four intel_3404 |
| Mutation controls | `sh scripts/run_native_mutants.sh` | 11 of 11 mutants killed (a first run let one survive until interrupt noise was added at non-fetch cycle boundaries) |
| Ledger | `scripts/gen_native.py` | 280 (opcode, outcome) rows; per-opcode totals asserted equal to the manual's state counts; `spec/native_ledger.md` |

Limits: the core RTL gained four combinational sideband outputs (`cyc_type`, `exec_n`, `next_pci`, `next_halt`) for the wrapper. The formal proof and cover were not rerun for this slice (no assertion or state logic changed; they are re-run in the strengthening slice). Expected sequences come from a manual-derived model and a split of state counts per cycle that is an assumption (see spec), so agreement is oracle agreement, not silicon evidence. Not done: formal strengthening with mutation controls, `system/scelbi_8b` and `system/micral_n` regressions.

## Issue #318 completion: gates, audit, systems (evidence)

All gates run through the resumable driver `scripts/run_steps.sh` (Python core `scripts/run_steps.py`). Each step runs under `timeout 6600`, writes `build/logs/<step>.log`, and on success writes `build/state/<step>.done` (command, tool versions, timestamp, log path, hash of the step's inputs) and commits `report/evidence/<step>.md`. A failure or timeout writes `<step>.fail` and is not marked done. A killed driver leaves `<step>.running`; the next launch kills the orphaned process group and reruns that step. Commands: `run [--long]`, `status [--long]`, `reset [STEP]`, `only STEP...`, `list`. Resume after any kill with:

```
sh design/intel_mcs8/intel_8008/scripts/run_steps.sh
```

Kill test: the driver was killed with SIGKILL during `sim` (`timeout -s KILL 45`). `status` then showed `lint` done and `sim` pending, and the relaunch skipped `lint`, reran `sim` and continued. In this sandbox, background processes do not outlive one tool call (30 minutes at most), so every step was sized to fit in that window, which is stricter than the 2-hour limit.

Tools (pip-installed by `scripts/setup_tools.sh`): Verilator 5.48.0 PyPI wheel (reports 5.49), Yosys 0.71 (yowasp) with SymbiYosys, yosys-abc 1.01 (pyosys wheel), Z3 5.4.1, Yices 2.6.5 (`yices-solver`, added because z3 did not finish native cover step 16 in 25 minutes while yices covers all seven points in 4 s), Python 3.11.15.

| Step | Command (repo root) | Result | Time |
|---|---|---|---|
| lint | `sh design/intel_mcs8/intel_8008/scripts/run_lint.sh` | PASS, `-Wall`, core and native | 0 s |
| sim | `.../scripts/run_sim.sh` | PASS: directed exact-PC; SCELBAL 200,000 instructions (396,409 reads, 63 writes, 475 inputs, 637 outputs) with opcode histogram `build/scelbal_opcount.txt`; ring differential 52 programs / 481,578 instructions; legacy witness fails (MISMATCH program 0 instruction 655); opcode ledger 256/256; native pin test 32 programs / 440,764 states; native SCELBAL 200,000 instructions / 3,178,975 clocks, plain and SIM8-01 path; 11 of 11 native mutants killed | 82 s |
| int_audit | `.../scripts/run_int_audit.sh` | PASS, 100 checks | 6 s |
| formal_core_g1g2 | `cd formal && sby -j 2 -f intel_8008.sby prove_g1 prove_g2` | PASS (PDR) | 23 s |
| formal_core_g3 | `sby -j 16 -f intel_8008.sby g3c0h0 ... g3c3h3` | 16 of 16 PASS (PDR) | 856 s |
| formal_core_alu_logic | `sby -j 8 -f intel_8008.sby alu8 a4s0..a4s6 a5s0 a6s0..a6s6` | 16 of 16 PASS (PDR) | 581 s |
| formal_core_cover | `sby -f intel_8008.sby cover` | PASS, all covers | 46 s |
| formal_core_bmc | `sby -f intel_8008.sby bmc` | PASS, depth 16, all properties incl. ALU | 76 s |
| formal_native_prove | `sby -f intel_8008_native.sby prove` | PASS (PDR, core stub) | 0 s |
| formal_native_cover | `sby -f intel_8008_native.sby cover` | PASS, 7 of 7 (yices) | 4 s |
| formal_native_bmc | `sby -f intel_8008_native.sby bmc` | PASS, depth 30, real core | 30 s |
| formal_mutants | `.../scripts/run_formal_mutants.sh` | 15 of 15 mutants FAIL as required (abc bmc3 counterexample in frames 2 to 4 for flag_suppress, ring_depth_ret, phase_sync_alter) | 9 s |
| synth | `.../scripts/run_synth.sh` | PASS, `check -assert`, core and native | 4 s |
| scelbi_8b | `SCELBI_TEST_PORT=18080 sh system/scelbi_8b/scripts/run_all.sh` | PASS: SCELBAL boot, scripted Shooting Stars to a win (160,615,272 instructions), LET=0/1, paper tape, `compare_oracle.py` 1,465,000 instructions and 199 console bytes identical, HTTP backend; native 8008 behind `intel_8008_bus`, clock budgets x10 | 1012 s |
| micral_n | `MICRAL_TEST_PORT=18081 sh system/micral_n/scripts/run_all.sh` | PASS: MO5 I/O and memory programs, panel controls, MIC-01 monitor boot, HTTP backend; native 8008 behind `intel_8008_bus`, adds `tb_poke` | 31 s |
| formal_alu_* (LONG) | `run_steps.sh run --long` | Not closed: 41 adder and XOR r partitions ran 25 minutes without a verdict | deferred |

Port note: 8080 is held by the sandbox host, so the system backend tests now read `SCELBI_TEST_PORT` / `MICRAL_TEST_PORT` (default 8080, unchanged behavior elsewhere).

Core instantiated by each system: `system/scelbi_8b/src/scelbi_8b.sv` and `system/micral_n/src/micral_n.sv` instantiate `intel_8008_bus` (`board/intel_8008_bus.sv`), which wraps `intel_8008_native`. The bus module latches the low address in T1/T1I and the high address plus cycle code in T2, decodes memory read, I/O read, I/O write and memory write, and drives D0-D7 in T3 reads. Its read, write and `commit` strobes are single-clock pulses at the end of T3. Boards start at T1 with PC 0 (`BOOT_STOPPED=0`), tie INTERRUPT low, and take READY from the panel enable (sampled at the end of T2). A host POKE is held one clock and lands on the first clock without a CPU store, so it cannot swallow an in-flight store (`tb_poke`, whose mutant with the old single-port priority fails).

Board regression on the native top (this run): SCELBI 8B `run_sim.sh` (Shooting Stars to a win, LET=0/1, calculator) passes with testbench clock budgets multiplied by `CLK_X = 10`; `run_ptr.sh` passes; `compare_oracle.py` still matches 1,465,000 instructions and 199 console bytes exactly (idle window counted in retired instructions instead of clocks); Micral N `run_sim.sh` passes (MO5 I/O and memory programs, panel cycle step to `cycle_count`, TRAP, SUB, INIT, POKE, MIC-01 monitor, `tb_poke`); both HTTP backend tests pass. Host simulators: bus lamps hold the type of the last completed cycle, `address` shows that cycle's address (it lags `pc` by one fetch), and PAUSE and POKE first park the CPU in WAIT (`cpu_parked`) so a paused POKE cannot commit an extra cycle (before the fix, 10 of 40 PAUSE-then-POKE runs advanced `cycle_count`; after, 0 of 40). The longest instruction in the Micral panel program takes 22 clocks; the host `STEP` bound is 64 clocks and `CYCLE` stops at the cycle counter (bound 32 clocks).

Native timing trace (after; there is no before, the functional core has one-clock transactions). Program 0 of `tb_native` from reset, state then driven D byte:

```
STOP T1I=00 T2=00 T3 T4 T5 T1=00 T2=00 WAIT WAIT WAIT T3 T4 T5 T1=01 T2=00 T3 T4 T5
T1=02 T2=00 WAIT T3 T4 T5 T1=03 T2=00 T3 T4 T5 T1=04 T2=00 WAIT WAIT WAIT T3 T1=ff T2=51 T3 T1=05
```

The before/after exact-PC trace and the old-RTL failing witness are in the P0 section above.

### Done versus deferred

Done: address ring and legacy witness; native pin-level top; interrupt/reset audit; core formal split into G1..G3 plus 16 ALU partitions (all PASS); native prove/cover/bmc; 15 formal and 11 simulation mutants killed; synthesis; SCELBAL 200k with histogram; SCELBI 8B and Micral N regressions; resumable driver.

Deferred, with reasons:

- Unbounded PDR for ADD, ADC, SUB, SBB, CP and XOR with a register source (41 partitions, steps `formal_alu_a0`, `a1`, `a2`, `a3`, `a5`, `a7` (one per opcode, each resumable on its own)): no verdict within a 25-minute window. Plain k-induction is not inductive for this group. Bounded evidence: `bmc` depth 16 and the 256-encoding ring differential. Run with `sh scripts/run_formal.sh long` or `run_steps.sh only formal_alu_*` on a machine with a 2-hour budget.
- Board bus path: the boards use behavioral latches in `intel_8008_bus`, not the 3205/3404 models used in the `USE_SIM8` run of `tb_native_scelbal`. Boards never assert INTERRUPT and never insert wait states mid-cycle except through the panel enable, so T1I and board-level WAIT with firmware are not exercised.
- Physical oracle or hardware captures (`scripts/run_all.sh hardware` exits 2): no logic-analyzer or silicon traces are available. All agreement above is model agreement.
- Unresolved assumptions A1..A8 in the spec assumption ledger, including INR/DCR M (octal 070/071), which stays provisional.
