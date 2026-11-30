# Intel 8008 verification report

Environment: `ai-hw-engineer:latest`, Verilator 5.052, Yosys, SymbiYosys.

| Check | Result |
|---|---|
| `verilator --lint-only -Wall` | Pass, zero warnings |
| Directed exact-PC regression | Pass: ALU (register, immediate, memory), memory, conditional jumps/calls/returns in both senses, call/return, I/O, HLT entry/wake/re-halt, interrupt RST, undefined INR/DCR M NOP |
| Authentic SCELBAL versus independent SIMH-derived oracle | Pass: 200,000 retired instructions; 396,409 reads, 63 writes, 475 inputs, 637 outputs; full register/flag/PC/stack and final memory agreement |
| Opcode-family coverage | 15/19 families from authentic SCELBAL; union with directed tests 19/19 (see [coverage report](coverage_report.md)) |
| SymbiYosys PDR safety proof | Pass: retirement contract per opcode class, RET-alias/conditional-return stack behavior, RST push, CAL push, bus strobe/address correctness, ready freeze, undefined INR/DCR M no-effect ([formal plan](../plans/formal_plan.md)) |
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
| Formal prove | `sby -f intel_8008.sby prove` | PASS (abc pdr, about 17 min) |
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
