# Verification report: AMD Athlon Model 1

Interim report of 28 December 2026, for steps 1 to 3 of the [plan](../plans/implementation_plan.md): the decoders, from a
window of 16 bytes with predecode bits to lines of three MacroOps (specification section 7), and the integer core that
executes these lines out of order (section 8).

Commands, from the design folder: `scripts/run_all.sh` (lint, proofs, simulation, synthesis), and
`python3 tb/debug/planted_2.py` and `planted_3.py` for the planted faults. `SEED` and `COUNT` change the random programs.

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
