# Verification report: AMD Athlon Model 1

Interim report of 2 January 2027, for steps 1 to 8a of the [plan](../plans/implementation_plan.md): the decoders, from a
window of 16 bytes with predecode bits to lines of three MacroOps (specification section 7), the integer core that
executes these lines out of order (section 8), loads and stores with caches, translation, memory types and L2 (section 9),
the system bus (sections 5 and 9.10),
the microcode for all integer instructions in real mode (sections 8.5 to 8.9), and protected mode with levels, gates,
tasks, V86 mode and fast system calls (section 8.10), and interrupts, debugging, SMM, CPUID, MSRs, counters, machine check and
LOCK (sections 8.14 to 8.17 and 9.11), and the floating-point unit alone (section 13).

Commands, from the design folder: `scripts/run_all.sh` (lint, proofs, simulation, synthesis), and
`python3 tb/debug/planted_2.py` to `planted_10.py` for the planted faults. `run_all.sh` ends with `scripts/run_bios.sh`, which needs a video BIOS. `SEED` and `COUNT` change the random programs.

# Step 2: decoders

## Simulation

The tests drive the predecoder and the pipeline together. Seed 1, 2,000 programs:

| Test | Reference | Result |
| --- | --- | --- |
| `table`: every row of OPT tables 19 to 24: path, floating-point pipe, length, entry point of vector-path instructions | The printed tables, read by script; misprints in specification 7.3 | PASS, 964 rows, 19,280 instructions, all 154 entry points |
| `map`: which encodings are defined, and their length | Capstone | PASS, 128,000 encodings |
| `integer`: the MacroOps, run by an interpreter that knows no x86: registers, flags, memory, stack | Unicorn | PASS, 7,519 instructions, 36 operations |
| `x87`: MacroOps with values and stack | Unicorn | PASS, 1,999 instructions |
| `x87`, second part: registers and memory operands of MMX and 3DNow! | Capstone | PASS, 1,810 instructions, 84 operations |
| `rate`: mixes of lengths of up to 16 bytes for three instructions; orders of direct and vector path | Specification 7.2 | PASS, 560 mixes at three per clock, 28 orders |
| `stream`: random sequences with stalls, wrong predecode bits, wrong predictions and late flushes: each instruction once, in order, as if alone | The same instruction alone | PASS, 42,767 instructions, 9,128 full lines, 1,603 redos |
| `rules`: fetch faults, 15-byte limit, LOCK, EM, TS and MP, missing end bits | Specification | PASS, 417 fetch faults |

Ten more seeds (101 to 110) of all tests with 2,000 programs each: PASS, 444,418 instructions in `stream`. Several seeds first failed in
`stream`, all through errors of the test (section "Defects").

## Proofs

By induction, with all inputs free except for the stated contract. Every cover is reached.

| Module | Shown | Assumed |
| --- | --- | --- |
| `k7_scan` | The pieces that leave are the bytes of the windows, once and in order, with at most three ends each | Windows follow each other, or a predicted target |
| `k7_align1` | Instructions leave once and in order; each byte is the one at its address; an end bit is at the end and nowhere else; a vector-path instruction leaves alone | What `k7_scan` shows, by the same functions in `k7_pkg.sv` |

After wrong end bits (`lost`) the proof of `k7_align1` says nothing until the flush. This case is covered by simulation. That the
bits are right is not assumed: ALIGN2 checks them, and simulation shows that wrong ones give a redo and never a wrong MacroOp.

## Planted faults

25 of 25 found. The script first requires that the unchanged design passes.

## Lint and synthesis

Verilator `-Wall` without warnings (unused signals and parameters and empty pins are not reported). Yosys finds no latches or loops.
Generic gates, one unit each: predecode 6,606, scan 3,891, align1 9,413, align2 3,376, early decode 1,686, entry points 1,650.
The pipeline as a whole is only mapped to generic cells. No timing was looked at.

## Defects found on the way

| Found by | Defect |
| --- | --- |
| Proof | ALIGN1 accepted an instruction of more than 15 bytes when end bits were missing; its 4-bit length wrapped, so the check in ALIGN2 could have been given a wrong length |
| `rules` | A fetch fault in a window of its own left a gap in ALIGN1's bytes and caused endless redos. The mark now travels with the bytes before it |
| `rate` | SCAN split a quadword behind its third end even without a fourth |
| `stream` | Constant, displacement and index fields showed bytes of the next instruction when unused |
| Ten seeds | Two errors of the test `stream`, none of the design. It did not know that a random prediction backwards on a real branch is an endless loop, nor that a line may hold two taken branches. The rule for the second case was missing in the specification and is now in 7.2, with a test of its own |
| Planted faults | Six were not found at first. The tests lacked: predecode bits right for every table row, predictions inside an instruction or on one that is no branch, a fault behind an instruction without its end bit, and a flush that comes late |

## Limits

- MMX and 3DNow! operations are compared by operands, not by results. Those follow with the units (steps 8 and 9).
- For vector-path instructions only the entry point and the values passed on are checked. The microcode is step 7.
- The branch kind that the predecoder reports is not tested. Its user is the branch predictor, step 10.
- Predecode bits and the redo are visible to nobody outside, so their exact form is ours (A12).
- Unicorn's FPREM1 leaves ST(0) unchanged if its exponent is the smaller one. A real processor gives fprem1(54, 104) = -50.
  The test avoids such operands.
- Paths come from OPT revision J. Revision D, which knows only Model 1, agrees in every path and pipe.

# Step 3: integer core

`k7_int`: dispatch, future file, a reorder buffer of 24 lines of three, three queues of six with their execution and address
units, and the multiplier. In the bench it sits behind the real decoders. The fetch and the load/store unit are C++
(`tb/core.cpp`): two accesses per clock, a hit in three clocks, random misses, late stores, faults, wrong predictions of every kind.

## Simulation of step 3

| Test | Reference | Result |
| --- | --- | --- |
| `tables`: OPT tables 7 and 8, each letter in its clock | The printed tables. Table 8 contradicts itself in one place (specification 8.2); tested as printed with another register, and with the printed one | PASS, 3 sequences of 8 |
| `latency`: every direct-path integer row of OPT tables 19 to 24, with 32 and 16 bits, and the first clock of a dependent instruction | The latency column of OPT; MOV to 8 or 16 bits from memory as FOG measured | PASS, 594 forms |
| `throughput`: lines that keep one resource busy: three operations, two loads, two addresses, chains, one multiplication per clock | Specification 8.2 | PASS, 15 kinds |
| `random`, `misses`, `faults`, `real`: random programs with loops, branches, multiplications and addresses that overlap | Unicorn: registers, defined flags, EIP and writes, after each line that retires | PASS, seed 1, 4 times 2,000 programs, 1,034,494 instructions, 1,354 faults |

Ten new seeds (301 to 310), each with 700 programs in each of the four parts and all latencies: PASS, 3,653,482 instructions, 4,726 faults.

The four random parts together must reach 23 situations, or they fail: the reorder buffer, each queue and LS1 full, a wrong branch
in each place, two in one clock, one together with a fault, each kind of operation started with the data of a miss, a removed
multiplication, and others (`SEEN` in `tb/test_core.py`). Real mode runs with segment bases.

## Proofs of step 3

By induction, with three lines and three registers instead of 24. The bench checks in every clock that what the proofs assume holds.

| Module | Shown |
| --- | --- |
| `k7_icu` | A MacroOp retires only when it is complete, in program order, once, never after its removal, and never past a fault or in the clock that removes it. A complete line does not wait |
| `k7_ffile` | A reader gets the value of the youngest older writer, or its name; the same for each flag. After recovery the values are those of the architectural file |
| `k7_isched` | Each operation starts once, or again after a miss; all its operands are there and are the right ones; exactly one ready operation starts, and none that is older is ready |

## Planted faults of step 3

28 of 28 found. The first run missed some. The reasons were gaps in the checks, since closed: no program read flags across a wrong
branch; no store completed late; no 16-bit jump had a target register with a used upper half; and the proof did not
mention the clock in which a wrong branch removes things.

## Lint and synthesis of step 3

No warnings, latches or loops. Generic gates: one queue 31,268, future file 31,834, execution unit 5,303, address unit 1,273,
dispatch 623. The multiplier, the ICU and the whole are only mapped to generic cells.

## Defects found on the way in step 3

| Found by | Defect |
| --- | --- |
| Random programs | An 8-bit operation of AH, CH, DH or BH with a constant used bits 15 to 8 of the constant |
| Check of the bench at retirement | An instruction that loads, computes and stores counted as complete with its load; its store could be lost |
| Bench | Four errors of the bench or the tests, none of the design: a load that waited for a port was reported complete; Unicorn had zeros around the code instead of the pattern; `LEA r16` was taken for a direct-path instruction; a rotation by 0 was expected to write flags |
| Proofs | Three errors in the ghost models, and an assumption that was too strong: a loaded operand and the result of the same MacroOp may come in one clock |

## Limits of step 3

- Loads, stores, misses and forwarding are those of the bench. LS1, LS2 and the caches are step 4.
- Only direct-path instructions run, and multiplications, for which the bench supplies the two MacroOps. The microcode is step 7. Until
  then every other vector-path instruction is an invalid opcode in the bench.
- Floating-point MacroOps are not dispatched to any unit (step 8). Segment limits are not checked (step 7).
- Independent multiplications start every clock. Measurements of real processors show 2 to 2.5 clocks (A28, open until step 7).
- How dispatch waits after a wrong branch (A23) and what is repeated after a miss (A24) are our choices. They change timing only.

# Step 4: load/store unit, caches and translation

`k7_l1`: the fetch with a 64-KB I-cache and its predecoder, LS1 with 12 and LS2 with 32 entries, a 64-KB D-cache with two ports and
eight banks, two levels of TLB for each side, the page walker, six misses at a time, and eight victim buffers. In the bench it runs with
the decoders and the integer core. The memory behind it is C++ (`tb/l1.cpp`): answers in random order and time, rights that are refused,
and probes at any time. `tb/tb_micro.sv` stands for the microcode of INVLPG and MOV CR3, `tb/tb_fpu.sv` for MOVD and MOVQ.

## Simulation of step 4

| Test | Reference | Result |
| --- | --- | --- |
| `tables`: OPT tables 7 and 8 again, now with the caches | The printed tables, each letter in its clock | PASS |
| `timing`: load to use 3 clocks, one more for an access across 8 bytes, bank conflicts, two stores in one clock, and for 19 pairs of store and load whether the data are forwarded | OPT p. 8, 86 to 90 and 227; A30, A32 | PASS, 37 cases |
| `sizes`: size, ways and replacement of both caches and of all TLBs, with 4-KB, 2-MB and 4-MB pages, and global pages, counted in misses; and stores to a page whose entry has gone while the TLB still has it | Specification 9.3 to 9.5 (SP) | PASS, 38 cases |
| `flat`, `paging`, `pae`, `code`, `real`: random programs with addresses that overlap, prefetches, 64-bit loads and stores, synonyms, tables that the program changes, INVLPG, MOV CR3, page faults in data and code, stores into code just ahead | Unicorn for each instruction; the page walk is written again in Python from the manuals. Compared are registers, flags, EIP, each store with its physical address, exceptions with CR2 and error code, accessed and dirty bits, and all of memory at the end | PASS, seed 1, 5 times 700 programs |
| `aliases`: up to 200 accesses each, all across two lines or pages, to a few lines through 16 linear pages | As above; and that the program ends | PASS |

Ten new seeds (421 to 430), each with 700 programs in each of the six random parts: PASS, 42,000 programs, 4,559,912 instructions,
93,032 exceptions. Ten seeds of step 3 (401 to 410) pass again, too. Earlier sets of ten found the defects below; after each change
of the RTL a set with new seeds was run. In the last set one program broke a rule of the bench, not of the design: a finished store that is
not urgent goes last (A31) and may wait longer than the 24 clocks that the rule allowed. It now has its own limit, 128 clocks; 35
is the longest wait seen. All 60 parts were then run again.

The random parts must reach 36 situations out of a list of 42, or they fail (`SEEN` in `tb/test_l1.py`): LS2 and all miss buffers full,
a probe that finds a line in each state, a store that changes code in flight, a walk given up, and others. Rules that hold in
every clock are checked too, among them everything that the proofs assume.

## Proofs of step 4

| Module | Shown |
| --- | --- |
| `k7_ls2` | One step from any state of its 32 entries: each byte that a load takes comes from the youngest older store that writes it. A load that neither takes data nor waits has no such store in front of it, not even one whose page is unknown. Stores leave in order and with permission |
| `k7_dcache`, `k7_tags` | Induction, 16 of 512 sets: at most one way hits, only a line in E or M is written, and the only copy of changed data leaves the cache only on its way to memory |
| `k7_tlb` | Induction, four entries and two sets: at most one entry of each kind translates an address, and a flush leaves none that it should remove |
| `k7_lru` | Induction, four entries: always a complete order, with one victim |
| `k7_icu` | Extended: behind a store that changes code in flight nothing retires |

## Planted faults of step 4

34 of 34 found, and two of step 3 again whose modules changed. The first runs missed five. One changed a bit of LS2 that turned out to be
useless; it is gone. The permission of user code is now also proved (`tlb-3`). Three concerned the right of way (A38): `aliases` got short
and thin programs, and the bench checks in every clock that a miss buffer is left for the oldest access and that it does not
wait long for a port.

## Lint and synthesis of step 4

Lint gives no warnings. Synthesis finds no latches or loops. Generic gates: LS1 20,239, page walker 1,055, LRU 94. The miss
unit (1,403 cells), the TLB (3,744) and the D-cache with all 512 sets (2,351) are only mapped to generic cells. So is the
whole, `k7_l1` with fetch and LS2: 41,270 cells. Its check takes about an hour, and only for the reduced build of the proofs: 16 sets of
tags in each L1 cache, two sets of L2 TLB, and no D-cache data array. The full `k7_l1` was not synthesised, only its parts.

## Defects found on the way in step 4

| Found by | Defect |
| --- | --- |
| Random programs | A store completed in the clock in which the next place trapped, and was removed although it had retired |
| Random programs | A store could not write yet, and a younger one went first |
| Random programs | The confirmation of a page fault never ended, because a trap without a retired MacroOp counted as progress |
| Random programs | Deadlock: a code miss waited for accesses to its line, and they waited for a miss buffer |
| Random programs | A probe looked for a line in the clock in which it became a victim, and answered that it was not there |
| Random programs | A load across 8 bytes read its first half before a store wrote it, and the second half afterwards |
| Random programs | A store whose translation had left the TLB counted as one with the dirty bit set |
| Random programs | A store across two pages set the dirty bit of the first, then the second one faulted |
| Random programs | Two differences modulo 8 and 16 were computed with one bit too many |
| Random programs | Step 2: wrong predecode bits across exactly 15 bytes, with a prefix not marked as one, passed as an instruction that is too long. With prefetches in the programs this became an endless trap. `rules` has a test for it now |
| Ten new seeds | Two programs in 35,000 stopped forever: accesses across two lines, through different linear addresses, took the lines from each other. Now only the oldest access may move a line (A38) |
| Ten new seeds | The search for lines always served the lowest miss buffer first, and accesses that tried again kept the others waiting |
| `aliases`, written because of these two | Four more ways to stop the oldest access forever: second tries came before a store that has to write; the younger of two waiting tries went first; an access joined a miss that put the line where somebody else wanted it; the port next to it was always busy with the same bank |
| Reading, after these | Miss buffers and the ports for a line fill could be kept away in the same manner |
| Ten more seeds | An instruction loads and then stores; its page has gone from the tables when the store wants the dirty bit. The fault was not reported, and the program stopped forever. `sizes` has a test for it now |
| Synthesis | `k7_miss` used two signals above their declaration, which Verilator accepts. Moving the line left the generated simulation the same |
| Proof | A flush in the same clock as INVLPG left the entry of a global page in the L2 TLB |
| Cover of a proof | The first proof of LS2 was empty: its arbitrary variables had no driver |

The others were errors of the bench and of the page walk in Python, among them: the dirty bit of an instruction that faults, reserved
kinds of prefetch that Capstone does not know, a prefix that it forgets if LOCK and REPNE stand together, its
opcodes of 3DNow!, global pages that a MOV CR3 rightly leaves in the TLB, and accessed bits set by a flush
of the TLBs behind the end of a comparison.

## Limits of step 4

- All memory is cached (WB). Memory types, write combining and L2 are step 5; the bus with its own rules for states is step 6.
- The right to order: loads are not checked again when a probe takes their line before they retire. LOCK came with step 7c.
- 64-bit accesses come from a stand-in for the FPU, which knows MOVD and MOVQ only.
- There is no prediction: every taken branch costs a restart, so the fetch is mostly late. Step 10.
- The limits in A29 to A38 (when stores go first, how LS2 frees places, where a second try begins) are our choices. They change timing only.
- That the oldest access never waits forever (A38) is tested, not proved.

# Step 5: memory types, write buffers and L2

`k7_mem`: `k7_l1` of step 4 with the type registers (`k7_mtrr`), four write buffers of 64 bytes (`k7_wcb`), a unit for uncached
accesses (`k7_unc`), and the L2 with tags on the die and data in simulated RAMs behind `k7_l2ram`, at 1/2, 2/5, 1/3 or 2/3 of the
core clock and with check bits (`k7_ecc`). The memory of the bench now takes and gives single accesses, too, and knows which addresses are devices.

## Simulation of step 5

| Test | Reference | Result |
| --- | --- | --- |
| `page`: OPT tables 15 and 16, each cell; two overlapping ranges of any types; each fixed range; random settings | The printed tables, in `tb/memtypes.py` | PASS, 25 of 25 and 24 of 24 cells, 240 combinations, 2,530 questions |
| `registers`: each bit alone, each type in each place | OPT p. 250 to 257, table 17; A40, A41 | PASS, 35,382 writes, 32,211 refused |
| `combine`: OPT table 9 line by line, then random stores; and in which clock a buffer closes by itself | The printed table | PASS, 36 cases of table 9, 1,551 quadwords of random stores |
| `commands`: OPT table 10 | The printed table | PASS, 672 buffers, 3,237 quadwords |
| `check`: the check bits, with no, any one and any two of 72 bits wrong | The definition of the code's purpose | PASS, 92,015 words |
| `sizes`: size, ways and replacement of the L2, counted in requests to the system; pages of two memory types; a store to uncached code, 240 times with another delay; loads of a line that is kept out for a store; MOVNTQ to lines that are changed in the caches | Specification 9.3 to 9.8 | PASS, 381 cases |
| `types`: the random programs of step 4 with random MTRRs, PAT and page types for data, code and tables | Unicorn for the instructions; the types and commands from `tb/memtypes.py`. Every uncached access has to come once, in program order, with the right command | PASS |
| `small`: all kinds of random programs, with an L2 of 16 sets, so that lines leave it all the time | As above | PASS |

All other parts of step 4 run on the new memory, with each clock ratio, sometimes without L2, and with wrong bits in its RAMs.

Ten new seeds (441 to 450), each with 700 programs in each of the eight random parts (`flat`, `paging`, `pae`, `code`, `aliases`, `real`, `types`,
`small`): PASS, 56,000 programs, 6,148,980 instructions, 123,158 exceptions. The core of step 3 passes its five random parts with these seeds, too. In `types` and `small` more than 165,000 uncached accesses came in
order; about 140 programs were left out there, because they use write-protected memory in ways without a defined result. The first run of this
set had two failures, both of the bench (below). `small` was then run again as a whole, `paging` for the one seed. An earlier set (431 to 440)
found the last defect of the design in the list below, and was replaced by this one.

The parts must reach their situations out of a list of 60 (`SEEN` in `tb/test_l1.py`). Rules that hold in every clock are checked, among them: no store enters the
D-cache while an older one that is not write-combining is on its way to memory, and no request to the L2 is passed over more than seven times.

## Proofs of step 5

| Module | Shown |
| --- | --- |
| `k7_wcb` | Induction, one arbitrary byte, in eight parts: each byte leaves once for each buffer that has it, the last time with its last value; the command says the same as the bytes; only the newest buffer is open |
| `k7_ecc` | One wrong bit of 72 is corrected, two are found, for zeros. The code is linear; simulation repeats all pairs with random data |
| `k7_dcache`, `k7_ls2`, `k7_tlb` | Those of step 4 again, as the modules have changed. The D-cache now assumes that write-through stores use port 0 only; the bench checks it |

All 48 proofs and covers of `scripts/run_formal.sh` pass. That includes those of the ICU, the schedulers, the future file and the decode path.

## Planted faults of step 5

34 of 34 found, and 34 of 34 of step 4 again. The first run missed 14 of 37. The tests and rules named above came from that: the
clock in which a buffer closes, the last quadword of a command, hidden bits of the fixed MTRRs, INVLPG in a page of two types, the empty way of
the L2, uncached code at every delay, strong order, and turns at the L2. Two planted faults hit logic that nothing needed (a hold signal
between the uncached unit and the write buffers, and a second check for a free miss buffer). It is gone, and the bench checks what it was for.
Two more could not change what the design does (a state in the L2 tags that L1 always corrects, and an earlier exit in the fetch), and one was never
reached (see the limits). These left the list, and one for the last defect below came in. Four that random programs had found only by luck, one of them from step 4,
got directed tests in `sizes`.

## Lint and synthesis of step 5

Lint gives no warnings. Synthesis finds no latches or loops. Generic gates: write combining, uncached unit, check bits, type registers and the RAM port are
small (`k7_ecc` 595, `k7_l2ram` 882, `k7_unc` 1,794, `k7_mtrr` 6,558). Only mapped to generic cells: `k7_wcb` (348), `k7_l2` with 16 sets (3,263), miss unit (2,026),
TLB (3,974), D-cache with all sets (2,356), and `k7_l1` in the reduced build of step 4 (48,586). `k7_mem` as a whole was only elaborated and linted.

## Defects found on the way in step 5

| Found by | Defect |
| --- | --- |
| Random programs | The L2 answered a probe from its tags in the clock in which the first data of the same line came from the system |
| Random programs | A removal of a line, begun for a UC access and given up after one clock, spoiled the next one: a changed line was written with old data |
| Random programs | Uncached code that was asked for before a store changed it was used after the store |
| Random programs | Two endless loops of the fetch with uncached lines whose last instruction goes on into the next line |
| `small` | The first miss buffer was always served first by the L2. With lines leaving all the time, the oldest access never got its second line |
| Ten new seeds | A line is kept out of the caches for an uncached or write-combining store. Younger loads of it tried again in every clock and kept both ports busy, and the store, which was not urgent, never got one. `sizes` has a test for it now |
| Lint | A loop through look-up, permission and write buffer |
| Proof attempts | None in the RTL. The proof of the D-cache failed until it knew the rule for port 0 |

Errors of the bench: the order of an access that is half WC and half cacheable, which the design does in program order;
page tables in the last 8 MB of the 36-bit space, which TOP_MEM can not include; the bench empties all TLBs every 1,024 clocks, and with the small L2
one instruction can need longer than that; and a program that changes a page table, but whose INVLPG faults, so that the TLB may keep the old entry.

## Limits of step 5

- **A load that hits the L2 takes 30 to 87 clocks, depending on the RAMs' clock** (35 to 69 at 1/2). The *Microprocessor Report* of
  2 August 1999 lists 11 for the Athlon with RAMs at 1/2. Here L1 waits for the whole line, and the word that is needed does not come first. This is a difference from the real chip, and still open.
- One case of the L2 was never reached, in 4,800 programs that looked for it: L1 gives back a line that the L2 has not written yet, while another line is
  leaving. The logic for it exists and was checked by reading only.
- The registers have no RDMSR and WRMSR yet; the bench writes them (step 7).
- Younger cacheable loads may run before an older uncached one. Step 6 settles that together with the bus.
- SYSCFG and TOP_MEM (A40) follow documents of later chips.
- The full 4,096 sets of the L2 run in all simulations except `small`. Synthesis uses 16.

# Step 6: system bus

`k7_biu` lies between the L2 (`k7_mem`) and the pins: receiver with one ring per clock group (`k7_fwdrx`, `k7_brx`), transmitter (`k7_btx`),
start and disconnection (`k7_conn`), probes (`k7_bprb`), check bits (`k7_secc`), eight requests, eight victim buffers, four write buffers and
the credits. L1 and L2 now know why a probe comes and which state the line gets, and loads that ran too early run again (specification 9.10).

The other side is a model of the system in C++ (`tb/bus.h`), written from the EV6 manual, the AMD-751 and Athlon data sheets. It sees only the pins, each clock group with
its own delay, and has a second processor with a cache of its own, a device with DMA, all kinds of probes, and data in every wrap order, with gaps, cancelled
answers, read errors and wrong bits. It knows the state of each line in both processors and stops at each answer that does not fit.

## Simulation of step 6

| Test | Reference | Result |
| --- | --- | --- |
| All eight kinds of random programs of steps 4 and 5, through the bus | Unicorn; the types and commands; the model's rules | PASS |
| `share`: programs next to a second processor that writes other bytes of the same lines all the time | The same, and each byte belongs to one processor | PASS |
| `order`: one processor writes X, then Y, the other reads Y, then X, in both roles, among other loads that make the first ones late | A new Y with an old X is an error | PASS |

Ten seeds (661 to 670; `small`: 651 to 660) with 700 programs each ran in all ten parts: 70,000 programs. The nine parts that report it count 7.2 million instructions. 132 programs were
left out because they do with WP memory what has no defined result. The benches of steps 4 and 5 without the bus, with three new seeds of 700 programs, pass as before. `small` ran with the model as it was before its last two
corrections, which only removed wrong alarms.

A list of 26 situations of the bus is kept (`SEEN` in `tb/test_l1.py`), such as a probe that meets a victim before and after it has been sent, seven victim buffers in use, a disconnection that is
cancelled. All were reached; those that are not marked rare must be reached by the named part. One rule is reached by most seeds of `small`, but not by each: after eight misses only the oldest access gets new lines.

## Proofs of step 6

| Module | Shown |
| --- | --- |
| `k7_conn` | Induction: only the transitions of DS figure 7; PROCRDY and the clocks fit the state |
| `k7_biu` | Induction in 27 parts: never more commands than credits; an ID is free before it is used again; one victim buffer is always left for a probe; no read of a line that is in a victim buffer or on its way there; writes leave in order. The proof is for one line and five address bits, which is enough, as lines are only compared. What it assumes of the L2 is checked in simulation |
| `k7_bprb` | Induction, any one of the first eight probes after a reset, up to 128 in all: answered once, in order, with what it found |
| `k7_btx` | Induction: each answer in one packet, no command overtakes an answer, clocks with the data |
| `k7_secc` | One wrong bit of 72 is corrected, two are found |
| `k7_ls2` | One step from any state: if a line leaves, a load of it is done and an older load is not, something at least as old as the first is done again |

All 86 entries of `scripts/run_formal.sh` pass with the final sources of this step, those of the older steps included. The receiver `k7_brx` has no proof; it was tested only in simulation.

## Planted faults of step 6

`tb/debug/planted_6.py` puts 30 faults into the design, one at a time. All 30 are found: seven by a proof, 23 by the random programs. Number 24 (a write that must be alone on the bus is not) is found only because a
situation is never reached; no result was wrong, so the random programs hardly test this rule by its effect.

Three more were tried and are not in the list, as no program showed a difference: a probe that does not wait for the data that came with it, a probe that passes one of the same line whose
data are still in the buffer (see the limits), and a request that goes on after its line has gone, which does no harm.

## Lint and synthesis of step 6

Lint gives no warnings. `scripts/run_synth.sh` passes for all 35 entries, without latches or loops. Mapped to gates: `k7_biu` with everything inside it, 40,059 cells; of these units alone: `k7_brx` 4,417,
`k7_bprb` 998, `k7_secc` 562, `k7_btx` 505, `k7_fwdrx` 345, `k7_conn` 225. Only mapped to generic cells, with small tag memories as before: `k7_l2` (4,495) and `k7_l1` (50,769). No timing was looked at.

## Defects found on the way in step 6

| Found by | Defect |
| --- | --- |
| Proof of `k7_biu` | A write buffer that was released in the clock in which its last data went out stayed in use for ever. The model did not release buffers so early; now it does |
| Random programs | A probe that came while another one waited for data took its place |
| Random programs | The oldest access needs two lines, and the small L2 replaced one while it fetched the other, for ever. After eight misses only the oldest access gets new lines |
| Random programs | Without the L2: a store in state S asked for the right to write, but nothing kept the line. L1 now gives the line back and reads it to write it |
| Random programs, rarely | With two answers to probes waiting, a victim could leave between them, although the second answer said that it had not been sent |
| Random programs | The bus was disconnected while a command had no acknowledge yet |
| Synthesis | Two signals used before their declaration, which Verilator accepts |

Errors of the model and the bench: a masked write to a device did not end the second processor's copy of a line that is read from memory; a probe without a change made the model forget a victim;
the right to write began for it only with the answer to a probe; a superfluous request was called an error; a line in WP memory whose cached copy is older than memory was given to the second processor as if it were new, which has no defined
result; and a probe was made while the bus was about to be disconnected, so that both sides waited for each other. The bench emptied the TLBs so often that an instruction with uncached tables never ended.

## Limits of step 6

- No public AMD text gives the bit positions in the packets, the code of the check bits, or the start values. Those of the EV6 are used (A1, A2, A53). A real AMD-750 board may
  differ. The model comes from the same documents, so it can not find a misreading that both share.
- Requests have 34 address bits (A62): memory above 16 GB can not be reached.
- The model never probes a line again before it has fetched the data of the first probe. The rule for that case is there and was only read.
- APIC, LOCK, special cycles except Connect, STPCLK#, and machine checks for bus errors belong to later steps.
- Clock rates and delays of pins (DS table 7) are not modelled beyond delays between the groups.

# Step 7a: microcode for all integer instructions, real mode

`k7_useq` runs a program for every instruction of the vector path: 280 words of three MacroOps with a sequence field, from `ucode/k7.uc` through the assembler `ucode/uasm.py`
into `k7_urom`. `k7_sreg` holds bases, limits, control, debug and table registers, `k7_idiv` divides, and `k7_core` puts fetch, decoders and integer core together. The limits of the segments
are checked in the AGUs, the fetch and the branch units; exceptions start their handlers through microcode (specification 8.5 to 8.9).

CPUID, HLT, MSRs, RDTSC, INVD and WBINVD raised invalid opcode in this step; they came with step 7c, as did single steps and breakpoints. Instructions of protected mode are step 7b, the vector path of x87 and MMX is steps 8 and 9.

## Simulation of step 7a

| Test | Reference | Result |
| --- | --- | --- |
| `rules`: 70 directed scenarios: a second and a third fault during delivery, vectors behind the IDT limit, everything that runs over the end of 64K, long string counts, code that a string instruction changes, fixed bits | Results written down from the manuals; the model as far as it goes | PASS |
| `mixed`, `vector`, `strings`, `faults`, `ports`: random programs, their handlers, stacks, selectors and prefixes | Unicorn, one instruction at a time; limits, delivery of exceptions, ports and RETF computed in `tb/test_real.py` | PASS |
| `speed`: clocks per element of long repetitions | OPT table 1, as the upper bound | PASS: MOVS 1.5, STOS 1, LODS 1, SCAS 2, CMPS 2 |
| `latency`: DIV 17, 24, 40 clocks, IDIV 19, 26, 42 | OPT table 19 | PASS |
| `scripts/run_bios.sh`: two video BIOSes set themselves up and serve INT 10h, registers, flags, writes and ports after each instruction | Unicorn | PASS, see below |

After each instruction, and between two elements of a string, registers, flags, selectors, writes to memory, ports and exceptions are compared. From 400 programs on the parts `vector`, `strings` and `ports` fail if one of a list of
instructions has never run.

Ten seeds (101 to 110) with 700 programs each ran in all five random parts, once with the memory of step 4 behind the caches and once through the bus: 70,000 runs with 19.2 million instructions, 1.44 million exceptions and
3.3 million parts of strings. The same ten seeds ran in the older parts: decoders, integer core, memory types and everything through the bus, and three of them in the parts without the bus: 12.8 million instructions. All pass
with the final design. Some first stopped, for ten different causes: one defect of the design (the prefetches) and nine errors of the tests, both listed below; those runs were repeated. Runs that had
passed before a correction of the tests were not. The simulators had the final
design from the start of this series.

**Real software.** `vgabios.bin` (package `vgabios` 0.8a, 16-bit code): the whole run agrees, 210,980 instructions, 45 calls of INT 10h, 4,918 bytes to ports, 3.7 clocks per instruction. `vgabios-isavga.bin` (package `seabios`, compiled C with 32-bit
operands): the first 300,000 instructions agree, 16 calls; the run is cut there because it first adds up all its bytes. The images are LGPL and are not in this repository. The BIOSes see a memory for the screen, but no VGA registers: a port returns a computed value.

## Proofs of step 7a

The ICU now retires a line of microcode as a whole or not at all. New rules: such a line leaves nothing if one of its places faults; a store of it that changed code in flight is not forgotten until the instruction
ends. Its proof has seven parts now (positions, five times contents, rules). The proof of the future file starts from the reset values that come through its port. All 92 entries of `scripts/run_formal.sh` pass with the final sources.

Sequencer, microcode and divider have no proof; the comparison above is their test.

## Planted faults of step 7a

`tb/debug/planted_7.py` puts 32 faults into the design. All are found: two by a proof, 30 by a program or a scenario. Five faults of older steps whose place in the source had changed were planted again and are found.

The first runs showed gaps in the tests: no string was longer than 255 elements, nothing noticed if MOV CR did not wait for stores, no scenario had the borrow inside DAS, and division clocks were only claimed. Tests for all four were added. Two faults were
dropped, because they change nothing: the address to come back to is taken again during delivery (it is the same one), and a base of 20 bits in real mode.

## Lint and synthesis of step 7a

Lint gives no warnings, and `k7_urom.sv` is what the assembler makes of the source. `scripts/run_synth.sh` has 40 entries, without latches or loops.
Mapped to gates: `k7_useq` 12,154 cells, `k7_urom` 6,151, `k7_sreg` 6,561, `k7_idiv` 1,937. Only mapped to generic cells: `k7_core` with everything in it 41,138, and `k7_l1` in the reduced build (16 sets in each L1 cache) 50,865. No timing was looked at.

## Defects found on the way in step 7a

| Found by | Defect |
| --- | --- |
| Random programs of step 4 | The new limit check raised #GP for a prefetch behind the limit. Prefetches never fault. The real-mode programs had none; now they do |
| `rules` | The fetch numbered the lines behind an exception differently from the ICU, and the start of a handler counted as an instruction |
| Random programs | ENTER wrote ESP and EBP with the size of the operand instead of that of the stack |
| `rules` | The second half of a far pointer, of bounds, CMPXCHG8B and table registers wrapped at 64K instead of raising #GP |
| `rules` | Fixed bits of DR6 and DR7 could be written |

Errors of the model and the tests: Unicorn does not check limits in real mode, wraps the stack pointer nowhere, and has rules of its own for a second fault; INS stored a 0 first; the lists from which random instructions are chosen left out all that have
an 8-bit constant and POP, because "mm" also occurs in "imm8". A look at the list of what had really run found that, no failing test. The ten seeds added: Unicorn makes no progress, or changes only flags, when an instruction writes into the block it
translated it with (repeated once, and the comparison ends if it changes itself); it runs the NOPs of later processors; it reads the destination of CMPS first (A77); the reference let an INTO at the last byte of a segment wrap; a PAE entry of which only half was changed pointed behind the top of memory or to the ports; the bench did not let a string of 64K elements end; and the
generator gave up too early on a rare prefix.

## Limits of step 7a

- Unicorn is QEMU's code. Where it and the manuals say nothing or differ, assumptions A67 to A77 hold.
- MOVS needs 1.5 clocks per element from the first-level cache, OPT prints 4/3.
- The special cycle on the bus at a shutdown and the ways out of it came with step 7c.
- No interrupts from outside yet, so a repeated string instruction was only interrupted by faults.

## Step 7b: protected mode

`k7_prot` holds the rules for descriptors, `k7_agu` those for accesses, `k7_sreg` the hidden parts of the segment registers, CPL and the registers of the fast system calls; order and effects are microcode (now 837
words). Specification 8.10 to 8.13, assumptions A79 to A99.

In this step HLT only stopped the processor; what wakes it, breakpoints, single steps and the T bit of a task, CPUID, the other MSRs, RDTSC, INVD, WBINVD, interrupts from outside, INIT and SMM came with step 7c.

## Simulation of step 7b

`tb/test_prot.py` runs the programs of the K6 suites (rules, directed cases, generators and their expected results, not taken from this design) and `tb/calls_cases.py`, new for what the K6 does not have. Each runs with
the simple memory behind the caches, through the bus, and through the bus with an L2 of 16 sets.

| Part | Reference | Result on each of the three benches |
| --- | --- | --- |
| `cases`: 288 directed programs | Intel's manuals; the expected results of the suites for the 486, P5 and K6 | 0 wrong |
| `segments`: 427 rules for descriptors, accesses, gates and returns | PRM | 0 wrong |
| `switch`: 2,371 rules for task switches, V86 mode, VME and PVI | PRM, SYS | 0 wrong |
| `calls`: 146 programs: SYSCALL, SYSRET, SYSENTER, SYSEXIT and their MSRs, PAE, alignment check, every type and DPL of a descriptor with every RPL at levels 0 and 3 for seven instructions (7,168 results) | SYS, SEI, PRM; 101 of the programs also run in QEMU, which has to give the same expected results | 0 wrong |
| `levels`, `tasks`: random programs | QEMU 8.2 runs the same bytes | ten seeds of 700 programs, 0 wrong, see below |

A program can turn into an endless loop of exceptions. The bench stops it after 200,000 clocks and 20 per allowed instruction; it counts as an error unless the program is a random one, and QEMU has to agree with everything up to the comparison.

Ten seeds (111 to 120) with 700 programs each: `levels` and `tasks` ran on all three benches, 42,000 runs with 4.4 million instructions and 540,000 exceptions, none wrong. 2,376 runs (6 %) were not compared, because QEMU
did not end either, or because of a known error of QEMU that the test recognises. The same seeds ran in the older parts: 70,000 runs in real mode with 19.3 million instructions, and decoders, integer core, memory types and everything through the
bus with 12.8 million. All pass.

Fifteen of these 397 runs of a part first stopped, for six causes. None was a fault of the design:

- QEMU switches to a task state segment described in the LDT; Intel's rule is #GP (now a case of `calls`, and such descriptors are taken out of the random programs).
- QEMU has no memory above 1 MB, so a stack there reads back nothing.
- After a fault in a new task QEMU builds EIP from the page of the new instruction and the offset of the old one.
- Unicorn takes the upper half of ENTER's frame pointer from a 32-bit subtraction when SP is below 4 on a 16-bit stack (now a scenario of `rules`).
- RF in flags on a stack that had grown into the LDT was taken for a descriptor by the comparison.
- The bench waited a fixed time for the lines in the caches at the end, too short for 1,300 lines with slow memory.

These parts were repeated after the correction. Parts that had passed before were not. The simulators had the final design from the start of the series; only the bench was changed, in the last point.

**Real software.** The two video BIOSes of step 7a still agree with Unicorn: `vgabios.bin` the whole run, 210,980 instructions, `vgabios-isavga.bin` the first 300,000. They run in real mode and show that the new checks do no harm there. No operating system has run on the core yet: that needs interrupts, step 7c.

## Proofs of step 7b

The proof of the TLB covers the rights of supervisor and user and CR0.WP now. The proofs of ICU, scheduler, future file, LS2 and TLB, whose sources changed, were run again and pass. The rules of `k7_prot` and the microcode have no
proof; the table with all descriptor types and the planted faults stand for it.

## Planted faults of step 7b

`tb/debug/planted_8.py` puts 33 faults into the design. All are found, but not at first: seven were missed. The K6 suites have no conforming code with VERR, no SS or JMP with a wrong RPL, no gate to conforming code, no
jump to a task state segment that the level may not use, and no page fault after the point of a task switch from which there is no way back. `calls` got the table and 21 more programs for them. Six faults of older steps whose place in the source had changed
were planted again and are found.

## Lint and synthesis of step 7b

Lint gives no warnings. `scripts/run_synth.sh` has `k7_prot` as a new entry. The 18 entries whose sources changed were run again, without latches or loops. Mapped to gates: `k7_useq` 22,881 cells, `k7_urom` 15,830, `k7_sreg` 10,772, `k7_agu` 2,693, `k7_prot` 215. Only mapped to generic cells: `k7_core` 42,516, and `k7_l1` in the reduced build 51,134. No timing was looked at.

## Defects found on the way in step 7b

| Found by | Defect |
| --- | --- |
| `switch` with an L2 of 16 sets | A task switch never ended if its two task state segments and the GDT lay in one set of the L2: each load of a microcode line drove the line of another one out, the order-of-loads rule sent the instruction back, and it started again. Microcode sent back this way now runs line by line (A98) |
| `calls` | SYSRET left the selector of SS as it was |
| `calls` | SYSENTER loaded ESP from the MSR of EIP |
| `cases`, `levels` | RF was set in the flags that INT n and task switches save |
| `levels` | Frames and parameters were written or read from the lowest address up, so CR2 named the wrong one of two missing pages |

Errors of the tests and benches: a speculative HLT ended the run; memory type registers made the first megabyte a device; a PAE case used a table whose accessed bit is reserved there; tests for page faults compared a frame that had only been written in part.

In the directed cases QEMU differs in four places, where the manuals decide or an assumption is made: it leaves the DPL of conforming code in CS as RPL, it does not check alignment, it switches to a task described in the LDT, and it pushes the error code for a new task as supervisor (A99).

## Limits of step 7b

- QEMU is one implementation. Where it and the manuals are silent or differ, assumptions A79 to A99 hold.
- What a task switch, a far call or an exception between levels costs in clocks is not published in OPT as a rule for the microcode; the clocks were not compared.
- The suites of the K6 were written in this repository, though not from this design. A misreading that both share is only found where QEMU runs the same programs: `levels`, `tasks` and most of `calls`.

## Step 7c: interrupts, debugging, SMM, CPUID, MSRs, machine check and LOCK

New modules: `k7_event` (which event comes next, and when it may), `k7_debug` (breakpoints), `k7_smm`, `k7_msr` (time-stamp counter, machine check, other MSRs) and `k7_perf` (four counters). LOCK holds the lines of an operand in the
D-cache until its store is done (specification 9.11). The microcode has 1,060 words now. Assumptions A100 to A119.

## Simulation of step 7c

`tb/test_events.py` runs directed programs with edges at the pins and compares everything they write to a port. The rules come from the K6 suite (written from the data sheet and PRM), except those that this processor changes, and from
`tb/event_rules.py`: identification, MSRs, counters, machine check with wrong bits put into the L2 and onto the bus, INIT, and LOCK against a second processor. Each rule names its source, and runs with several delays of the edges.

| Part | Reference | Result |
| --- | --- | --- |
| Rules with the simple memory: 585 | Data sheet, PRM, ID, OPT table 11 | 0 wrong |
| Rules with the bus: 610 | The same, and the order of the special cycles at the pins | 0 wrong |
| `steps`, random programs with TF and breakpoints | Unicorn, and the rules of DR6 in the test | see the ten seeds |
| Random SMI# and STPCLK# in one of five random programs of real and protected mode. The handler changes every register and returns | The same program without them | see the ten seeds |
| Two processors that add to the same counters with LOCK | The sum. Without LOCK the same test has to lose some, and does | 0 wrong |

**Ten new seeds (121 to 130) with 700 programs each: all 417 parts pass.** 247,968 programs, 40.4 million instructions, 2.5 million exceptions, 369,430 SMI# and 148,374 STPCLK#. Of 42,000 programs in protected mode 4,479 end in a shutdown in
both, 2,542 are left out because QEMU cannot give their end, and 49 differ only by known differences of QEMU.

The seeds found five defects of the design (the last five rows of the table of defects) and four causes in the tests: BSWAP with 16 bits is undefined (A119); addresses above TOP_MEM are devices; code that a program changed read an undefined flag; PUSHA over a missing page
stores EAX first, QEMU starts at the other end. The seeds were not started again for the last three corrections, in the bus unit and in RSM: parts on benches without the changed logic were kept after the first one, and the other two
change nothing except in the state that failed before: EIP beyond the limit at RSM, and a wait that never ended.

**Real software.** The video BIOSes of step 7a agree with Unicorn as before: `vgabios.bin` the whole run, 210,980 instructions, `vgabios-isavga.bin` the first 300,000.

## Proofs of step 7c

| Module | Shown | Assumed |
| --- | --- | --- |
| `k7_event` | Edges of NMI and SMI# are not lost, and wait while they are masked; events come between instructions only, never in the shadow of STI or SS, in Stop Grant or where SMM forbids them | RSM does not end in the clock of an event |
| `k7_debug` | A breakpoint is met if and only if an access of its kind touches one of its bytes; a match is not lost before it is reported | |
| `k7_msr` | An error with UC in the log is not overwritten by another one | |
| `k7_miss` | While a locked instruction asks for standstill, `steady` comes and stays: nothing that could take a line away from the D-cache starts or is under way | WBINVD and INVD come when everything before them is complete |

`k7_biu` shows one thing more: no special cycle is sent while a victim buffer holds a line, and a write command that has begun can always end. The longest proof, part 3 of the ICU, takes 34 minutes, so the time limit of `scripts/run_formal.sh` is 90 minutes now.

The proofs of the ICU, scheduler, future file, LS2, TLB, D-cache, write buffers and bus unit ran again. All covers are reached. Two needed a better contract: the ICU an assumption on when an event may come, and the D-cache one on the three bits
of its command, which have five values now.

## Planted faults of step 7c

`tb/debug/planted_9.py` puts 41 faults into the design, and all are found by the final tests. Ten of the first 38 were not found at first. Three showed gaps in the rules, which now have programs for RDTSC while the lower half wraps, exceptions in the count of instructions, and a port instruction repeated by
RSM with a breakpoint on its port. Six had been looked for in the wrong place by the script. One more changed nothing because its logic was redundant; the logic is gone. Three faults of older steps whose place in the source
had changed were planted again and are found.

## Lint and synthesis of step 7c

Lint gives no warnings. It asks the front end of the synthesis, too, which refuses a use in front of the declaration; Verilator accepts that, and eight signals had it. `scripts/run_synth.sh` has the five new modules: `k7_event` 484 cells, `k7_debug` 7,298, `k7_smm` 724, `k7_msr` 1,551, `k7_perf` 2,863. `k7_core` (without its parts) has 44,906 and `k7_biu` 40,639, `k7_urom` 18,019. No timing was looked at.

## Defects found on the way in step 7c

| Found by | Defect |
| --- | --- |
| Random SMI# | RSM lost DF |
| Random SMI# | A second SMI# before the return to Halt stopped the processor in its own handler |
| LOCK rules | LOCK CMPXCHG8B whose second half lies in two lines never ended |
| Seed 121, `tasks` with an L2 of 16 sets | SMI# that came more often than a task switch takes could stop it for ever: the switch lost a load to the order of loads, and the event was taken before it began again. What was sent back is completed first now. Seed 123 showed the same after a page fault that was confirmed by a second walk |
| Seed 129, `tasks` with an L2 of 16 sets | The special cycle of WBINVD could overtake the last lines in the victim buffers, so the system heard that memory was up to date too early. Special cycles wait for these buffers now; the rules `wbinvd.*-last` fail without that |
| Seed 130, `steps` | SMI# after an instruction that ends at FFFFh: RSM checked EIP against the limit, and the exception had the address of RSM. The next fetch faults in the program now |
| Seed 123, `pae` with the bus | A request for the Connect special cycle between two quadwords of a write command stopped the bus unit for ever |
| Seed 121, `faults` | MOV with control and debug registers took a mod other than 11 for a memory operand: wrong length and exception 6 (A118) |

## Limits of step 7c

- No SMI# from a port access can be timed as on a board; the rule for when it counts for that access is ours (A112).
- The local APIC comes with step 11: counters overflow without an interrupt, and INTR and NMI are the pins.
- Memory of SMM is not hidden from other programs: the MSRs for that are in a document that is not available (A108).
- FERR# and IGNNE# come with the x87 unit, step 8.
- LOCK with memory that is not write-back is not atomic for other processors (A116).

# Step 8a: the floating-point unit alone

Stack map, renaming, scheduler, the 88 registers, the three pipes and the retired state (specification section 13). The unit is not in the core yet. Its bench has the real decoders of step 2 and the real reorder buffer around it; loads, stores and branches are played by the bench.

## Simulation of step 8a

`scripts/run_sim.sh` with `PART="fpu-latency fpu-random-0 fpu-random-1 fpu-random-2 fpu-random-3"`, `tb/test_fpu.py`.

| Test | Reference | Result |
| --- | --- | --- |
| `fpu-latency`: 28 cases, latency and how often an operation can start | OPT table 22 for the direct-path instructions, OBE table 1 for division and root | 0 wrong |
| `fpu-random`: random x87 instructions of 298 forms, with their registers, tags, control and status words and stored data after each one | The x87 of the computer that runs the test executes the same instruction from the same state | **Ten new seeds (131 to 140), four runs of 70,000 instructions each: 2,800,017 instructions, 0 wrong.** 1,122,095 more were undone by wrong branches, 94,504 stopped for an exception, 4,816 of these to finish a small result; 134,488 constructed hard cases; 49,929 clocks with a full scheduler |

The bits are equal without exception; nothing is left out of the comparison. The programs contain what random numbers do not reach: results at both ends of the range and just below it, quotients and roots next to a number or next to the middle of two, products and FPREM1 exactly in the middle, empty registers that still hold something, full and empty stacks, loads that come late or
twice, late stores, and wrong branches. Each counts how often this happened; a run that misses a form fails.

Not in this bench, because they need the core: FCOMI, FCMOV, FXTRACT, the transcendental functions, BCD, environment, pointers, and FERR# with IGNNE#. Instructions of several MacroOps that are in it (80-bit memory operands, integer operands, FRNDINT, FSCALE, FXAM, the control word) run as raw MacroOps,
without the microcode they will have.

**The rest of the processor.** The reorder buffer and the decoder of FST changed. Decoders and integer core ran with the same ten seeds and 700 programs, and everything else (caches, paging, real and protected mode, events, each with the simple memory and with the bus) with seed 131 only: 146 parts, all pass. Thirteen of them also ran on the processor as it was before this step;
instructions, exceptions and, where a test prints them, clocks are the same. Both video BIOSes agree with Unicorn as before (210,980 and 300,000 instructions).

Seed 131 found two mistakes in the tests, both of which were there before this step. Unicorn leaves RF set in what PUSHFD stores; it is 0 there. And NMI, INIT and INTR came 300 clocks after a rule on the bus began, with some seeds before the program was where the rule wants it;
they come after 2,000 now, and the 610 rules pass with seed 131.

## Proofs of step 8a

| Module | Shown | Assumed |
| --- | --- | --- |
| `k7_fstat` | Each of the registers has one owner, whatever retires: none is lost and none is named twice | 25 registers instead of 88 |
| `k7_fsched` | An operation is picked only when its registers exist, only once unless its pick is called back, and never after its removal; two results never meet on one bus; no MacroOp is in two places | The contract of reorder buffer and renaming: a new MacroOp has a tag that no other one has, and its register is not waited for or read by an older one. Three lines instead of twelve |
| `k7_icu` | As in step 3, with results that stop a MacroOp after it was counted as finished | |

`fsched` and `fstat` are proved by induction; `fstat` needs a part for each place that retires, because all three at once do not end. Part 3 of the ICU passed its limit of 90 minutes with the new bit and is three parts now, less than ten minutes together. All proofs of these three modules ran again and pass, and their covers are reached.

Both new proofs were worth nothing at first: the register they are about was never set, and everything followed from that. The reachability check that runs next to each proof showed it, in both cases.

`scripts/gen_recip.py` shows with integer arithmetic, for each interval of the tables, that the first estimates of reciprocal and reciprocal root are as good as OBE needs, and `run_lint.sh` checks that the source has these tables. The multiplier is too wide for the proof tools.

## Planted faults of step 8a

`tb/debug/planted_10.py` puts 48 faults into the unit, seven of them the mistakes of the table below. The final bench finds all. On the way, four were missed because the random programs did not have their case, or too seldom: products exactly in the middle of two numbers, results that round up to the smallest number, FPREM1 in the middle of two integers, FRNDINT from an empty register that holds a denormal number. The bench makes them on purpose now.
The claim that a removed MacroOp keeps on a result bus changes no result, so a proof looks for it. Of the others that were not found, three changed nothing at all and were replaced; the condition in the multiplier behind a fourth was redundant and is gone.

## Lint and synthesis of step 8a

No warnings. `run_synth.sh` has the eleven new modules: `k7_fsched` 48,762 cells, `k7_fstat` 22,679, `k7_fpu` without its parts 20,998, `k7_fstore` 12,420, `k7_fmap` 10,519, `k7_fest` 8,442, `k7_fadd` 7,206, `k7_fprem` 5,824, `k7_fmove` 511. `k7_fmul` (1,791) and `k7_fregs` (107) are counted in whole adders and memories, not in gates. No timing was looked at.

## Defects found on the way in step 8a

| Found by | Defect |
| --- | --- |
| Hard cases | The sign of the remainder in the last step of division was read the wrong way round |
| Random | FRNDINT of a number below 1 kept the exponent of the operand |
| Random | The indefinite value replaced a NaN that should have gone through the multiplier |
| Random | The repair step after a small result was missing from the list of operations with four clocks |
| Random | FST and FIST from an empty register that holds zero or infinity stored that, and FRNDINT raised the denormal exception together with a stack fault |
| Seeds 2 to 5, 2 million instructions | One wrong result, in the bench: it compared data of a store that was undone later |

## Limits of step 8a

- Nothing of this runs in the processor before step 8b.
- FILD, the constants and loads from memory have no case of their own in the latency test.
