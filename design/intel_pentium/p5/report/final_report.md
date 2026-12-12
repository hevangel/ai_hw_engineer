# P5 code-read milestone

Run `design/intel_pentium/p5/scripts/run_all.sh` from the repository root.
The following checks passed locally with Yosys 0.52 and Verilator 5.048.

| Check | Observed result |
|---|---|
| `run_formal.sh` | Yosys SAT, 10 steps, no counterexample to the [bounded properties](../plans/formal_plan.md) |
| `run_sim.sh` | Verilator lint clean, [32 combinations](../plans/testplan.md) passed, including consecutive transfers and waits. Partial fill abort and uncached retry passed. |
| `run_synth.sh` | Generic Yosys synthesis without ABC, 368 cells, structural check reported zero problems |

The reset-address request comes from the testbench. There is no processor
reset sequencer, execution pipeline, cache array or historical software
regression yet. The single-request interface excludes NA# pipelining.
These results do not establish unbounded correctness, timing closure,
pin compatibility or silicon equivalence.
