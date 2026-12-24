# Verification report: AMD-K6

Interim report of 24 December 2026, for steps 1 to 3 of the
[plan](../plans/implementation_plan.md): the instruction decoder; the integer core of
scheduler, units X and Y, branch unit and registers; and the caches, TLBs, load and
store units, store queue and memory control.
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

## Caches, TLBs, load and store path

The whole core runs with a memory that answers after random delays, snoops, and pages of
all kinds. After each instruction the registers and flags are compared with Unicorn's, at the end
all of memory, including the A and D bits.

| Check | Result |
| --- | --- |
| Random programs with paging, faults, user mode, segment bases, uncached and write-through pages, snoops | PASS, 1,000 programs, 15,892 instructions, 275 page faults, 4 of them of fetches |
| Programs that write into the code that follows, also through a second mapping | PASS, 1,000 programs, 27,215 instructions, 24,253 detections |
| Programs that replace many cache lines | PASS, 333 programs, 43,676 instructions |
| Directed rules: bus requests, line states, TLB, faults, order, SMC, clocks of OPT table 13 | PASS, 192 rules |
| Proofs of the store queue, TLBs, cache tags and states, and order of stores in the scheduler ([plan](../plans/formal_plan.md)) | PASS, by induction, covers reached; caches and TLBs with fewer sets |

The numbers are of seed 1. All simulation parts, those of the decoder and the integer core
included, also pass with seed 5, and the random programs of this section with 13, 51 to 55.

Lint passes. Yosys synthesizes all units and the core without latches. On the two cache
arrays, and on the core that contains them, its `check` pass does not finish; there `scc` looks
for combinational loops and finds none.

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

In step 3:

- **Self-modifying code** stopped the core when the store shared a group with another
  store or a load: both were blocked as if they were behind it.
- The **first half of a split store** was not compared with younger code.
- A quadword that arrived in the clock in which a **store to its line** committed was decoded with the old bytes.
- Fetching **walked the page tables** with paging off, and twice for one miss.
- An instruction for the ROM **lost its prefixes** if it had to wait. Random programs found this only with
  a new seed; it has a directed rule now. The same error was in the test bench of step 2.
- A page table entry that another bus master takes away during the locked update left LOCK#
  without its write. Found by reading, while a planted fault was examined (A22).

## Planted faults

Decoder: 12, all found after tests were added for four. Integer core: 16. One
changed nothing that can be observed, and the redundant register that it affected was removed.
Of the other 15 simulation found 13; it finds all 15 since tight sequences of partial
writes, forwarding and faults were added. The proofs were run on the six faults in their scope and
found five; for the sixth, a lost result, a property was missing. With it they find all six.

Caches and memory path: 71. The first tests found 49. Two of the other 22 changed nothing that can be
observed: they showed conditions that were not needed, because the memory control takes stores first
anyway; these were removed. For the other 20 there were no tests. Most were rules that random programs
hit too rarely: INVLPG in the second way, a cache cleared by INVD, the unused half of a replaced sector,
a load of the second half of a split store. With the added rules all 69 are found.

The proofs were run on 22 of these faults and find 19, four of them only after properties were
added to the cache and queue proofs. The other three are in the scheduler: that it
notices each store to younger code, and keeps what follows from going on. Only simulation covers that.

## Limits

- No bus unit: the test bench has a simple port to memory in place of the pins. Clocks
  of misses therefore mean nothing yet.
- Restrictions of the random programs of step 3: 16 Mbytes of memory; control registers
  do not change during a program; what assumption A18 allows is recognized and ends
  the comparison; an A bit is not compared for a page that was fetched, nor
  for one read by a read-modify-write that then faults, because Unicorn differs there.
- Never seen in random programs, only in rules: page tables that are in the data cache.
- No microcode. Instructions that need the ROM end a test program. Their operations are only
  tested as groups written for the test.
- Code segment limits, protection, interrupts and traps are not there.
- MMX and x87 operations pass the scheduler as finished operations.
- Not proven: that the scheduler can never stop. The deadlocks above were found by simulation.
- Clocks are compared with AMD's three samples only. SCH describes the design
  before production; where it is silent the rule is marked as an assumption (A6 to A8).
- For x87 and MMX instructions only type and number of the decoded operations are checked.
