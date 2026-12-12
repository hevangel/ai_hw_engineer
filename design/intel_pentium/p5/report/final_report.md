# P5 real-mode data and stack milestone

Run `design/intel_pentium/p5/scripts/run_all.sh` from the repository root.
The following checks passed locally with Yosys 0.52 and Verilator 5.048.

| Check | Observed result |
|---|---|
| `run_formal.sh` | Code-read controller and decoder, Yosys SAT, 10 steps, no counterexample to the [bounded properties](../plans/formal_plan.md) |
| `run_sim.sh` | Verilator lint clean, [32 combinations](../plans/testplan.md) passed, including consecutive transfers and waits. Partial fill abort and uncached retry passed. |
| `tb_fetch` via `run_sim.sh` | Passed reset vector, stalled byte output, crossing quadwords and sets, LRU conflicts, fill suppression, redirects and reset invalidation |
| `run_synth.sh` | Bus controller synthesized to 368 generic cells without ABC. Integrated fetch passed coarse synthesis with four memory cells for tags and data. Scalar integration also passed coarse synthesis. All structural checks reported zero problems. |
| `run_scalar.sh` | Verilator lint clean. Unicorn 2.1.4 matched 58 and 60 instructions from the pinned Bochs BIOS and 110 instructions across three directed runs. |

See the [setup](../README.md) and [oracle methodology](../plans/testplan.md).
CMOS port 71h responses 00h and 0Dh take different paths to F000:E0A3.
Each BIOS path clears 128 words with REP STOSW, enters nested calls
and returns from F000:064F and F000:0655. Both stop at F000:093E
before INC SP, with SP=FFDCh and DS=F000h. Each matched 146 data
transactions. The stack and addressing fixtures matched 20 and 50 more.

The testbench supplies I/O and data RAM. Full POST, unified external
bus arbitration, data cache, dual issue and silicon timing remain open.
The bounded properties cover bus and decoder control, not execution.
