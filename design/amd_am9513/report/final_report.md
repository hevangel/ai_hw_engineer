# Am9513 / Am9513A review closure

Verified 2026-12-04 for [issue #121](https://github.com/hevangel/ai_hw_engineer/issues/121).
The rewrite uses the AMD 1980 and 1987 data books linked in the
[specification](../spec/spec.md). See the
[escaped defect post-mortem](../../../failure_notes/2026-12-04-amd-am9513-review.md)
for the prior failure and its prevention.

## Review findings

| Findings | Evidence on the replacement |
| --- | --- |
| 1–2, 5–6 | Verilator elaborates both revisions with `-Wall`. The pin fixture writes through `db_i` and checks lane enables, byte readback and multi-sample strobes. Hardware reset initializes the model. Yosys reports zero structural problems. |
| 3–4, 8 | Literal AMD opcode and pointer tests cover Arm, Load, Save, Disarm, Step, output set/clear, Master Mode controls, reset, reserved no-ops, the three address cycles, status and prefetch. The tests check F1 source selection and CM3/CM4 direction and radix separately from output control. |
| 7, 10 | Mode 0B21h produces 100 TC assertions in 400 F1 periods for Load = 4. Disarm lets the next source edge end TC. The tests observe active-low, toggle and high-impedance behavior and all 16 FOUT divisors. The reset-F1 scenarios yield 60, 960 and 240 FOUT cycles for codes 0, 1 and 4. |
| 9 | The fixture checks representative traces across the documented operating mode families, including Am9513A Mode X and original Am9513 behavior on that encoding. It also checks source and gate routing, the auxiliary gate, comparator polarity, TC cascading, and TOD across the three prescales. |
| 11–12 | Both revisions run through formal, pin simulation, synthesis and coverage instrumentation. The generic UVM coverage path and ineffective counter-count parameter were removed. The test plans and this report replace the templates. |

## Reproduction and results

From the repository root in the EDA container, run:

```sh
export PATH="/opt/yices/bin:$PATH"
sh design/amd_am9513/scripts/run_all.sh
sh design/amd_am9513/scripts/run_coverage.sh
```

Used local image `ai-hw-engineer:base-rebuild` (image ID
`sha256:557fad5259a99725ed1ce10a4391613aca2fd7f2d1e1cb06a4c8c816ad08709e`),
Verilator 5.052, SBY 0.70 and Yosys 0.69 (9f75ca1f9).

| Gate | Am9513 | Am9513A |
| --- | --- | --- |
| Verilator `--lint-only -Wall` | Pass | Pass |
| Verilator C++ pin fixture | 1,746 checks passed | 1,746 checks passed |
| SBY, after initial sampled reset | 12-sample BMC, PDR proof, four covers reached in 3–9 samples | 12-sample BMC, PDR proof, four covers reached in 3–9 samples |
| Yosys `check -assert`, generic four-input LUTs | Pass, 2,315 LUTs | Pass, 2,358 LUTs |

The separate instrumented runs passed all 1,746 checks on each revision.
Verilator merged 65/80 line points (81.2%) and 111/116 branch points (95.7%).
The coverage script writes the merged data and annotated source to
`work/coverage`.

The C++ fixture gets expected values and sequencing from the AMD programming
and waveform figures. It drives only the public ports and observes saved
counter values through data reads. The formal cover traces reach a gated
FOUT, the second byte of a Load access, TC on OUT1 and a 16-bit BEEFh read.
During development the binary STEP invariant found that a pending gate reload
could suppress a coincident STEP. The repaired behavior also has a directed
fixture check. Yosys lowered the small register arrays into individual
registers and reported no latch or structural problems.

## Evidence limits

The specification defines the deterministic choices for power-up state,
reserved encodings, FOUT phase and simultaneous sampled events. Verification
covers digital behavior at the sampling boundary. Electrical setup and hold,
recovery times, oscillator behavior, metastability and board timing require
a physical implementation. The formal properties cover the stated host and
counter invariants. Directed timing scenarios exercise the counter modes and
outputs, without exhaustive permutations of all routing and event collisions.
