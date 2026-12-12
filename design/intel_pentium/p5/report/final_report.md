# P5 BIOS formatter and interrupt vector milestone

Run `design/intel_pentium/p5/scripts/run_all.sh` from the repository root.
The following checks passed locally with Yosys 0.52 and Verilator 5.048.

| Check | Observed result |
|---|---|
| `run_formal.sh` | Code-read controller and decoder, Yosys SAT, 10 steps, no counterexample to the [bounded properties](../plans/formal_plan.md) |
| `run_sim.sh` | Verilator lint clean, [32 combinations](../plans/testplan.md) passed, including consecutive transfers and waits. Partial fill abort and uncached retry passed. |
| `tb_fetch` via `run_sim.sh` | Passed reset vector, stalled byte output, crossing quadwords and sets, LRU conflicts, fill suppression, redirects and reset invalidation |
| `run_synth.sh` | Bus controller synthesized to 368 generic cells without ABC. Integrated fetch passed coarse synthesis with four memory cells for tags and data. Scalar integration also passed coarse synthesis. All structural checks reported zero problems. |
| `run_scalar.sh` | Verilator lint clean. Unicorn 2.1.4 matched 1,817 and 1,819 instructions from the pinned Bochs BIOS and 369 instructions across four directed runs. |

See the [setup](../README.md) and [oracle methodology](../plans/testplan.md).
CMOS port 71h responses 00h and 0Dh take different paths to F000:E0A3.
Each BIOS path emits `BIOS BUILD DATE: 11/28/26` and a newline through
port 0402h, then initializes the interrupt vector table. Both stop before
IN AL,DX at F000:04F7 with DX=0064h. Each matched 1,458 memory
transactions, including ROM data reads and repeated dword writes.

The testbench supplies I/O and data RAM. Full POST, unified external
bus arbitration, data cache, dual issue and silicon timing remain open.
The bounded properties cover bus and decoder control, not execution.
DOS, Doom, Windows 3.1 and Windows 95 have not run on this P5.
