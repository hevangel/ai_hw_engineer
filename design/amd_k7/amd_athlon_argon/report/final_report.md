# Verification report: AMD Athlon Model 1

Interim report of 28 December 2026, for steps 1 and 2 of the [plan](../plans/implementation_plan.md): the decoders,
from a window of 16 bytes with predecode bits to lines of three MacroOps (specification section 7). Nothing executes yet.

Commands, from the design folder: `scripts/run_all.sh` (lint, proofs, simulation, synthesis), and
`python3 tb/debug/planted_2.py` for the planted faults. `SEED` and `COUNT` change the random programs.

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
Generic gates, one unit each: predecode 6,606, scan 3,891, align1 9,413, align2 3,376, early decode 1,668, entry points 1,650.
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
