# Verification report: AMD-K6-2

Report of 28 December 2026 on both kinds of Model 8. Command: `scripts/run_all.sh`. The tests of the
[K6](../../amd_k6/report/final_report.md) run again with `GEN` 1 (Model 8/[7:0]) and 2 (Model 8/[F:8]); the
[test plan](../plans/testplan.md) lists what each compares with.

## Results

Two numbers stand for Model 8/[7:0] and 8/[F:8]. `scripts/run_sim.sh` ran with `SEED=6 COUNT=1500`.

| Check | Against | Result |
| --- | --- | --- |
| Lint, `-Wall` | | Clean for the chip and each new unit |
| 3DNow! units alone | `tb/threednow.h`, exact arithmetic written from 3DN | 111,781,452 operations, 0 wrong. PFRCP 14.95 bits, PFRSQRT 15.89 bits; after the refinement steps 99.82% and 87.16% correctly rounded, the others one unit off |
| Decoder table, lengths, rules | Tables 14 to 17 of DS2, read by `tb/read_tables.py`; Capstone | 13,000 encodings of 867 rows, 16,941 lengths, 124 cases, 0 wrong |
| Execution units and their clocks | Unicorn, the host, tables of OPT | 1,500 programs, 52,077 groups, 6,700 instructions, 39 kinds of operations, 0 wrong |
| Integer programs, microcode, caches | Unicorn | 1,166 programs, 28,289 / 27,563 instructions, 0 wrong |
| Self-modifying code | Unicorn | 500 programs, 14,875 / 14,195 instructions, 0 wrong |
| Rules of the core | DS and DS2 | 341, 0 wrong |
| Real mode | Unicorn | 250 programs, 0 wrong |
| System, protection, segments, switches between modes | DS, DS2, PRM | 208 / 207, 314, 428 and 2,384 rules, 0 wrong |
| Protected mode; tasks and V86 mode | QEMU, all of memory | 500 and 500 programs, 0 wrong |
| Pins, interrupts, SMM, x87 rules of the K6 | DS, DS2 | 1,055 / 1,049 rules, 0 wrong |
| New in the K6-2: steppings, MSRs, prefetching, merge buffer, memory ranges, PFIR, matrix transform | DS2, 3DN, ID, OPT | 95 / 114 rules, 18 / 46 on the bus, 0 wrong |
| x87 programs; MMX programs | The host processor | 150 with 16,448 stores; 150 with 32,369 stores, 0 wrong |
| 3DNow! programs mixed with x87, MMX and integer | The host, with `tb/threednow.h` for 3DNow! | 150 with 66,060 stores, 0 wrong |
| Branch prediction | Rules, and two copies of a program | 17 loops, 9 rules, 124 programs, 0 wrong |
| Bus unit, four settings | Its model of the bus in `amd_k6/tb/biu.cpp` | 0 wrong |
| Pads and boundary scan, whole chip | DS2 table 36 and the instructions of ID | 12 starts for each, 0 wrong |
| Ten more seeds, 9201 to 9210, 700 programs each | As above | 220 runs, 0 errors of the design. In three the oracle QEMU was wrong about random bytes (the K6's report lists them); the comparison was corrected and the three pass |
| Proofs | [formal plan](../plans/formal_plan.md) | `sched`, `tlb`, `itlb`, `biu`, `wmb` proven, the covers reached. `sched` takes 33 minutes alone, longer beside others |
| Synthesis with Yosys | | 19 runs, the whole chip in both kinds included; no latches, no errors |

Programs that an oracle cannot judge are counted as "left" in the output: 40 to 70 of 500 for Unicorn, 10 to 30 for QEMU. The K6's report lists the
reasons. x87 and MMX programs had up to 17 results one unit off the host, in transcendental instructions only.

**The K6 itself** was run again on the shared source: lint, simulation (seed 22), synthesis and all proofs pass. The correction for locked
instructions came after that. It only adds a condition to a branch that needs `GEN` other than 0, so the K6's logic is the same; its lint and
the programs on the core (seed 23) were repeated.

## Speed

AMD's optimization guide prints one listing of ten MMX and 3DNow! instructions clock by clock, and a transform of vertices by a 4x4 matrix in
two versions.

| Program | AMD | This design |
| --- | --- | --- |
| OPT table 5, ten instructions, each operation in each clock | Printed | The same, with C204 |
| Optimized transform, one vertex, all data in the cache | 14 pairs and 2 clocks for PREFETCHW, if no pair is lost at the end of a cache line | 16 clocks at the best of six alignments of the loop that were measured, up to 20 at the others |
| Plain transform, one vertex | Not given; its comments name the stalls | 22 clocks at the best of the six, up to 27 |

`tb/test_new.py` runs both versions on 24 vertices and checks all results and the clocks. AMD's names for the matrix elements in the listings
do not fit its comments; the test uses the offsets that the comments mean.

## What the tests found

| Fault | Found by | Now |
| --- | --- | --- |
| SMIACT# went low while a prefetch of the other data line still waited for the memory control, so that this line came from the wrong memory. Both kinds of Model 8 | Random programs with SMI# and inquiries (four programs) | A waiting prefetch counts as work under way. 18 directed rules, 11 of which fail without the correction |
| A locked instruction first drops its line from the caches and then reads it with LOCK#. A waiting prefetch could bring the line back in between. The write then stayed in the cache, LOCK# stayed low and the processor stopped. Both kinds of Model 8 | One random program of a new seed (9202) | No prefetch starts while a locked read is in the load unit. 24 directed rules; 17 and 14 of them fail without the correction |
| A store was merged into the write buffer while a code fetch of its line was on the bus. The buffer was not visible to that fetch, so old code ran | Self-modifying random programs, Model 8/[F:8] | The buffer takes no store while a line of code is being read |
| The shared MMX units also took an operand from unit Y when Y had no operation, and results were partly 0 | Random MMX programs against the host | They look at the valid bit |
| PREFETCH asked for the start of the line instead of the addressed quadword | Rule from DS2 on the bus | The first transfer is the addressed one |
| INVLPG lost against a CR3 write in the same clock, so that a global page stayed. The microcode never does both at once | Proof `tlb` | INVLPG wins |
| After `k6_mmx` was split, its multiplier and shifter ignored the bit for a 32-bit source. The decoder sets it for MOVD only, so no program could show it | Unit bench of the K6 | `k6_mmx` works as before |

None of these faults is in the K6 as it was: it has neither the prefetching nor the buffer, nor two multimedia units.

## Planted faults

Each of 17 single faults was put into a copy, and the check for that unit had to fail; the unchanged copies pass.

| Unit | Check | Faults, all found |
| --- | --- | --- |
| Write merge buffer | Proof `wmb` | Merging into another quadword; merging while the buffer goes out; byte enables of the last contents; a load that overtakes; order reported too early; no limit of 16 clocks |
| TLB | Proof `tlb` | CR3 removes global pages, or keeps all pages; bit G not stored |
| 3DNow! adder | `tb_3dnow` | PFSUBR as PFSUB; no sticky bit; maximum of -0; PF2ID saturates one binade late |
| 3DNow! multiplier | `tb_3dnow` | Ties not to even; overflow at 256; no bias in PFRCPIT2; first step of the square root as that of the reciprocal |

The first version of the TLB proof missed one of them, a CR3 write that removes global pages too: that loses time but gives no wrong
translation. The property that they stay was added.

## Limits

- **No commercial software has run on it yet.** `amd_k6/scripts/run_games.sh` takes `GEN`, and the PC board passes lint with the K6-2, but the
  disk images and ROMs for it are not in the repository and were not available. The only code by AMD that runs here is the matrix transform.
- The accuracy of PFRCP and PFRSQRT is AMD's; the bits are not. AMD never published the table (A207), so that a program that stores
  the approximation itself sees other low bits than on a K6-2. After the refinement steps
  about 0.2% of the reciprocals and 13% of the reciprocal roots are one unit off, as AMD states for its processor, but not
  necessarily for the same operands.
- When the write merge buffer is emptied is not published (A212). Programs cannot see the difference; a logic analyzer could.
- 3DNow! programs run in 32-bit protected mode with paging; real mode has rules only.
- 3DNow! operands that are infinite or NaN are undefined in 3DN, and are not compared.
- PSOR gives the ratio of the BF pins; there is no PLL. The 100-MHz bus is a matter of timing, which nothing here checks.
- The errata of AMD's revision guide are not modelled.
- The limits of the [K6](../../amd_k6/report/final_report.md#limits) hold here, too.
