# Am29337 verification report

Verified digital contract: two 16-bit limit registers with **active-
HIGH** load enables (WF023040 waveform), signed/unsigned comparators,
the Table 1 carry semantics exactly as printed (CO_L = CI_L ? L≤D :
L<D — the carry relaxes the *lower* comparison on the L/D operand
order; CO_U = CI_U ? D≤U : D<U) and Table 2 region behavior
(OOB = ¬(COL·COU), including the impossible-combination row).

The contract was established from 200-dpi renders of the data-book
pages after the OCR text proved unreliable (garbled table columns,
misread publication number). This verification pass also corrected two
misreadings inherited from an earlier draft of this member — its RTL
computed CO_L with the operands inverted (flagging a D below the
lower bound as in-bounds, contradicting its own Table 1 transcription)
and assumed active-low ENL/ENU. The corrected model and RTL were then
re-verified from scratch; the earlier "passing" run verified a
self-consistent but wrong contract and is superseded.

## Reproducible results

Toolchain ai-hw-engineer:latest: Verilator 5.052, Yosys 0.69,
SymbiYosys/Z3. Run `sh design/amd_am29xxx/members/am29337/scripts/run_all.sh`.

- Transcription guard: `generate_oracle.py --check-table` PASS — every
  Table 1 row, all sixteen Table 2 region rows in both compare modes
  (boundary values on both sides of each limit), the ENL/ENU load/
  hold behavior, and the Figure 1 two-slice 32-bit cascade against
  true 32-bit signed/unsigned comparisons (directed cases plus 3,000
  random 32-bit triples).
- Verilator `--lint-only -Wall`: clean (no suppressions).
- Lockstep simulation: 31,032 comparisons, 93,096 checks, 0 failures —
  directed region sweeps around two loaded windows in both compare
  modes with every CI combination and every ENL/ENU/edge combination,
  plus 30,000 seeded random rows with interleaved limit reloads.
- Formal (smtbmc z3): bmc depth 12 PASS; prove PASS (temporal
  induction — the commit contract uses $past-sampled pre-edge values);
  cover PASS (every Table 1 row, both compare modes, all four region
  outcomes including the impossible combination, enable combinations).
- Synthesis: yosys `check -assert` PASS — 220 cells / 32 flops (the
  documented die is 250 gates).

## Known limits

- The three-state/open-collector pad behavior is out of scope (the
  part has ordinary totem-pole outputs; no pad split is needed).
- No AC timing; cycle-accurate at CP with the datasheet numbers
  recorded in `references/README.md`.
- The two-slice cascade is verified at the oracle level (true 32-bit
  comparisons); the lockstep drives one slice, with the cascade
  contract proven per-slice by the carry semantics.
- Power-up state modeled as all-zero (no reset pin; ledger).
