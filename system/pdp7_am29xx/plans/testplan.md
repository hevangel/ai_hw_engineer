# PDP-7 Am29xx — test plan

All tests run from `scripts/run_all.sh` (needs `SIMH_PDP7` pointing at a SIMH
PDP-7 binary, an independent C implementation).

| Area | Test | Oracle | Pass criterion |
| --- | --- | --- | --- |
| Lint | `run_lint.sh` | Verilator `-Wall` | no warnings beyond documented waivers |
| Basic instructions | `tests/smoke.s` | SIMH, per instruction | instruction trace, final state and memory identical |
| Control transfer, autoindex | `tests/jumps.s` | SIMH | identical |
| Extend mode | `tests/extend.s` | SIMH | identical |
| EAE | `tests/eae.s` | SIMH | identical, incl. divide overflow and 64-step normalize |
| Switches, CAF, skips, ION delay | `tests/misc.s --sr 123456` | SIMH | identical |
| Teleprinter interrupt | `tests/intr.s` | SIMH | identical |
| Paper tape | `tests/tape.s --tape tests/tape.ptr` | SIMH | identical, punched output included |
| Instruction set breadth | `run_fuzz.sh 40 2000` | SIMH | 40 random programs identical |
| Keyboard, clock | `scripts/test_io.py` (`kbd.s`, `clock.s`) | expected results | KSR codes stored and echoed; clock overflow interrupt |
| Synthesis | `run_synth.sh` | Yosys `check` | no errors |
