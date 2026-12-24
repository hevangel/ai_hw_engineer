# Datapoint 2200 test plan

| Check | Independent reference | Command (from this folder) |
|---|---|---|
| Lint, `-Wall` | – | `scripts/run_lint.sh` |
| Instructions, exact P, flags, stack, word timing; directed and random | `tests/model.py`, written from the 1971 manual | `scripts/run_sim.sh` |
| Display, keyboard, speaker, cassette, restart | manual and drawings | `scripts/run_sim.sh` |
| Formal: safety, liveness bound, cover | – | `scripts/run_formal.sh` |
| Synthesis | – | `scripts/run_synth.sh` |
| Processor against the board netlist, every phase, all 256 codes | netlist captured from the drawings (not redistributed) | `DP2200_NETLIST=… scripts/run_lockstep.sh` |
| Original cassettes | Datapoint's own diagnostics judge the machine; CTOS must rewrite and reboot its tape | `DP2200_TAPES=… scripts/run_software.sh` |
| Mutation: the tests notice faults put into the RTL | – | `scripts/run_mutation.py` |
| Instructions against the 8008 | the repository's 8008 RTL | `tests/compare_8008.py` |
| Panel and line protocol | – | `scripts/test_panel.py` |

`scripts/run_all.sh` runs everything. The two checks that need outside material
are reported as SKIPPED when it is absent; they never count as passed.
