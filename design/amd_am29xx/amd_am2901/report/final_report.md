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

Original microcode first exposed a zero-delay board-fixture race: Q3's
externally generated F0 could change as read latches reopened at the Q edge.
The October fixture held the pre-edge shift value across that edge in the
test bench. That left the race in the model, and `system/pdp11_am29xx` met it
again in its KE11-E MUL (see the December 22 update below).

A parallel branch fixed the same race on 2026-12-14 with a simulation-only
`cp_late` signal that delayed the read latches by one scheduling step
(`failure_notes/2026-12-14-am2901-q-edge-race.md`). When the branches
merged, the master-latch fix described below was kept and `cp_late` was
dropped, so simulation, synthesis and formal share one Q model.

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

## December 22, 2026 update: RAMQD/RAMQU Q shift-input race

Verified with Verilator 5.054, Yosys 0.71 and SBY in `ai-hw-engineer:latest`
(digest `sha256:6735df16a121`). Run everything with `sh scripts/run_all.sh`,
or the race test alone with `sh scripts/run_race.sh`.

- Cause: Q was a plain `always_ff @(posedge cp_i)`. At the rising edge the
  A/B read latches open on the word just written in the LOW phase, so F
  changes in the same evaluation in which Q clocks. When a Q shift pin is
  wired to an F0/F3 output (RAMQD: Q3 from F0; RAMQU: Q0 from F3), Q could
  take the next word's bit. On the chip, Q's setup time ends before the edge.
- Test: `tb/race_top.sv` wires one slice's Q3 to its own RAM0 and its Q0 to
  its own RAM3. `tb/race_driver.cpp` runs two consecutive RAMQD and RAMQU
  words on the same register for every register value, Q value and fill
  (6,144 checks). The unfixed model fails at once: register 1, Q 0, RAMQD
  gave Q 0, not 8 (Q15 took F0 of the word just rewritten).
- Fix: Q's next value is computed combinationally and held by a master
  latch that is transparent while CP is LOW; the rising edge loads the
  master latch into Q. The master latch has closed when the read latches
  reopen. Only Q's code changed; the RAM, read latches, ALU and outputs are
  as before.
- The four-slice fixture's `edge_hold_i`/`q3_hold_i` adapter is removed, so
  Q15 takes `ram_lo[0]` directly. Without the adapter the unfixed model
  fails the 1975 multiply on its first product (x=-128, y=-128, bit 13: Q
  32771, expected 3). The fixed model passes all 69,732 products.
- Results: lint, the six formal tasks, the 98,304 oracle cases, the race
  test, the 1975 multiply and synthesis all pass. The existing formal
  Q-update assertions (`q==$past(f)` and the shifted values across the
  edge) needed no change. Synthesis now has 621 cells with Yosys 0.71: four
  `$_DFF_P_` for Q, four `$_DLATCH_N_` for its master latch and the 72
  read/RAM latch bits. The ALU has 132 cells.
- The systems that use the model were rerun with their `run_all.sh`; see
  [the failure note](../../../../failure_notes/2026-12-22-am2901-ramqd-q-shift-race.md).
