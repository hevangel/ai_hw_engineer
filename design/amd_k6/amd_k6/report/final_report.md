# Verification report: AMD-K6

Interim report of 24 December 2026, for steps 1 and 2 of the
[plan](../plans/implementation_plan.md): the instruction decoder, and the
integer core of scheduler, units X and Y, branch unit and registers.
Command: `scripts/run_all.sh`.

## Decoder

| Check | Result |
| --- | --- |
| Decode type, operations and length of the data sheet's 802 opcode rows, 24,020 encodings | PASS, with the corrections C4, C5 and C7 to C10 of the specification |
| Length of all opcodes in 16- and 32-bit code with size prefixes, against Capstone | PASS, 31,162 instructions |
| Random programs: the decoded operations, run by an interpreter, against Unicorn (registers, flags, stores, branch target) | PASS, 3,000 programs, 53,397 instructions in 48,280 clocks with 5,117 pairs |
| Pairing, prefix, line-end, LOCK and exception cases | PASS, 70 cases |
| Values passed to the microcode | PASS, 16 cases |

## Integer core

| Check | Result |
| --- | --- |
| AMD's sample code (OPT tables 2 to 4): each of 28 operations in each clock | PASS. In table 4 two operations differ from the print, which contradicts itself there (C11). Table 5 is MMX |
| Random x86 programs through decoder and core against Unicorn: registers, flags, stores, addresses after every retired group; branches predicted at random; stalls of code and memory; faults, which must leave no trace | PASS, 3,000 programs, 50,419 instructions, 1,199 faults |
| Shifts, rotates, multiply, divide, decimal, conditional moves in the units, against Unicorn | PASS, 13,400 instructions, 223 divide errors |
| Random groups of operations with scratch registers, wrong branches and special registers, against the interpreter | PASS, 3,000 programs, 104,663 groups, 5,856 wrong branches |
| Proofs of operand delivery, issue, renaming and in-order retirement ([plan](../plans/formal_plan.md)) | PASS, by induction, covers reached |

All simulation parts also pass with seed 2. Lint and Yosys synthesis pass, without latches.

## What the tests found

Besides wrong operations in unit X (shift by 0, flags of DAA) these were
errors of design:

- **Three deadlocks.** An operation that needs bytes of two writers waits for the
  register file. Registers were first written only when a whole group retired;
  but the writer can be in the same group, or the reader can be what a branch in row 4
  waits for. AMD's scheduler patent, found while looking for the cause, writes
  each result by itself and also from row 4, and this is now built that way. The third
  came from a fault in front of such a branch (A8).
- **POP to memory** changed ESP before a store that can fault. The operations now have AMD's printed order.
- A **fault address** without the prefixes of the instruction before it.
- A load could miss the data of a queued store if a younger store had a fault.

## Planted faults

Decoder: 12, all found after tests were added for four. Integer core: 16. One
changed nothing that can be observed, and the redundant register that it affected was removed.
Of the other 15 simulation found 13; it finds all 15 since tight sequences of partial
writes, forwarding and faults were added. The proofs were run on the six faults in their scope and
found five; for the sixth, a lost result, a property was missing. With it they find all six.

## Limits

- No caches, TLBs, store queue or bus: the test bench stands in for them. Its
  memory model decides how long a load takes.
- No microcode. Instructions that need the ROM end a test program. Their operations are only
  tested as groups written for the test.
- Code segment limits, protection, interrupts and traps are not there.
- MMX and x87 operations pass the scheduler as finished operations.
- Not proven: that the scheduler can never stop. The deadlocks above were found by simulation.
- Clocks are compared with AMD's three samples only. SCH describes the design
  before production; where it is silent the rule is marked as an assumption (A6 to A8).
- For x87 and MMX instructions only type and number of the decoded operations are checked.
