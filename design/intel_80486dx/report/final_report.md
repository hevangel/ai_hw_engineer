# Intel i486 DX cache array verification

From the design directory, run `bash scripts/run_all.sh` with Verilator,
a C++ toolchain and Yosys on the path.

| Check | Result |
| --- | --- |
| `bash scripts/run_formal.sh` | Yosys 0.52 proved the assertions by temporal induction for representative set zero and found a reachable reset → fill → hit trace. |
| `bash scripts/run_sim.sh` | Verilator 5.032 passed `--lint-only -Wall` and 3,115 directed lookup checks. The test fills and reads every way, set and word and exercises all 16 store masks. |
| `bash scripts/run_synth.sh` | Yosys 0.52 generic synthesis and structural checks passed with four tag memories and four data memories inferred. |

The cache controller, processor integration, historical software,
native bus timing and physical hardware remain future milestones.
