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
| Type 550 DECtape | `tests/dectape.s --dt` | SIMH (`run` to the halt; tape from SIMH's buffer) | last 65,536 instructions, final state, memory and tape identical |
| Type 550 drives | `tests/dtunits.s --dtunits 1035 --dtlock 3` | SIMH (drive 3 `set dt3 locked`, drive 4 not attached) | halts at `end`; last 65,536 instructions, final state, memory and all four tapes identical |
| Type 647 printer | `tests/lpt.s --lpt` | SIMH (`run` to the halt) | trace, memory and the printed file identical |
| Type 24 drum | `tests/drum.s --drm` | SIMH (`run` to the halt) | trace, memory and the drum image identical |
| DEC MAINDEC 701 instruction test | `run_maindec.sh` (real tape, RIM loader) | SIMH; the test's own error halts | load and one series identical to SIMH; normal halt at 2623 |
| DEC CONTEST II | `run_maindec.sh`, switches 300003 | SIMH for 25M instructions, then the program's own checks | identical to SIMH; FINAL STOP at 17726 with clock ticks |
| Instruction set breadth | `run_fuzz.sh 40 2000` | SIMH | 40 random programs identical |
| Keyboard, clock | `scripts/test_io.py` (`kbd.s`, `clock.s`) | expected results | KSR codes stored and echoed; clock overflow interrupt |
| Panel tape loading | `scripts/test_panel.py` | expected memory | a RIM tape uploaded to the web server is loaded by the RIM loader; 64 of 64 words correct, halt on the tape's last instruction |
| Synthesis | `run_synth.sh` | Yosys `check` | no errors |

Lesson (2026-12-12): status and flag words are checked against the original
handbook's bit table, not only against SIMH. SIMH defines IORS clock enable
(`IOS_CLKON`) but never sets it, and only DEC's CONTEST II exposed the copy.
