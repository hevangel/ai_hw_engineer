# Report: Pentium Pro

**Transaction-level model ready for review.** See the [acceptance criteria and limits](chip_acceptance.md).

The core runs 16- and 32-bit programs: fetch, decoders, microcode sequencer,
out-of-order engine and data cache together, with paging, exceptions, interrupts, segments, the common x87
instructions and the second-level cache. Pin-level bus timing and system management mode remain open. An
instruction that needs a missing part stops the core and reports it.

| Block | Tests |
|---|---|
| Predictor (`p6_bpu`) | Patterns and loops from FOG 3.3, resolved after 2, 8 and 25 clocks |
| Fetch unit and length decoder (`p6_fetch`) | 9 random runs of 1,000,000 instructions against a sequential model |
| Rename, reorder buffer, reservation station (`p6_ooo`) | 12 random runs of 300,000 micro-ops against a sequential model, three of them with a reservation station of five entries |
| Memory order buffer and data cache (`p6_mob`) | 18 random runs of 200,000 micro-ops, half of them with a second processor that writes the same lines |
| Paging unit (`p6_mmu`, `p6_tlb`) | 9 random runs of about 120,000 translations and 33,000 faults against a page walk written from V3, and directed races |
| Exceptions and system instructions (`p6_sys`) | 200 programs with faults, software interrupts and demand paging at levels 0 and 3, against the vectors and error codes of V3 and against Unicorn |
| Second-level cache (`p6_l2`) | 18 random runs with the first-level caches, instruction fetches and a second processor, half with two sets |
| Integer units (`p6_port0`, `p6_port1`) | 1,000,000 vectors taken from a real x86 processor |
| Core (`p6_core`) | 360 random programs with every integer instruction the decoders know, and ten C programs, compared with Unicorn after every instruction: registers, flags, next address; memory at the end |
| Paging in the core | 180 random programs behind 4 KB, 4 MB, PAE and 2 MB tables, 40 of them ending in a page fault, and 30 programs that map pages and use them at once, against Unicorn |
| Decoders and front end | Micro-op counts against OPT appendix C (differences are listed in the [specification](../spec/spec.md)); clocks and mispredictions of directed loops (`tb/test_front.py`) |

`scripts/run_all.sh` repeats them. Every unit is lint-clean with `-Wall` and passes generic synthesis.
The clock rate has not been measured.

## Paging

The programs run with their pages scattered over physical memory. Registers, flags and memory agree with Unicorn, the
dirty bits are the same, and every accessed bit of Unicorn is set (speculative walks set more). A page fault is at the
same instruction with the same CR2. Unicorn stays at privilege level 0 and does not report the error code, so user
pages and error codes are checked only by `tb/tb_mmu.sv`. The C programs take the same clocks as before, with paging
off. Clocks with paging on have not been studied.

Unicorn 2.1.4 returns from a single step into a page fault without reporting it, so the bench confirms a fault with a
second emulator instance. It also reads ahead into a missing code page and then does nothing; the bench lets the
stepping instance see that page.

Found while testing: a waiting younger store could keep the oldest store from ever being dispatched for its
translation (a hang), and a reserved bit in a page directory entry gave an error code with P = 0.

Longest path: `p6_mmu` 26 gates, `p6_tlb` 21. `p6_mob` went from 96 to 121 gates with the walker's port (113 after the exception work, which added writes to that port; `p6_sys` has 34). The longest
path still runs through the store search and commit logic, and it returns to 96 when the port is taken out, but the
reason for the difference is not understood.

## Exceptions

Unicorn does not deliver exceptions through the IDT. `tb/gen_exc.py` lists the vectors and error codes that V3 asks
for, the bench checks that Unicorn raises each exception at the same instruction, builds the stack frame itself
and lets Unicorn run the handler and IRET. So the frame and the error codes are checked against the reading of V3
in the test, which has the same author as the RTL, and not against a third party.

Unicorn 2.1.4 quirks that the bench works around: an invalid opcode is returned as an error without the hook;
with paging it touches the `until` address, which turns the next fault into a double fault, and overwrites CR2;
a fetch from a missing page comes back as a double fault, so the bench checks those in the page table; it exposes RF in PUSHFD
after IRET; it does not set the accessed bit on IRET.

Not covered by a test: double fault from page faults, shutdown, the checks of IRET and of the TSS stack on bad
selectors, LTR of a wrong descriptor type, CR0 and CR4 reserved bits.

## Interrupts

The bench raises INTR with ten vectors and NMI at random clocks and builds the interrupt frame in the reference where
the core took the interrupt: between instructions, and between the iterations of REP MOVS and STOS, to which it
steps the reference. It checks that IF was set, that nothing came in the shadow of STI or inside an NMI handler and
that a request is served within 3,000 clocks. About 3,000 interrupts and 500 NMIs are taken in the 200 programs with interrupts of a regression run.
The clocks from a request to the handler were not measured.

## Segment registers

Loads, stores, stack changes and far transfers agree with Unicorn in 300 real-mode programs and in the protected-mode
cases of the exception programs, which also load bad descriptors and return to level 3. Every load and store is checked against
limit and rights; Unicorn checks neither, so those faults are listed by the test from Volume 3. Unicorn does not set the accessed bit
on IRET or far transfers, so the bench does. On an outward
return it keeps the RPL bits of a null FS or GS but not of DS or ES; the core gives selector 0 to all four (ASSUMPTION P23).

## Real mode

The real-mode programs also raise software interrupts, divide errors and invalid opcodes, use POPF and IRET, and half
of them take INTR and NMI. Registers, flags and memory agree with Unicorn; the bench builds the interrupt frame.
DOS itself has not been run.

## x87

`p6_fpx` agrees with the Intel processor of the test machine on a million operations of 20 kinds, and has the latencies
of OPT table 2-1. In the core, random programs with loops and data-dependent branches agree with Unicorn in integer
registers, x87 registers, TOP, tags and memory. Unicorn keeps no exception flags and no C1, so those are checked only at
block level. It also differs from the processor in two places, which the bench works around: it does not quiet a
signaling NaN on a load, and it changes the condition codes on FSQRT of a negative number.

Not measured: the longest path through `p6_fpx` and port 0, and clocks of floating-point programs. The arithmetic is
that of the Pentium's unit in stages that have not been balanced for timing.

## Second-level cache

Clocks of the C programs with and without `p6_l2` (`lockstep -l N`, where N is the clocks until memory answers):

| Program | 20, without | 20, with | 50, without | 50, with | 100, without | 100, with |
|---|---|---|---|---|---|---|
| WALK (64 KB) | 51,600 | 54,403 | 97,980 | 69,931 | 175,280 | 95,811 |
| SORT | 186,796 | 186,865 | 188,684 | 188,955 | 193,784 | 194,016 |
| LZ | 111,006 | 111,092 | 112,338 | 112,505 | 116,864 | 117,093 |

The other programs behave like SORT and LZ: their data fits the first level, and the second adds its time to the few
misses, at most 0.6%. On WALK the second level loses 5% when memory answers after 20 clocks and saves 29% at 50 and 45%
at 100. The bench memory takes any number of requests and accepts write backs at once, which flatters the case without
a second level. A P6 on its 60 or 66 MHz bus waits longer than 20 core clocks for memory.

Two things were needed to get there. The first version handled one hit every several clocks and wrote lines through the
read port, and WALK took 70,849 clocks at 20. Hits now follow each other and a separate unit writes lines.

Writing the bench found a fault between the two cache levels: a snoop that only reads a line took the data of a pending
eviction, and the eviction was still sent afterwards. The second level then held the line as modified while the other
processor had a copy. `p6_mob` now drops the eviction on any snoop that takes its data.

## Pipeline

The core has the twelve stages of the P6 ([specification](../spec/spec.md)). It had nine: the predictor's answer and the cache
read shared a clock, so did instruction lengths and field extraction, and results went into the reorder buffer at the end of execution.

`tb/test_front.py` follows the first instruction after a restart of fetching. It is in stages 1 to 12 in twelve
consecutive clocks, after a misprediction and after a branch that the predictor did not know. So a misprediction loses at least nine clocks
and an unknown branch six, Intel's numbers. A predicted jump still loses one clock, dependent ALU operations none, and a load takes three.

| Longest path, two-input gates | Nine stages | Twelve stages |
|---|---|---|
| `p6_fetch` | 254 | 83 |
| `p6_bpu` | 228 | 64 |
| `p6_rs`, wake-up and selection | about 270 | 49 |
| `p6_front` | 63 | 60 |

Most of the gain comes from two chains that became parallel. The length of an instruction is now found at every byte of the packet at once, instead of one
instruction after the other, and the predictor looks for its first taken branch over byte positions instead of 16 ways in turn.
The paths are measured inside each unit with a run of ABC that keeps the depth. Paths through several units are not included, and gate counts
are not a clock rate. The other units: `p6_mob` 96 (before paging; see above), `p6_rat` 78, `p6_rob` 65, `p6_port0` 64, `p6_port1` 32, `p6_icache` 22.

The reservation station compared its 20 entries one after the other to find the oldest. A matrix now holds which of two
entries is older, and all are compared at once. The choice is the same: ten C programs took exactly the same clocks. The balance between ports 0 and 1 no
longer looks at what leaves in the same clock, which shortens the path and makes the programs 1 % faster. The old value is
extrapolated from 85, 139 and 180 gates with 4, 8 and 12 entries, because the measurement with 20 did not finish.

The price is two more clocks per misprediction. The C programs need 2.3 % more clocks in the geometric mean, VM 11 %.

The first version of the added cache stage read 313 instead of about 210 lines in the test of the replacement order: the way was chosen when the line
arrived, after the next access. It is now chosen at the miss.

## Decoder size

The first decoder described the micro-ops of each instruction directly, once for D0, D1, D2 and the sequencer. Now a translator
(`p6_xlat`) finds a line in a microcode memory (`p6_urom`), and `p6_fill` puts registers, sizes and constants in. D0 delivers the
lines of long sequences too, so the sequencer needs no table of its own.

| | Before | Now |
|---|---|---|
| D0, gates | 37,496 | 7,849 |
| D1 and D2, gates each | 9,331 | 2,874 |
| Sequencer, gates | 28,712 | none, part of D0 |
| Decoders together | 84,871 | 13,597 |
| Longest path of D1, gates | 59 | 35 |
| `p6_front`, generic cells of `run_synth.sh` | 1.08 million | 19,058 |
| Synthesis of `p6_front` | 6 minutes | 2 seconds |

Gates are two-input gates and multiplexers after optimization with ABC. The path was measured in a run that keeps the depth
(D1 has 3,459 gates there). Clocks of the C programs did not change. Instructions of more than four micro-ops start one clock
earlier: CMPSB with three NOPs takes 4.1 clocks instead of 5, PUSHAD and POPAD 11 instead of 12.

`tb/tb_decode.sv` compares both decoders over every opcode, register field and operand form with random values:
6.5 million instructions, 11.4 million micro-ops, all equal, and every line is used. The old decoder is kept for this as `tb/p6_flow_ref.sv`.
This shows that nothing changed; that the micro-ops are right is shown by the programs compared with Unicorn.

## Speed of compiled programs

The comparison at P6 RTL revision `1d737460` uses GCC 14.2.0 with
`-O2 -march=pentium -mtune=generic` and the nine small programs from
`tb/bench/bench.c`. Reproduce it with `scripts/compare.sh` after building
the three benches listed there. WALK is the separate large-memory test.

P6 and K5 execute the same binary in lockstep with Unicorn. The script
checks that every retired workload instruction address matches between
them. The interval below starts at retirement of the first instruction
in `entry` and ends at retirement of the last instruction before WBINVD.
The Pentium bench uses a separately compiled RDTSC wrapper around `run()`.
Its ROM clears the linked image through the end of BSS, copies the program
and flushes the cache before entering the benchmark. It checks the result
against Unicorn and reports elapsed clocks as the sole difference from
an expected zero. All nine checksums matched.

| Program | P6 | K5 | Pentium | K5 / P6 | Pentium / P6 |
|---|---|---|---|---|---|
| SORT, quicksort | 177,537 | 145,521 | 174,190 | 0.82 | 0.98 |
| CRC, table lookups | 122,370 | 253,564 | 195,377 | 2.07 | 1.60 |
| LIST, linked list | 57,088 | 155,471 | 130,069 | 2.72 | 2.28 |
| MATRIX, 16-bit product | 67,523 | 118,629 | 182,554 | 1.76 | 2.70 |
| LZ, packer | 102,790 | 131,788 | 167,858 | 1.28 | 1.63 |
| VM, bytecode interpreter | 160,552 | 108,094 | 153,958 | 0.67 | 0.96 |
| CALLS, recursion | 32,586 | 42,973 | 44,964 | 1.32 | 1.38 |
| STRING, words of a text | 171,644 | 225,685 | 248,014 | 1.31 | 1.44 |
| BITS, cipher rounds | 26,381 | 30,155 | 37,670 | 1.14 | 1.43 |
| Geometric mean | | | | 1.34 | 1.52 |

P6 took fewer clocks on seven of nine programs. SORT has data-dependent
branches and VM dispatches many targets through one indirect jump.
Both cost more clocks on P6. The P6 front-end suite passed 119 checks
with L2 disabled, including 215 line reads in the five-line replacement
test and twelve consecutive pipeline stages after both a misprediction
and an unknown branch.

Including boot stub, WBINVD and HLT in the lockstep totals gives ratios
of 1.25 and 1.41. The latter still uses the Pentium's shorter RDTSC
interval. The processors also have different memory models. These are
simulated clock counts, with no physical frequency measurement.

### Historical feature comparisons

Clocks with one feature switched off, second-level cache answering after 20 clocks (`scripts/run_core.sh`):

| Off | SORT | CRC | LIST | MATRIX | LZ | VM | CALLS | STRING | BITS | WALK |
|---|---|---|---|---|---|---|---|---|---|---|
| nothing | 193,471 | 122,238 | 57,941 | 66,762 | 98,482 | 160,766 | 32,901 | 180,267 | 26,516 | 51,600 |
| branch prediction | 280,108 | 204,323 | 126,495 | 147,006 | 164,452 | 255,268 | 82,211 | 390,624 | 30,263 | 61,738 |
| decoders D1 and D2 | 241,847 | 168,361 | 115,715 | 135,898 | 164,133 | 194,512 | 44,400 | 239,184 | 45,264 | 50,719 |
| out-of-order execution | 319,762 | 240,271 | 166,642 | 183,139 | 198,366 | 214,895 | 75,374 | 343,730 | 45,267 | 233,747 |
| store forwarding | 212,500 | 122,238 | 57,941 | 66,831 | 100,060 | 160,766 | 39,387 | 207,950 | 26,516 | 51,600 |
| more than one miss at a time | 193,471 | 122,238 | 57,941 | 66,762 | 98,482 | 160,766 | 32,901 | 180,285 | 26,516 | 184,317 |

WALK reads and writes 64 Kbytes, so it is the one program that misses all the time. Without the predictor
every taken branch waits until it reaches the RAT or executes, which costs more in the longer pipeline.

## What each feature saves

Clocks for the same micro-ops without the front end, from `scripts/run_sim.sh`:

| Test | With | Without |
|---|---|---|
| 300 groups of two ALU operations and a load, out of order or in order | 308 | 908 |
| Chain of loads beside unrelated ALU work, out of order or in order | 907 | 1,806 |
| 200 loads from different lines, L2 latency 6, four misses at a time or one | 946 | 2,812 |
| 100 loads from different lines, latency 40, four misses or one | 1,241 | 4,904 |
| 20 misses of 40 clocks among hits and ALU work, four misses or one | 623 | 1,048 |
| 200 stores, each read back at once, with or without forwarding | 1,004 | 2,019 |

Latencies match the specification: ALU 1, multiply 4 (one per clock), load 3. The divide micro-op takes 17, 21 or 37
clocks, which leaves two clocks for the other micro-ops of a DIV to reach Intel's 19, 23 and 39.

## Deliberate errors

All of these were caught in the end: 21 in the engine and predictor, 25 in the memory order buffer, 20 in the integer units,
32 in the front end and core,
25 in the new decoder and front end, 19 in the stages added
for the twelve-stage pipeline 6 in the selection of the reservation station
and 19 in paging.
Errors that escaped at first led to stronger tests or to the removal of logic that did nothing.

The earlier run of `tb/deliberate_errors.py` caught 134 errors and passed the unchanged control. With the second-level cache, two of its conditions turned out to do nothing and were removed, and one x87 error
needed more integer multiplies in the x87 programs to be caught again.

In the front end they also led to a flaw in the design. The return stack repaired only its position after a misprediction,
so a call on the wrong path destroyed a return address. It also had four entries where the P6 has 16 (FOG 3).
Both are corrected and tested.

## Known limits

- The [formal checks](../plans/formal_plan.md) cover combinational safety and transitions across one clock edge.
- `p6_mob` has the longest path measured inside a unit, 113 gates. Neither it nor the paths between units have been worked on.
- Code write replay has directed coverage with L2 enabled.
- The optional split-transaction bus uses core-clock handshakes. Its longest path is unmeasured.
- Unicorn 2.1.4 computes wrong SF and PF for a locked NEG and rejects F6 /1; the bench runs the first without its prefix,
  and the second is not tested.
- Stores and loads in the same cache bank share it, and loads go first (P8): 200 pairs take 364 clocks
  instead of 221 in different banks.

## Follow-up verification on PR 739

The integrated build passed 59 directed images in `tb/test_protection.py`, including 17
x87 constant and transcendental cases checked at single precision. It also passed 120
exception programs (1,001 interrupts and 497 NMIs), 40 real-mode, 40 x87 and 70 paging
programs. The decoder comparison passed 643,840 instructions at +n=10.
Earlier timing tables predate these changes. Full x87 accuracy, hardware timing and PC
boot remain unverified. See the [handoff](../plans/handoff.md) for open features.

The BUS=1 build passed all 66 images after adding seven debug cases. Six
random programs (seeds 1–3, 1,500 generator iterations in each operand size)
passed in lockstep with randomized memory waits. The separate bus tests
passed at IOQ=1 and IOQ=4. The updated decoder matched 1,169,867 micro-ops
in the same 643,840-instruction sweep. Lint, the ROB control proof and
generic synthesis of the bus, system and core wrappers passed.

### Package reset and scalar I/O

The package test (`scripts/run_reset.sh`) passed in 2,400 core clocks with a
256 KiB L2, including tag initialization, 12 line reads and four I/O transfers.
The ROM enters protected mode and halts at F012Bh. All 74 directed images
passed with the transaction bus, including last-branch recording, branch
stepping, scalar I/O and user-mode TSS bitmap checks. Both package sizes
passed lint. The 512 KiB configuration has no reset timing result yet.

The bus build passed 78 images after adding INS and OUTS. The additional
tests cover zero-count REP, reverse traversal, an unaligned transfer spanning
two lines, 16-bit index wrap, and an OUTS segment fault before a port write.
The decoder comparison and the RAT, RS and ROB control proofs passed.

### Virtual interrupts, descriptor registers and task switches

The bus build passed 88 directed images after adding virtual interrupts
and descriptor-register transfers. The decoder sweep matched 1,170,424
micro-ops across 643,840 instructions. The hardware task-switch build
passed 12 additional cases covering direct transfers, GDT and IDT task
gates, nested IRET, 16-bit TSS state, error-code delivery, the debug trap,
and selector faults before and after changing TR. Lint and generic
synthesis of p6_sys, p6_ooo and the two wrappers passed. These tests use
a common address space.

### Selector queries, paged tasks and cache maintenance

The selector build passed five programs for VERR, VERW, LAR, LSL and ARPL.
The decoder sweep matched 1,175,174 micro-ops across 643,840 instructions.
The cache build passed those and the preceding 100 images. Separate runs
passed two CPL 3 cache faults, INVD (4,556 clocks), WBINVD followed by INVD
(9,039 clocks), a nested task switch between two page directories and a
fault while reading the incoming TSS. The cache images allow 6,000 clocks
between retirements for the L2 scan. Other images retain the 3,000-clock
watchdog.

Generic synthesis and connectivity checks passed for the cache units,
bus and wrappers. The serial x87 assist passed after merging duplicate
arithmetic before the connectivity check. Native Yosys 0.72+148 reported
7,161 MB peak memory for that unit alone.

### Machine-check reporting

The bus build passed 118 directed programs. Seven new cases cover CPUID
and MCG_CAP, recording and clearing corrected errors, #MC delivery and
return, and invalid MSR accesses. The separate bank test verified shutdown
with CR4.MCE clear, nested shutdown and first-error preservation. Errors
came from the test device at port 501h. The reset ROM passed in 2,400
clocks. Lint, generic synthesis of the changed units, both bus queue
depths and two L2 seeds at two set counts passed.

### Local APIC and protection

The APIC build passed all 132 images, including signed bounds, INTO,
alignment, APICBASE relocation and disable, a self-directed IPI, a timer
interrupt and a performance-counter overflow. The handlers checked ISR
state and EOI. The updated decoder sweep matched 1,175,809 micro-ops for
643,840 instructions. The reset ROM, lint and generic synthesis of the
APIC, MSR, MOB, system, front-end and wrapper logic passed.

### Memory type registers

The BUS=1 build passed 147 self-checking programs, including 15 new
memory-type cases. Those 15 also passed with randomized grants. The
register bench covered all 88 fixed ranges, eight variable pairs and
page cache controls. The reset ROM verified that MTRRs start disabled
and configured write-back memory before entering protected mode.

### Translation invalidation

Nine randomized MMU seeds passed with 1,116,791 translations and
296,580 faults. A directed case invalidates a page in the clock when
the old walk would fill an empty slot. The test generator keeps
non-PAE page tables distinct so that a PTE update followed by one
INVLPG invalidates every affected mapping. The core also passed 12
paged programs against Unicorn and two that edit their own tables.

### Write combining and device reads

The BUS=1 core passed 153 self-checking programs. Four overlapping WC
stores produced one masked transaction (800000ffh). The WT and WP cases
each observed one full-line read for two loads, a byte write, then a
fresh read. The #AC and split-page #PF cases check the external trace
as well as the exception frame. Both exposed extra reads before the
fix. With both pages present the split load reads each half once.

The fetch bench passed 9,000,010 instructions over nine seeds. It now
compares the ModR/M mode bits only when the instruction has a ModR/M
byte, just as it does for the register fields. The package ROM took
2,430 clocks, nine line reads and 54 direct reads after throttling
uncached fetches. The MOB bench passed 200,000 micro-ops each with and
without a second writer, including 49,256 snoops in the shared run.

### Engine control across clock edges

Both modes of [the formal checks](../plans/formal_plan.md) passed for
the production RAT, 20-entry reservation station and 40-entry reorder
buffer. Native Yosys reported peak memory of 198, 6,877 and 4,162 MB
respectively for the transition proofs. The full regression runs these
sequentially. The tests cover one transition from an arbitrary state.
Recovery across multiple units remains open.

### Filtering stores to fetched code

The first implementation recorded a bit per physical page index. Writing
a list node beside code could therefore flush the pipeline on every
iteration. The revised filter requires a match on both a page index
and a line index. A trial using only the line index split the WC test's
single transaction into two because 4000h and 6000h collided. The two
bitmaps preserve write combining in that test.

The table compares the page filter at a69e3df2 with the combined filter.
Both runs used the same ten images from GCC 14.2.0, BUS=1, 256 KiB L2,
and `lockstep -l 20 -stall 30000`. All ten matched Unicorn in both runs.
Each pair retired the same number of instructions and micro-ops. The
clocks include the final WBINVD with the full L2 scan and dirty writes.
The 3,000-clock default watchdog fired during that scan in the first
run. Only the compiled benchmark commands use the longer timeout.
These ratios measure simulated clocks. They do not account for changes
in maximum clock frequency.

| Program | Page filter clocks | Page and line clocks | Speedup |
| --- | ---: | ---: | ---: |
| SORT | 274,935 | 183,313 | 1.50 |
| CRC | 170,020 | 128,052 | 1.33 |
| LIST | 278,149 | 64,074 | 4.34 |
| MATRIX | 96,463 | 74,216 | 1.30 |
| LZ | 179,602 | 109,195 | 1.64 |
| VM | 270,085 | 165,277 | 1.63 |
| CALLS | 37,632 | 37,632 | 1.00 |
| STRING | 208,402 | 177,245 | 1.18 |
| BITS | 31,030 | 31,030 | 1.00 |
| WALK | 79,614 | 74,151 | 1.07 |
| Geometric mean | | | 1.44 |

The combined filter also passed 154 directed programs, including
self-modification through a virtual alias and across a line boundary.
Lint and generic synthesis passed for the changed MOB.

### Restarting REP after an interrupt

The BUS=1 run passed 156 directed programs and 200 exception programs,
including 1,863 maskable interrupts and 932 NMIs. The single-step case
checks TF and RF after one of two MOVSD iterations. An INT after the
completed copy checks that RF clears on the internal exit branch. The
reference bench retains IRET's restored RF separately until the next
instruction completes, because Unicorn otherwise exposes it in PUSHFD.
The decoder comparison passed 643,840 instructions and 1,175,809 micro-ops.

### External x87 error handling

The package exposes IGNNE# alongside FERR#. All 158 directed programs
passed on the bus build. With no service, the legacy test stopped at
WAIT for the entire 500-clock watchdog interval. A controller asserting
IGNNE# after 64 clocks of FERR# let the same image complete and clear
the pending status. The native case still delivered #MF with IGNNE#
low. Both cases also passed with randomized bus waits. The ROB
single-cycle proof checks the pending-error restriction on all three
retirement slots. Lint and synthesis checks passed for the engine,
core and package. The reset ROM reached HLT in 2,430 clocks.

Before adding the pin, the REP build also passed 210 paging programs,
50 x87 programs, 50 real-mode programs and 60 randomized integer
programs. The ten C benchmarks reproduced the combined-filter clocks.

### Atomic instructions and descriptor updates

In the BUS=1 bench, 175 directed images passed with a delayed exclusive
grant. The uncached split XCHG trace showed grant, two reads, two masked
writes and release in that order. When its second page was read-only,
the previous implementation issued both reads before #PF. The corrected
XCHG, ADD and SHL traces show zero device transfers. The LDT trace shows
a second descriptor read under grant before the accessed-bit write.
A failed busy-bit write left TR unchanged.

The five locked operations in `lock_rmw` took 290 clocks with the grant
on the seventh request clock, compared with 190 clocks at e088476a where
the prefix was ignored. This includes serializing WB operands. The model
depends on external arbitration for exclusion. The bench delays grants
but does not simulate two contending CPUs.

The decoder matched 1,175,809 micro-ops from 643,840 instructions. Lint
and generic synthesis checks passed for the front end, MOB, MMU, system
sequencer, core wiring and package.

### Restarting a paged task switch

At 3df3c530 both injected faults reached the handler with partially
saved task state. With write translations checked first, the outgoing TSS
crossing into an absent page and the busy-bit write to a read-only GDT
raised #PF with the expected CR2 and error codes 2 and 3 respectively.
The handlers verified the original TR, saved EIP, backlink and both busy
bits, repaired the PTE, invalidated the translation and retried via IRETD.
The nested tasks returned successfully in 1,637 and 1,633 clocks. The
fault-free paged round trip grew from 1,137 to 1,202 clocks. The incoming
TSS fault still took 592 clocks.

### Accessed bits on a write fault

The PAE program generated with seed 203 exposed a difference at physical
address 202380h. A read-modify-write to a readable but protected page now
sets A and leaves D clear. The same image matched Unicorn and reported
#PF(3) at EIP 10e33h with CR2 7000ch. Directed MMU tests check both 4 KB
and 4 MB leaves. Nine seeds passed 1,116,791 translations. The MOB passed
400,001 micro-ops across two runs of seed 7, including 49,633 snoops.

The BUS=1 run passed 177 directed images, 210 paging programs, 50 real-mode
programs, 50 x87 programs and 60 random integer programs. Lint and generic
synthesis checks passed for the changed MMU and system sequencer.

### FreeDOS loader

The BUS=1 core ran the unmodified 512-byte FreeDOS 1.3 boot sector
from `144m/x86BOOT.img` in the official Floppy Edition archive. The
fixture starts at 1000:0000, sets up minimal INT 10h and INT 13h
services and transfers control to 0000:7c00. Sector reads copy data
from a RAM-backed disk. The core executes the loader and BIOS code
without emulator stepping. A DR0 execution breakpoint at linear 600h
checks that the loader transferred control to 0060:0000. The handler
compares the 46,485 bytes in memory with an independent FAT12 extraction
of KERNEL.SYS before reaching the designated HLT.

The run took 429,042 clocks, including the check, or 452,723 clocks
with random delays at seed 13. Both retired 131,253 instructions and
906,506 micro-ops. Flipping one bit in the first sector of the guest's
kernel copy produced the failure HLT at BEh instead of BCh, which the
runner rejected. This first test ends before kernel execution.

The second test restores the guest registers and disarms the execution
breakpoint after the byte comparison. The BIOS reports 640 KiB via INT 12h
and the BIOS data area. The CPU then runs the original kernel until its
INT 10h teletype output matches `FreeDOS kernel 2043`. Each run retired
1,287,167 instructions and 3,552,455 micro-ops. Fixed latency took
3,025,803 clocks and randomized grants at seed 13 took 3,060,864 clocks.
Neither test covers BIOS POST, a physical floppy controller or a DOS prompt.

### Package lock arbitration

`scripts/run_reset.sh` runs two ROMs from the reset vector. The baseline
still ends at F012Bh after 2,430 clocks. The second reaches the same HLT
after 2,514 clocks. Before enabling caching it performs XCHG and LOCK ADD
across a 32-byte boundary. The memory agent changes the dword immediately
before each grant. The checks require two reads and two masked writes
under each grant, the exchanged value in EAX, and the entire new dword
at release. ADD carries across the split. This tests one processor against
an external memory agent.

On the revised RTL all ten BUS=1 C benchmarks reproduced the previous
clock counts. The exception suite passed 200 programs including 1,794
maskable interrupts and 852 NMIs.

As a negative control, changing only the expected final version digit to
4 reached the failure halt at 132h and the runner rejected it. All six
control proofs passed on the updated micro-op layout, comprising the
single-state and transition checks for the register alias table,
reservation station and reorder buffer.

### FreeDOS shell and command execution

The shell fixture extracts KERNEL.SYS and FREEDOS/BIN/COMMAND.COM from
the pinned 1.3 boot floppy by following the FAT12 chain of each directory
and file. A new volume keeps the original boot sector and packs the two
unmodified binaries and minimal startup files into the first 640 sectors.
The BIOS supplies these sectors from A0000h through EFFFFh. It reports
640 KiB of conventional memory. INT 16h advances the simulated BIOS tick
count during polling. The RTC is fixed and no PC timer interrupts are
needed in this test.

After comparing the entire kernel at its entry point, the fixture waits
for the first drive prompt before supplying the four scan-code and ASCII
pairs for VER and Enter. It ignores the version text printed at startup.
Success requires the version string after Enter, a second prompt and the
designated HLT. The observed output included

```text
A:\>ver

FreeCom version 0.85a - WATCOMC - XMS_Swap [Jul 10 2021 19:28:06]
A:\>
```

The BUS=1 fixture retired 2,288,474 instructions and 5,655,227 micro-ops
in both runs. Fixed latency took 5,845,320 clocks. Randomized grants at
seed 13 took 5,903,146 clocks. These are self-checking guest runs with
the BIOS and command interpreter executing on the RTL. Unicorn does
not step the guest in this mode.

### FreeDOS from the package reset vector

The package reached the second prompt and halted at the expected offset
02C8h after 5,876,881 clocks. The agent counted 13,144 line reads and 1,618
complete writebacks. It supplies read data in critical-word-first order
and accepts the four beats of each dirty line. The console text above
also appeared through I/O port E9h on this run.

This path starts with the reset alias at FFFFFFF0h and no injected
registers, lockstep header or preloaded sector at 7C00h. Firmware reloads
CS, enables WB caching, installs the BIOS services and reads the boot
sector via INT 13h. The memory agent models a one-MiB address space.
The compact RAM disk and scripted BIOS remain part of the test bench.
This verifies the transaction interface and the boot path through VER.
Pin timing, a complete chipset and general PC hardware compatibility
remain open.

### Performance monitoring

The two 40-bit counters now select 18 events from V3 table B-1.
The BUS=1 build passed 201 directed protection and system programs.
The 25 counter programs also passed with memory delay seeds 1, 5, 13
and 77. They include a stale BTB entry after a code write, taken and
fall-through mispredictions, partial-register and resource stalls,
a masked self-IPI, software INT exclusion, dual counters, edge and
threshold operation, and CPL3 RDPMC with and without CR4.PCE.

The rename and retirement combinational proofs passed, including
exclusion of double attribution for stalls and matching the taken and
mispredicted properties to the same retiring branch. Lint and generic
synthesis passed for the changed units and their integration. All ten
BUS=1 C benchmarks reproduced the earlier clock, instruction, micro-op,
branch and cache miss counts. These comparisons test simulated throughput.
Physical clock frequency and event timing against silicon remain open.

### Application processor startup

The package now samples an externally selected bootstrap role at reset.
The single-processor and atomic ROMs still completed in 2,430 and 2,514
clocks. Application processor 3 waited through INIT, a message to another
processor and a level-triggered message. A startup IPI selecting page 81h
at clock 2,200 produced a halt at clock 2,253. Sending it at clock 24
during L2 initialization produced a halt at clock 2,103. Each case
checked for premature requests, the first fetch at 81000h, CS = 8100h,
EDX = 617h, APICBASE = FEE00800h, a port write and a halt. A second
startup vector sent immediately and again 16 clocks later had no effect.

In the paired test, two instances of `p6_chip` share a ROM. The bootstrap
processor writes the APIC interrupt command registers. The bench relays
the resulting INIT and startup messages under delayed acknowledgement.
The AP signals completion through port 80h, releasing the bootstrap
processor's pending input operation. Both processors halted successfully
by clock 2,460. This tests the startup handshake with externally assigned
roles. Multiprocessor shared-memory ordering requires separate verification.

On the startup build, all 201 BUS=1 directed system programs and ten
C benchmark logs matched the preceding results. FreeDOS again ran VER
and returned to the prompt in 5,876,881 clocks. Lint and generic synthesis
of the package, core, APIC, MSR and system logic passed.

### Dynamic bootstrap election

The election test held off all boot grants until clock 2,120, after L2
initialization. Neither package fetched early. ID 8 won the first grant,
ID 3 completed its BIPI, and ID 8 completed its FIPI at clock 2,126.
The externally supplied bootstrap roles were reversed deliberately.
The elected processor then sent INIT and SIPI through its own local APIC.
Both packages halted successfully by clock 2,535.

The controller bench exercised all 15 legal IDs as first sender and
four shutdown cases. The three-agent bounded proof passed through ten
samples. Releasing the winner before FIPI in a temporary copy of the
controller caused the proof to fail. Lint and synthesis of the controller
and package passed. Arbitration, checksum validation and distribution
of a common bus error are the external APIC agent's responsibility.
With external roles selected, FreeDOS still booted and returned to the
prompt after VER in 5,876,881 clocks.

### INIT from protected mode and a halted application processor

The ROM entered a protected-mode loop with a dirty line at 7000h, an
x87 operand, control word 077Fh, enabled write-back MTRRs and PMC0 set
to 13579h. At clock 2,464 the agent delivered INIT. The reset-vector
code checked the signature, integer registers, CR0, MTRR default type,
PMC0, dirty data, x87 TOP, control word and integer conversion of the
preserved operand. Holding the pin for 12 clocks completed in 2,724
clocks. The APIC message case completed in 2,715 clocks.

A separate AP halted after entering on vector 81h. It received INIT,
waited without fetching until a new SIPI 64 clocks later and ran from
page 82h. It signalled with a different port value and halted at clock
2,352. The package also booted FreeDOS and completed VER in 5,876,881
clocks. INIT during an unresponsive device transaction, competing bus
ownership and simultaneous exception delivery remain unverified.

The ROB combinational, general transition and dedicated INIT proofs
passed. The INIT proof rejected a temporary change that cleared the x87
registers on both resets. Lint and generic synthesis of the engine,
system logic, core and package passed. All 201 BUS=1 system program
logs and all ten compiled benchmark logs matched the previous build.

### Privilege stacks and simultaneous faults

The BUS=1 bench passed 243 protected-mode and system programs. Of the
42 new programs, 32 enter a call or interrupt gate from ring 3 with an
out-of-range target and vary the TSS, stack selector and descriptors.
A separate ring-0 handler checks the error code, saved instruction,
original privilege and stack pointer and both descriptor accessed bits.
Six exercise outer returns. Four successful transfers cover SP0 in a
16-bit TSS and nested ring 3 to 1 to 0 gates with both TSS formats.

The previous build failed 34 of the first 40 cases. The expected fault
order follows the Pentium Pro V2 instruction descriptions and has not
been checked on original silicon. All ten C benchmark logs matched,
and the 200 exception programs took 1,794 interrupts and 852 NMIs.
Lint and generic synthesis of the system unit passed.

### Snoop between the halves of a device read

The bus agent withholds grants after the low two bytes at 6FFEh and
invalidates their line before granting the high two bytes at 7000h.
Before the fix both UC and WC repeated the low transfer despite returning
the expected register value. The test compares the complete sequence
of memory types, physical lines and byte masks. UC and WC must each
read the low bytes once. WT and WP must fetch the clean line again.
All four must read the UC high bytes once. With the high page absent,
all four must raise #PF at 7000h without making a direct data transfer.

The initial snoop correction passed 18 MOB runs totaling 3,600,004
micro-ops and 443,617 snoops. These random runs use WB traffic.
The four direct-read cases also passed with 25 randomized delay seeds
each on BUS=1. This tests invalidation between grants. It does not
model arbitrary external modification of a device during a read.

### INIT while a write is stalled

The package test exposed a progress failure before INIT was asserted.
A head read requested the direct port at clocks 2,490, 2,493, 2,496
and so on. The agent granted every clock except multiples of three.
The first transfer still had not happened at clock 30,000. A temporary
five-clock schedule confirmed that the instruction could otherwise
complete. Holding the read in M2 fixes the original three-clock case
without changing the agent's grant pattern.

The agent now also withholds the port or memory grant for 64 clocks,
asserts INIT for 12 clocks and pulses NMI two clocks after INIT starts.
For OUT it checks that the request, port and value remain stable. For
a locked XCHG spanning lines at 601Eh, the pause starts between the
two writes. The agent checks continuous lock ownership, all four
transfers, the final dword and release before the reset fetch.
Both fixtures reached the warm reset handler, verified preserved
state and halted at clocks 2,739 and 2,811 respectively. All eleven
package tests passed. This covers bounded delay and an NMI pulse with
INIT already pending. There is no timeout recovery for a device that
never grants the request.

After the grant fix, both the default and BUS=1 benches passed all 265
directed programs. Nine store cases combine UC with UC, WC, WT, WP
or WB across a page boundary and verify masked transfers and readback.
Five more cases omit the upper mapping and verify #PF with error 2,
CR2 = 7000h, unchanged low bytes and no direct writes.
The BUS=1 build repeated the 100 delayed snoop cases and matched all
ten previous C benchmark logs. Two more MOB runs passed 400,000
micro-ops with 49,256 snoops. Lint and generic synthesis of the MOB,
core and package passed. FreeDOS booted and returned to the prompt
after VER in 5,876,881 clocks on the revised package.

### Unmasked rounding and x87 retirement

The host reference generator now varies FCW.OM, UM and PM independently
alongside precision and rounding. It captures the status with FNSTSW
and clears the pending exception before reading an 80-bit register.
The reference here was an AMD EPYC 9V74. The mixed-mask million-vector
input included 1,120 unmasked register overflows, 3,233 register
underflows, 3,724 memory overflows, 10,296 memory underflows and
122,215 unmasked precision indications. Flags can overlap. These are
input counts before the testbench cancels operations.

Register overflow and underflow exercise exponent adjustment by 24,576.
The unit bench compares exception bits and C1 even when the core must
suppress a store. The retirement proof checks that precision alone cannot
abort an operation, that a range-only abort requires a single or double
memory conversion and that a later waiting instruction cannot retire
through a pending error with native exception delivery enabled.

The previous RTL failed all 34 directed programs. The handler checks
the saved WAIT address, status and TOP before clearing #MF and inspecting
the destination. The cases include half-ulp additions at 24, 53 and
64 bits under all four rounding modes, integer and single precision
conversions, FRNDINT, packed BCD and exact register overflow and
underflow. FBSTP initially lost C1 during high-word extraction despite
storing the right digits. With an input of 1.5 the host reported 82A0h
for nearest and upward rounding and 80A0h for downward and truncation.

Both million-vector runs passed. With 54 directed latency operations
included, the masked run checked 997,566 results and cancelled 2,488.
The mixed-mask run checked 997,532 and cancelled 2,522. Square root
took 70 clocks and FRNDINT took three with 20 completing in 22 clocks.
These are simulated latencies. Original Pentium Pro measurements and
exhaustive coverage of simultaneous exceptions remain open.

The default and BUS=1 configurations each passed 299 directed programs.
The latter also passed 100 random x87 programs against Unicorn and
matched all ten previous C benchmark logs. Lint and generic synthesis
of the arithmetic unit, port 0 and out-of-order engine passed.
The combinational and transition proofs for retirement and the dedicated
INIT proof passed. All eleven package fixtures passed. FreeDOS booted
from reset, executed VER and returned to the prompt in 5,876,881 clocks.

### External interrupt acknowledge

The reset bench starts a protected-mode ROM, sets IF and halts. The
controller raises INTR, withdraws it after acceptance and supplies FFh
until the vector 20h response 32 clocks later. The bench requires one
continuous acknowledge and exactly one transfer. The handler checks the
saved CS, IF and return address after HLT. Firmware checks the restored
stack and delivery of a second event injected during the wait.

With legacy INTR the NMI nested at the first instruction of the handler.
Its frame pointed to F0300h with IF clear. The program finished at clock
2,850. With LINT0 in ExtINT mode, a fixed vector 40h arrived during
the wait and ran after the external handler returned. It needed no
additional external acknowledge. This case finished at clock 2,817.
All thirteen package tests passed.

With randomized memory timing the lockstep controller also varies vector
latency from zero to 16 clocks. The BUS=1 core passed 200 exception
programs with 1,907 interrupts and 954 NMIs, all 299 directed programs
and the ten unchanged C benchmark logs. Lint and generic synthesis of
the system unit, core and package passed.

### Hard bus responses, system ordering and INIT

The first machine-check ROM exposed a serialization defect. A load of
9018h sent a request before the preceding WRMSR changed EBL_CR_POWERON.
The hard response arrived 24 clocks before reporting was enabled. The
ROM reached UD2 and double faulted. The alias table now ends the rename
group at the system micro-op and holds allocation until recovery. Both
the single-cycle and transition SAT checks passed, as did generic
synthesis of the engine.

The unmodified instruction sequence now reaches vector 18. Its handler
checks MCG_STATUS, bank zero and the two legacy machine-check aliases.
The package issued two reads at 9018h in each case. The immediate hard
response test finished at 2,670 clocks and the deferred one at 2,682.
Separate IOQ depth 1 and 4 tests check reacquisition of credit and
rejection of stale data. Reissue drains a fill under the assumption of
a successful subsequent response. The error record marks the processor
context corrupt.

The INIT fixture delays the invalid-opcode gate read for 64 clocks,
asserting INIT for 12 clocks starting one clock after the request.
Firmware after restart reads the preserved #UD frame and checks IP,
CS and RF. The handler would generate unexpected I/O if allowed to run.
This fixture finished at 2,769 clocks. All 16 package fixtures passed.

A competing memory agent can now change a byte after invalidating a line
between the two halves of an unaligned access. Eight tests pair UC, WC,
WT or WP on the low page with UC on the high page. The traces check
whether the processor repeats the low read, and that it writes each
half only once. The programs check both the split result and the new
value at the peer address.

With BUS=1 all 313 directed programs passed. The ten C benchmark logs
matched the previous instruction counts, clock counts and miss counts.
Lint and synthesis of the bus, machine-check unit, MSRs, system unit,
core and package passed.

### Clean snoop hits and error signaling

The serialized BUS=1 core passed 200 randomized exception programs
including 1,895 interrupts and 924 NMIs. The changes in the number of
accepted events reflect the new timing of the programs.

The first-level cache can hold clean WT and WP lines absent from L2.
The package now includes the L1 hit in the snoop result. A directed
invalidation hits once, misses on repetition and never requests modified
data. All nine seeds at each of two and four L2 sets passed, including
the random traffic and final comparison with memory.

The package checks BERR on each hard response. Firmware checks that the
status includes bit 29. All 16 fixtures passed. The machine-check bench
runs the 150 MHz watchdog for two full intervals of 10,485,760 clocks.
Progress on the first carry suppresses BINIT. The second carry reports
a timeout with no valid address. A subsequent hard error leaves both
sticky indications set. The bench checks the disabled initiator too.
The outputs signal errors to the platform. The model does not implement
electrical timing or cancellation of outstanding bus requests on BINIT.

FreeDOS booted from the reset vector, executed VER and returned to the
FreeCOM prompt in 5,894,097 clocks with 13,082 line reads and 1,579
writebacks. The previous run needed 5,876,881 clocks. The added 17,216
clocks amount to 0.29% over the full boot and command window.

Lint passed. Generic synthesis passed for L2, the machine-check and MSR
units, the system sequencer, core and package. As in previous runs the
top-level checks use separately synthesized subunits as black boxes.

Both the default and BUS=1 builds passed 313 directed programs each.
The default build also passed 180 paging programs, 30 page-table editing
programs, 50 x87 programs, 50 real-mode programs and 60 randomized
integer programs. The ten BUS=1 C benchmark logs matched the prior run.

The coupled alias table, reorder buffer and reservation station proof
passed with six reorder entries and three reservation slots. Yosys used
4,709 MB peak memory. The [formal plan](../plans/formal_plan.md) gives
the exact initial-state conditions and scope of this two-sample proof.

### Write-back lock contention and bus control

Run `bash scripts/run_reset.sh --matrix` to build the four combinations
of L2 capacity and bus queue depth. All 20 tests passed in each of the
four configurations. The same protected-mode ROM dirties
a line, executes a locked dword ADD at 6014h and reads the line after a
device handshake. The uncontended case grants ownership immediately.
In the other three cases a competing agent first invalidates the dirty
line, checks the two words it receives, replaces 01234567h with 9876FFFFh
and then grants ownership. It withholds the data handshake every third
clock and checks that a stalled intervention keeps its beat and data.

The peer presents its next invalidation on release. It must receive
01234568h without contention or 98770000h with contention. It then
writes 89ABCDEFh and allows the port read to finish. Firmware verifies
the peer's update and a second, unchanged word in the same line.
The four cases require zero, one, two and one granted fill requests
during ownership, respectively. Deferral keeps the ID for a response
twelve clocks later. Retry requires a second address grant.

Each cell below gives **clocks with exclusive ownership / total package
clocks from reset**. Waiting for the grant takes zero clocks in the
first column and ten clocks in the other three. The absolute totals
include cache initialization and the bench's periodic grants.

| L2 KiB | IOQ | Uncontended | Contended | Contended with retry | Contended with deferral |
| --- | --- | --- | --- | --- | --- |
| 256 | 1 | 14 / 2,472 | 29 / 2,499 | 37 / 2,505 | 41 / 2,514 |
| 256 | 4 | 14 / 2,460 | 30 / 2,484 | 38 / 2,493 | 42 / 2,499 |
| 512 | 1 | 14 / 4,524 | 29 / 4,554 | 37 / 4,557 | 41 / 4,563 |
| 512 | 4 | 14 / 4,509 | 29 / 4,530 | 37 / 4,539 | 41 / 4,542 |

The measurement bounds how long the modeled global grant blocks the
waiting peer for this workload. It does not measure an alternative
cache-local locking implementation or hardware pin timing.

The [bus proof](../plans/formal_plan.md) passed at IOQ depths 1 and 4.
Verilator lint and generic synthesis of the bus passed. In
`python tb/deliberate_errors.py 1 134 135 136 137 138`, the proof
caught overcommitted retry credit, loss of a stalled beat, withdrawal
of a pending address and reuse of a deferred tag. The L2 test caught
a missing clean L1 hit with seed 1. These five additions were checked
separately from the historical deliberate-error suite.

### Write-back lock across two lines

Four additional ROM cases move the dword operand to 601Eh. The competing
agent invalidates the low line and then the high line before grant.
It writes 9876FFFFh so that the locked ADD must propagate a carry into
the second line. At release the peer probes the high line first and
checks for 98770000h across both returned lines. The peer then writes
89ABCDEFh. Firmware checks that value and a guard word on each line.
Retry and deferral target the upper line. The bench counts accepted
requests separately per line and requires 0, 2, 3 and 2 fills in total
for the four cases.

Each cell gives **clocks waiting for the grant + clocks holding it**.

| L2 KiB | IOQ | Uncontended | Contended | With retry | With deferral |
| --- | --- | --- | --- | --- | --- |
| 256 | 1 | 0 + 18 | 19 + 48 | 19 + 56 | 19 + 60 |
| 256 | 4 | 0 + 18 | 18 + 49 | 18 + 57 | 18 + 61 |
| 512 | 1 | 0 + 18 | 18 + 49 | 18 + 57 | 18 + 61 |
| 512 | 4 | 0 + 18 | 20 + 48 | 20 + 56 | 20 + 60 |

All 24 fixtures passed in each of the four configurations, for 96
package runs. These tests use an external agent that honors the grant.
They do not exercise concurrent writeback pressure from a third agent.

### Writeback progress and deferred data

At IOQ depths one and four, the standalone bus bench returned a deferred
instruction fill while each of the four victim beats was stalled in turn.
A competing read of the victim's fourth word and an invalidating snoop
remained blocked through the last beat. Both were accepted on the next
clock. The bench then checked the modified intervention and the read reply.

The [bus proof](../plans/formal_plan.md#split-transaction-bus) passed at
both depths. It checks the victim address, all 256 bits, the order and
content of each beat and exclusion of reads to the victim. The step
count decreases on every clock after acceptance except while waiting
for address grant or data acceptance. At most seven such advancing
clocks are needed in the absence of reset. This bound concerns only the
bus writeback slot.

Six independent changes to temporary copies of the bus at IOQ 4 each
produced a SAT counterexample. They skipped writeback selection on a
response, flipped the victim address low bit, flipped payload bit 211,
released on beat two instead of three, removed the victim read interlock
and overwrote the last word with returning read data.

### Mixed memory types under LOCK and dirty eviction

All 164 runs of `bash scripts/run_reset.sh --matrix` passed. Each of
the four configurations ran 41 tests. The 17 additions exercise a
dirty eviction alone and eight mixed memory layouts with and without
eviction. The timing below measures the simulated package with fixed
stalls. It is specific to this arbitration schedule.

A locked ADD at 9FFEh spans two pages. A variable MTRR selects UC, WC,
WT or WP for one page. The other page uses WB. In the first group the
peer takes the dirty WB line before granting the lock. It combines the
line with the other half in memory and changes 01234567h to 9876FFFFh.
After release the peer must observe 98770000h and intact guard words.
Firmware then reads back the peer's final write of 89ABCDEFh.

Every mixed case requires one WB fill during ownership and three direct
transfers on the other line, in order. These are the locked read, the
locked write and the later read of the peer's update. The agent denies
the write grant for 16 clocks before resuming periodic arbitration.
It checks the address, byte mask and enabled bytes through acceptance.
WT and WP read a clean line. UC and WC read only the requested bytes.

The separate WB eviction test dirties four lines spaced 128 KiB apart
so they map to one L2 set at either capacity. A locked miss at 6014h
requests a fifth line. The bench stalls the dirty victim for 64 clocks,
checks all four beats against the address pattern and submits a snoop
as soon as the lock drops.

Type columns show exclusive clocks with that type on the **low / high**
half. The last two columns are the lock duration and subsequent snoop
wait in the separate WB eviction test, also in clocks.

| L2 KiB | IOQ | UC | WC | WT | WP | WB eviction lock | Snoop wait |
| --- | --- | --- | --- | --- | --- | --- | --- |
| 256 | 1 | 58 / 61 | 59 / 66 | 58 / 61 | 58 / 61 | 108 | 0 |
| 256 | 4 | 55 / 54 | 56 / 58 | 55 / 54 | 55 / 54 | 37 | 50 |
| 512 | 1 | 58 / 61 | 59 / 66 | 58 / 61 | 58 / 61 | 108 | 0 |
| 512 | 4 | 55 / 54 | 56 / 58 | 55 / 54 | 55 / 54 | 37 | 51 |

The second group combines both delays in one instruction. The operand
starts cold at 9876FFFFh. Four dirty lines fill the WB set before the ADD.
The peer probes after release and checks the carry and final reload as
above. IOQ 1 serializes writeback and refill. IOQ 4 allows the direct
write stall to overlap the writeback stall for all 16 clocks in every
layout. The matrix checks this overlap explicitly. The last column
gives the range of snoop wait clocks across the eight layouts.

| L2 KiB | IOQ | UC | WC | WT | WP | Overlap | Snoop wait |
| --- | --- | --- | --- | --- | --- | --- | --- |
| 256 | 1 | 133 / 127 | 134 / 132 | 133 / 127 | 133 / 127 | 0 | 0 |
| 256 | 4 | 62 / 58 | 63 / 62 | 62 / 58 | 62 / 58 | 16 | 26–34 |
| 512 | 1 | 135 / 128 | 136 / 132 | 135 / 128 | 135 / 128 | 0 | 0 |
| 512 | 4 | 62 / 57 | 64 / 61 | 62 / 57 | 62 / 57 | 16 | 26–34 |

As a negative control on 512 KiB with IOQ 4, both WT layouts passed
unchanged. Five separate changes to the eviction firmware were rejected
in both layouts. They changed the starting low word to FFFEh, changed
the high word to 9875h, flipped the high guard's low bit, incremented
the dirty victim data and programmed WP while the peer expected WT.

### Retry and deferral during a mixed locked miss

The package suite now runs 65 cases at each of four configurations.
All 260 passed. I relinked the updated bench against four Verilated
package models and replayed the matrix timing checks on their logs.
The production RTL and ROMs were unchanged. To build from source, run
`bash scripts/run_reset.sh --matrix`.

The 24 additional cases per build use the eight mixed eviction layouts
above. Each injects one response on the WB half of the ADD. Retrying
requires a second request with the same ID, physical address and
ownership bit. The bench withholds grant for the following ten clocks
and checks that the request stays stable. The first replacement word
arrived 17 or 18 clocks after retry. Deferral keeps the original request
and supplies its first word 12 or 96 clocks later. All four beats must
return before lock release. The peer still checks exactly three direct
transfers, including a single write, and verifies the carry and reload.

Each cell gives **exclusive clocks / subsequent snoop wait clocks**
across the eight layouts. Both intervals use simulated core clocks.

| L2 KiB | IOQ | Retry | Defer 12 | Defer 96 |
| --- | --- | --- | --- | --- |
| 256 | 1 | 145–151 / 0 | 139–146 / 0 | 223–230 / 0 |
| 256 | 4 | 76–80 / 8–16 | 70–75 / 14–22 | 154–159 / 0 |
| 512 | 1 | 146–153 / 0 | 140–148 / 0 | 224–232 / 0 |
| 512 | 4 | 75–82 / 8–16 | 69–76 / 14–22 | 153–160 / 0 |

At depth four the retry and short deferral preserved all 16 clocks of
simultaneous direct write and dirty writeback stalls. The long deferral
allowed the victim to drain before the first word arrived, leaving no
overlap and no snoop wait. At depth one both transfers serialized in
all three cases. These checks cover one injected response per miss.
They do not establish forward progress under arbitrary retry sequences.

The bus transition proof and Verilator lint with assertions enabled
passed at depths one and four. The proof checks all five tags through
admission, retry, deferred return and completion. Nine bus mutations
were detected by `python tb/deliberate_errors.py 1 134 135 136 137 139 140 141 142 143`.
The five new cases leave a retry waiting for data, ignore the critical
word offset, drop the shared indication, skip a beat or use the current
address tag for a returning response.

### Progress for competing bus reads

With four queue entries, the old bus picked the lowest queued ID each
time. Data tags 0 and 1 could alternate retries indefinitely while
instruction tag 4 waited. The standalone and integrated L2 tests both
reproduced the problem against the bus from `8f5b5522`. Both saw tag 0
instead of tag 4 after the first two retries.

The bus now advances a read cursor at selection and holds the address
until grant. A second cursor rotates separately when a deferred error
reclaims a queue credit. Neither rotation changes writeback priority.
The [transition proof](../plans/formal_plan.md#split-transaction-bus)
bounds each wait to five eligible turns across the five miss tags.
A read turn requires an available address register and no waiting
writeback address. A credit turn requires space in the queue. This
bound starts after admission to the bus and excludes external stalls.
It cannot guarantee completion when an agent retries forever.

The [L2 and bus test](../tb/tb_l2_bus.sv) queues three cold lines with
different critical words and holds each address for three clocks before
grant. The instruction address now issues third. The agent defers it,
retries data reads six more times, then returns lines in order 1, 4, 0.
The test checks all twelve words on arrival and again as cache hits.
The standalone test also fills the queue before two deferred failures
and checks credit order at both depths.

| Check | Result |
| --- | --- |
| Bus lint with assertions, bus proof and standalone bench | Passed at IOQ 1 and 4 |
| Deliberate errors 134–137 and 139–145 | All 11 caught, including both reversions to fixed priority |
| Integrated L2 and bus | Passed at four sets and IOQ 4 |
| Package matrix | 260 runs passed, all four logs identical to the preceding run |
| BUS=1 core | 313 directed programs passed |
| Ten BUS=1 C workloads at 20 clocks memory latency | All logs matched the previous build, including clocks and misses |

Generic synthesis passed for `p6_bus`. With Yosys 0.72, IOQ 4,
`read_slang --threads 1 --no-implicit-memories` and
`synth -top p6_bus -noabc`, the bus grew from 2,629 to 2,804 generic
cells (+6.7%), including six additional state bits. These counts
describe the unit before technology mapping. They do not measure chip
area or critical path delay.

Full lint passed. FreeDOS 1.3 booted from the package reset vector,
executed VER and returned to the FreeCOM prompt in 5,894,097 clocks.
The clock count, 13,082 line reads and 1,579 writebacks matched the
previous run.

### L2 fetch admission under data pressure

The bus cursor only helps a fetch after L2 submits its miss. At
`2131cf5d`, a second data request could pass an already waiting fetch
at lookup. Data tags also had unconditional priority over the instruction
tag on the L2 miss port. Continuous data traffic could therefore prevent
a fetch from reaching the bus.

The change adds two priority bits. When data or an eviction wins a
lookup against an eligible fetch, that fetch gets the next eligible
non-snoop turn. After a data miss enters the bus ahead of an eligible
instruction miss, tag 4 gets the next eligible offer. Stalled clocks
do not spend either turn. The exact original arbitration is unknown.

The [new bench](../tb/tb_l2_admit.sv) failed on the old lookup order.
It now observes lookup order 0, 4, 1 with an unrelated snoop in between,
then bus admission order 0, 4, 1 after delaying acceptance. A second
case checks that a promoted fetch obtains all four words from an L1
eviction buffer holding newer code. The integrated L2/bus test also
passed with eight retries and a deferred instruction fetch.

The [four-set proof](../plans/formal_plan.md#l2-instruction-fetch-admission)
passed. It checks the priority transitions, snoop precedence and
same-line writeback exclusion. It establishes local bounds in eligible
turns. It leaves completion latency across the entire core open.
`YOSYS=yowasp-yosys python tb/deliberate_errors.py 1 145 146 147 148`
caught the existing bus credit fault and all three new L2 faults. The
latter restore data priority at either arbitration point or let tag 4
bypass a pending writeback.

Full lint, assertion-enabled L2 lint and generic L2 synthesis passed.
With Yosys 0.72, four sets and `synth -top p6_l2 -noabc`, the generic
cell count went from 24,747 to 24,753, including two extra state bits.
This comparison uses a reduced array before technology mapping.
Seeds 1–9 at two and four sets each passed 200,000 clocks of random
traffic per run, including a combined 111,130 fetches and 166,126 snoops.

All 260 package cases and 313 BUS=1 directed programs passed. The four
package logs and ten BUS=1 C benchmark logs matched `2131cf5d` exactly.
FreeDOS booted from reset, ran VER and returned to the FreeCOM prompt in
5,894,067 clocks, 30 fewer than the preceding run. The 13,082 line reads
and 1,579 writebacks were unchanged. This difference is specific to the
boot fixture and does not establish a general speedup.

## Chip review and guest cache discovery

Intel V2 table 11-10 and the example on pp. 11-77–78 exposed an error
shared by the implementation and its test. CPUID leaf 2 omitted the
large-page data TLB and always described a 256 KiB cache. The corrected
test failed at instruction 23 on the original build. The package now
passes L2_KB through the core and sequencer. The MSR proof checks all
128 result bits for each capacity with unconstrained register state.
The dedicated reset ROM separately checks the result visible to software.
See the [failure note](../../../../failure_notes/2026-12-31-pentium-pro-cache-descriptors.md).

The repeated comparison produced the same clock counts as before the
change. K5 and P6 use matched retirement addresses before WBINVD.
The Pentium uses RDTSC around the workload. P6 used fewer clocks on
seven of nine tests. The two exceptions matter when evaluating speed.

| Workload | P6 | K5 | Pentium | K5/P6 | Pentium/P6 |
| --- | ---: | ---: | ---: | ---: | ---: |
| SORT | 177537 | 145521 | 174190 | 0.82 | 0.98 |
| VM | 160552 | 108094 | 153958 | 0.67 | 0.96 |
| Geometric mean across nine | | | | 1.34 | 1.52 |

The results in this report accumulate over multiple runs. The cache
discovery change passed lint, eight CPUID proofs and synthesis checks
for p6_msr, p6_sys, p6_core, p6_chip, p6_bpu, p6_len and p6_predec.
All 23 synthesis targets have completed across revisions. Wrapper checks
use black boxes and some arrays use reduced dimensions. The complete
suite has yet to run in one invocation at this revision.

### Regression after the identification fix

- Both the default and BUS=1 builds passed 313 directed programs each.
  The ten BUS=1 benchmark logs matched the preceding build.
- The default build passed 240 random integer programs (seeds 1–60 and
  1001–1060 in both operand sizes), 400 exception programs (3,858
  interrupts and 1,657 NMIs), 180 paged programs, 30 page-table editors,
  50 real-mode programs and 50 x87 programs. The latter suites use
  test_exc.sh, test_paging.sh, test_real.sh and test_fp.sh with arguments
  100, 30, 50 and 50 respectively.
- All 66 package cases passed at each L2 size and IOQ depth (264 runs).
  Removing the added discovery case reproduced all four previous logs.
- The default lockstep FreeDOS shell completed 2,288,474 instructions in
  5,841,836 clocks. From package reset, VER returned to the prompt in
  5,894,067 clocks with 13,082 line reads and 1,579 writebacks.
