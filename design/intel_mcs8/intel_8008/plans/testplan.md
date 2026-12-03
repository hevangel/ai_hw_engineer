# Test Plan: intel_8008

## Overview

Two complementary regressions verify the core: a directed exact-PC test
(`tb/tb_top.sv`) that pins every instruction's post-state, and a
200,000-instruction comparison against authentic SCELBAL object code using an
oracle derived from SIMH (`tb/tb_scelbal.sv`, vectors from
`scripts/make_scelbal_vectors.py`).

A UVM environment is deliberately not used, for the same rationale accepted
for the Intel 4004 design: the core has one clocked protocol and no register
interface, so a procedural bench with a reference model gives strictly
stronger checking per line of code.

## Reference Model

The oracle in `scripts/make_scelbal_vectors.py` is a translation of the
downloaded SIMH i8008 model (`references/simh_i8008.c`), not of the RTL. The
translation was written from SIMH's source, so RTL-vs-oracle agreement checks
the RTL against an external artifact. Two modeling choices are shared rather
than independently confirmed and are recorded in the spec as assumptions:

- stack wrap depth (eight entries beside a separate PC, wrapping one level
  later than the historical part);
- undefined INR/DCR M encodings (SIMH updates flags, the spec models a full
  NOP; the oracle follows the spec so the vector comparison stays exact).

## Directed Regression (tb_top)

Loads a fixed program and steps one instruction at a time, asserting the
exact post-instruction PC, accumulator, flags, memory writes, I/O port, and
halt behavior. No landing pads: an unexpected PC is a failure. Coverage:

- LAI/ADI/LBI/LAB/INB/LHI/LLI/LMI/LAM/CPI immediate and register ALU, with
  flag checks (ADI sign, CPI zero);
- memory write via LMI to an explicit address, verified by content and count;
- conditional jump (JTZ) taken, CAL/RET round trip, RLC carry, OUT port
  data;
- HLT entry and wake: RST 7 injected from HLT returns to the byte after the
  halted HLT and re-halts;
- RST 6 service rounds covering the undefined INR M/DCR M encodings (octal
  070/071): exact PC advance, unchanged flags, unchanged registers;
- conditional returns RFZ/RTZ in both senses (fall-through and return), with
  the flag state driven two ways (inherited zero=1, then CPI-driven zero=0);
- ALU with memory (ADM, CPM) against an LMI-written location;
- conditional calls CFc/CTc taken and not-taken.

## Real-Software Regression (tb_scelbal)

`make_scelbal_vectors.py` loads the authentic SCELBI SCELBAL binary at
0x0040 and runs the SIMH-derived oracle for exactly 200,000 instructions,
emitting per-instruction expected state (PC, all seven registers, four flags,
stack depth) and final memory. The testbench replays the same image through
the RTL and compares every instruction's full state and every final memory
byte. Measured profile: 396,409 memory reads, 63 memory writes, 475 input and
637 output transfers; all inputs return zero because the bench ties
`io_data_i` low, so the run spends most of its time in console-poll loops.

The script also emits `scelbal_opcount.txt` and a family coverage report
(review F3): the trace covers 15 of the 19 defined opcode families organically.
HLT, ALU-with-memory, conditional CAL, and RST are absent from the trace; the
directed regression covers all four, and `--strict-coverage` fails the vector
generation if the authentic-software coverage ever loses a family it had.
Feeding scripted console input so SCELBAL parses and runs a BASIC program
would deepen the trace further and remains future work.

## In Scope / Out of Scope

- In scope: the programming model (ISA, flags, stack, interrupts), the
  synchronous memory/I/O transaction protocol, reset behavior, ready
  freezing.
- Out of scope: original pin timing, READY analog behavior, and
  board-specific interrupt-acknowledge cycles; see the spec's assumptions.

## Exit Criteria

- Strict Verilator lint passes with zero warnings.
- Both regressions pass with the exact-check discipline above.
- SymbiYosys proves the properties in `formal_plan.md` and cover reaches
  every listed cover point.
- Opcode family coverage is reported and the union of directed plus
  authentic-software families is complete (19/19).


## Address-ring differential (tb_ring, issue #318)

`scripts/ref_ring.py` is an independent model written from the manual's octal
opcode matrix and the eight-register address ring (no shared code with the
SIMH-derived oracle or the RTL). `ref_ring.py gen` produces 52 programs
(about 481k instructions): 24 random-byte programs in six call/return/jump
mixes with about 2 percent random single-byte interrupt jams and forced wake
from HLT, plus directed programs: nested call chains of depth 1..12, 15, 16,
17 and 24, RET underflow, RST chain and spiral, 3FFFh wrap for calls,
immediates and jump operands, and interrupts at nesting depth 0, 3, 6, 7, 8,
9. `tb/tb_ring.sv` compares, after every retirement, PC, ring pointer, A..L,
flags, all eight address registers, the output latch and HALT state, and the
entire memory image at program end. The generator fails unless all 256
encodings execute and every conditional encoding executes both outcomes
(`spec/opcode_ledger.md`).

Witness: `tb/legacy/intel_8008_legacy_stack.sv` is the pre-fix RTL. `run_sim.sh`
builds `tb_ring` against it with the slot comparison masked (software-visible
state only) and requires failure; the first mismatch is a wrong PC after a
deep call/return sequence. `ref_ring.py scelbal` checks that the ring model
matches the SIMH-derived SCELBAL trace for 200,000 instructions (call depth 5).
Oracle agreement is not hardware evidence; the popped-register value and INR/DCR M
remain open items in the spec.

## Native pin-level regression (issue #318 P1)

- `scripts/gen_native.py` runs the manual-derived `ref_ring.Machine` plus its own cycle/T-state decomposition (octal opcode decode, manual state counts asserted per opcode and branch outcome) to emit, for 32 programs (4 random soups, 28 directed incl. 3FFFh wrap and nested calls), a per-state expected sequence (S2-S0, D drive, D value), READY/INTERRUPT stimulus with noise and wait states 0 to 3, jam opcodes, OUT events and final memory.
- `tb/tb_native.sv` compares every state in both phases (S, SYNC, D drive/value), checks no bus contention in T3 reads, exactly one write per PCW, OUT events and final memory.
- `tb/tb_native_scelbal.sv` runs 200,000 SCELBAL instructions on the native top, with and without the 3205/3404 address path.
- `scripts/run_native_mutants.sh`: 11 RTL mutants (READY ignored, no WAIT hold, interrupt at non-fetch boundary, STOPPED wake, SYNC phase, LMr/conditional-return/not-taken-jump state counts, late write drive, cycle-code swap, read contention); all must be killed.

## Interrupt/reset audit and resumable flow (issue #318)

- `tb/tb_int_audit.sv` via `scripts/run_int_audit.sh`: the cases listed in the spec section "Interrupt and reset audit of the native top" (reset, RST at all eight vectors, HLT wake, WAIT during the jam, interrupt during a two-cycle instruction, held request, reset while running). Exit criterion: 100 of 100 checks pass.
- System regressions on the native top (through `board/intel_8008_bus.sv`): `system/scelbi_8b/scripts/run_all.sh` (SCELBAL boot, scripted Shooting Stars session to a win, LET variants, paper-tape reader, 1,465,000-instruction comparison with the SIMH-based oracle in `compare_oracle.py`, HTTP backend) and `system/micral_n/scripts/run_all.sh` (MO5 I/O and memory programs, panel controls, MIC-01 monitor boot, HTTP backend). Both systems instantiate `intel_8008_bus`, which wraps `intel_8008_native`; testbench clock budgets are scaled by `CLK_X`.
- `scripts/run_steps.sh` runs every gate as a resumable step (see the final report). `scripts/run_all.sh long` calls it.
