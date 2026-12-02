# Formal Verification Plan: intel_8008

## Overview

Prove, for all opcode encodings and all reachable start states, the
instruction-boundary contract between the core and its memory/I/O environment:
retirement behavior per opcode class, stack discipline, bus strobe and address
correctness, and the documented no-effects of undefined encodings. Deep ISA
semantics are anchored by the SCELBAL regression (see
[the test plan](testplan.md)); the formal suite pins the control contract for
every encoding, including ones real software never executes.

## Scope

1. **Retirement contract per opcode class.** At every `retire` pulse, with the
   instruction's accept-time PC/SP/interrupt shadow (`f_pc`/`f_sp`/`f_int`):
   - class 0 (one byte: moves, register ALU, INR/DCR, rotates, INP/OUT, HLT,
     undefined NOPs): PC advances by one (or not, for an injected opcode), SP
     unchanged;
   - class 1 (two bytes: LdI, immediate ALU, LMI): PC advances by two total,
     SP unchanged;
   - class 2 (return family and RST): RET aliases pop unconditionally
     (`PC = stack[SP-1]`, `SP = SP-1`); RFc/RTc pop only when opcode bit 5
     matches the selected flag, else fall through; RST sets
     `PC = {000, vector, 000}`, `SP = SP+1`, and `stack[old SP] = return PC`
     (the un-advanced PC under interrupt);
   - class 3 (JMP/CAL and memory-cycle instructions): taken jumps land on the
     latched target, taken calls additionally push the third-byte successor
     address; not-taken branches advance by three; LdM/LMr/ALU-with-M retire
     with one byte advanced.
2. **Undefined INR/DCR M (octal 070/071)**: retirement advances the PC but
   leaves flags and the whole register file unchanged (review F1 fix).
3. **Bus protocol**: strobe mutual exclusion; per-state address/port selection
   (`mem_addr = PC` for fetch states, `{H[5:0], L}` for memory states,
   `io_port = op[5:1]` for I/O states); MEM_W data = immediate for LMI,
   source register otherwise; register write port stays in bounds.
4. **Ready freeze**: with `ready=0` the entire architectural state (PC, SP,
   opcode, state, flags, registers) holds.
5. **Reset**: first-cycle reset assumption keeps proofs non-vacuous; the RTL
   reset values are exercised by the simulation regressions.

## Non-Vacuity (cover)

Cover reaches: retirement, memory write, I/O write; HLT fetch; INR M and
DCR M fetch (the undefined encodings); RTc and RFc fetch (both return senses);
JMP/CAL fetch; instruction injection from HLT; and RST under interrupt.

## Method

All properties live in `` `ifdef FORMAL `` inside `intel_8008.sv` and run via
`scripts/run_formal.sh` (SymbiYosys, `abc pdr` for prove, `smtbmc z3` for
cover, depth 20/12; see "Proof partitioning" below for the task split). The shadow registers latch at the opcode-accept cycle so
every retire-pulse assertion compares the committed state against accept-time
expectations.

## Proof partitioning and pin-level properties (issue #318)

The undivided `prove` task did not finish in 28 minutes on the strengthened property set, so `formal/intel_8008.sby` splits it into an ordered assume-guarantee chain (macros `F_G1`..`F_G3` in `intel_8008.sv`). Task n asserts group n, assumes only groups proven by earlier tasks and drops later groups, so the chain is not circular:

| Task(s) | Group | Assumes | Result |
|---|---|---|---|
| `prove_g1` | G1: strobe exclusion, address/port per state, write-port bound, READY freeze | none | PASS (PDR) |
| `prove_g2` | G2: address ring invariant (only the departing and arriving registers change, pointer moves by at most one), 14-bit PC increment and 3FFFh wrap | G1 | PASS (PDR) |
| `g3c<k>h<h>` (16) | G3: retirement contract and INR/DCR M NOP, partitioned by opcode class k and op[7:6] h | G1, G2 | 16 of 16 PASS (PDR) |
| `prove` (note) | Defines `FORMAL_SKIP_ALU`: no ALU result/flags checks, so a PASS is not a full proof | G1..G3 | PASS |
| `alu8`, `a4s*`, `a5s0`, `a6s*` | Register ALU result and flags for AND, OR (each source), XOR A, and INR/DCR r | G1..G3 | 16 of 16 PASS (PDR) |
| `a0..a3s*`, `a7s*`, `a5s1..a5s6` (41) | Register ALU result and flags for ADD, ADC, SUB, SBB, CP, XOR r | G1..G3 | LONG: not closed in a 25-minute window; covered by `bmc` (depth 16) and the 256-encoding simulation differential |
| `bmc` | every core property, including the full ALU group | none | PASS (abc bmc3, depth 16) |

Native top (`formal/intel_8008_native.sby`, `-D FORMAL_NATIVE`): two-clock states with SYNC in phase 0, CPU drives D0-D7 only in T1/T1I/T2 and the PCW T3 (no simultaneous drivers), T2 cycle code, T1I only for fetches, exactly one core commit per machine cycle (no lost or duplicate transfer), WAIT holds the state machine and the architectural state, STOPPED left only by INTERRUPT into T1I, interrupt honoured at the next instruction boundary, bounded liveness (a commit within 12 clocks with READY high). `prove` uses a free core stub (`intel_8008_stub.sv`), `bmc` (depth 30) and `cover` (depth 40, yices) the real core. All seven covers are reached, including a WAIT run, a PCW T3, T5, T1I from STOPPED and from running, and HLT into STOPPED.

Negative controls (`scripts/run_formal_mutants.sh`): 15 RTL mutants (ring depth, ring push lost, pointer skip, CAL return address, PC skip, flag suppress, carry suppress, READY ignored, SYNC phase altered, commit twice per cycle, WAIT ignored, T3 bus contention, interrupt mid-instruction, deaf STOPPED, interrupt dropped). Each must produce an abc bmc3 counterexample; 15 of 15 do.
