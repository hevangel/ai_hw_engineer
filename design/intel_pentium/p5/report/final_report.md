# P5 physical fetch milestone

Run `design/intel_pentium/p5/scripts/run_all.sh` from the repository root.
The following checks passed locally with Yosys 0.52 and Verilator 5.048.

| Check | Observed result |
|---|---|
| `run_formal.sh` | Code-read controller only, Yosys SAT, 10 steps, no counterexample to the [bounded properties](../plans/formal_plan.md) |
| `run_sim.sh` | Verilator lint clean, [32 combinations](../plans/testplan.md) passed, including consecutive transfers and waits. Partial fill abort and uncached retry passed. |
| `tb_fetch` via `run_sim.sh` | Passed reset vector, stalled byte output, crossing quadwords and sets, LRU conflicts, fill suppression, redirects and reset invalidation |
| `run_synth.sh` | Bus controller synthesized to 368 generic cells without ABC. Integrated fetch passed coarse synthesis with four memory cells for tags and data. Both structural checks reported zero problems. |

The RTL originates the reset read. A synthetic memory supplies known bytes
and the testbench drives redirects and fill policy. The test checks the
physical byte cursor, not architectural instruction retirement. There is
no full processor reset state, decode, execution or historical software
regression yet. The single-request bus excludes NA# pipelining.
These results do not establish unbounded correctness, timing closure,
pin compatibility or silicon equivalence.
