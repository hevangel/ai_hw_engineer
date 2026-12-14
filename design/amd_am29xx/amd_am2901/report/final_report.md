# Am2901 verification report

Verified October 3, 2026 with Verilator 5.052, Yosys 0.69, SBY/ABC/Z3,
and OpenJDK 21 in the `ai-hw-am2901-verification` overlay of
`ai-hw-engineer:latest`. Reproduce with the README's image instructions and
`sh design/amd_am29xx/amd_am2901/scripts/run_all.sh`.

## Observed results

- Verilator `-Wall -fno-dfg` slice and four-chip fixture lint passes. The
  combinational ALU has no lint waivers. Native clocked-latch feedback has
  localized UNOPTFLAT annotations on `ram_input`, `f`, `cn4_o` and the fixture's
  sign/overflow feedback. These are structural paths through complementary
  transparent latches; they are **not** a blanket warning disable. Raw lint
  without those annotations reports apparent cycles. This exception is explicit.
- Independent emulator: 98,304 cases, including every 512-word encoding,
  every possible pair for each source/function and both carries, randomized
  initial RAM/Q, aliased addresses, both OE states and all shift inputs.
  2,064,394 output, storage and native-phase checks pass. All sixteen words
  are read after each case to check unrelated-word retention. Initialization
  occurs through actual chip writes. High/low transparent data/address tests
  and rising-edge Q tests pass.
- The immutable third-party emulator disagrees with the original status table
  in 38,865 of these cases. Its data/state/shifter behavior matches. The adapter
  logs the differences and uses sourced manufacturer equations for status;
  the original emulator files remain unchanged and hash-checked.
- Actual manufacturer 1975 microcode: 69,732 signed products, including
  exhaustive signed eight-bit input pairs on the 16-bit cascade, 100 extreme
  16-bit pairs and 4,096 deterministic random full-width pairs. All 1,324,908
  executed words follow the exact original sequence; all intermediate shifted
  partial products, Q values, numeric words, pin directions, preserved inputs
  and full signed products pass.
- Formal: all six BMC/prove/cover tasks pass. The ALU has depth-2 BMC,
  unbounded induction and ten reachable covers. Native storage has depth-16
  BMC, an unbounded proof and five reachable covers. (The October run used
  ABC `bmc3`/`pdr` for storage; since 2026-12-14 every task uses
  `smtbmc --unroll z3`, k-induction for the proofs, see below.) The anyconst watched
  address, port-latch retention, transparent selected writes, unrelated-word
  retention, Q updates and pin enables are checked without a fabricated reset.
- Yosys synthesis and `check -assert` pass: 604 cells including a 123-cell
  combinational ALU, 72 intentional latch bits (64 RAM, eight read-port), and
  four enabled Q flip-flops. The 19 visible warnings describe memory lowering
  and intentional latches; they are documented rather than counted as zero.

## Findings and formal/timing boundary

The initial formal netlist rejected the structural path through complementary
transparent latches as a combinational loop. The FORMAL-only write-data cut is
arbitrary but **assumed equal to the actual computed write data at every step**;
this converts the netlist path into an equivalent constrained relation. Normal
RTL is unchanged. Legal setup/hold inputs are stable across clock transitions;
they remain arbitrary during either transparent phase. Covers reach actual
writes, unrelated writes, three Q update modes and RAMA's differing output.

Original microcode first exposed a zero-delay race: at the rising edge the
read latches reopened onto the word written in the low phase, so F changed in
the same evaluation in which Q sampled, and Q3 (fed from F0 on a down shift)
took the next step's bit. The chip's Q setup and hold times prevent this. At
first only the test fixture worked around it, by holding the pre-edge shift
value across the edge, and the PDP-10 and PDP-11 systems built on the model
each carried a falling-edge copy for the same reason. The model now fixes
it itself: in simulation a signal `cp_late` follows CP one scheduling step
behind, the read latches open only when both are high and the RAM write
latch only when both are low, so F holds through Q's edge. Synthesis and
formal keep CP (identical storage: 4 Q flip-flops and 72 latches). The
fixture adapter and the system workarounds are removed, and the multiply
program passes with Q3 wired directly to RAM0 (69,732 products); the old
model fails that wiring at the first product. Lint, `run_sim.sh` (98,304
cases), `run_software.sh` and `run_synth.sh` pass. Under the older Yosys
0.33 available for this re-run, ABC maps 655 cells (654 for the unchanged
source under the same tool); the 604 figure above is Yosys 0.69. The formal
source path is unchanged by the fix. See
`failure_notes/2026-12-14-am2901-q-edge-race.md`.

The formal flow now re-runs as is on that older toolchain (Yosys 0.33, Z3
4.8.12, a newer SBY), which needed three changes, none to a property:

- the ALU property file used `int'()` casts, which Yosys 0.33 does not parse;
  the operands are now assigned to the integers directly (zero-extended, the
  same values);
- that SBY reads an `asserts` list from Yosys's AIGER witness map, which
  Yosys 0.33 does not write, so the ABC engines stop with a `KeyError`; the
  storage BMC and proof now use `smtbmc`, and the proof is k-induction at
  depth 16 in place of PDR;
- Z3 4.8.12 does not finish even the first step of the ALU model in SBY's
  default encoding (an uninterpreted state sort, under 400 SMT lines); with
  `--unroll` each task takes under a second.

`scripts/run_formal.sh` passes all six tasks with the same 10 and 5 covers
reached. Two mutants check that the properties still bite: dropping a
term from the ALU's carry into bit 3 fails the ALU BMC, and shifting Q3 in
place of Q0 on the up shift fails the storage proof in its base case.

This reconstructs the documented Am2901A digital interface. Analog delays,
electrical characteristics, unspecified power-up contents and a separate
microprogram sequencer are not part of the slice's guarantee.
