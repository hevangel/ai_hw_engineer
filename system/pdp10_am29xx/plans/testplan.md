# PDP-10 (KA10) Am29xx — test plan

All tests run from `scripts/run_all.sh` (needs `SIMH_PDP10` pointing at a
SIMH `pdp10-ka` binary, an independent C implementation).

| Area | Test | Oracle | Pass criterion |
| --- | --- | --- | --- |
| Lint | `run_lint.sh` | Verilator `-Wall` | no warnings beyond documented waivers |
| Basic integer, stack, bytes | `tests/smoke.s` | SIMH, per instruction | history rows (PC, AC, E, flags), final ACs and memory identical |
| Flags, JRST forms, BLT, XCT, JSA/JRA | `tests/jrst.s` | SIMH | identical |
| UUOs and MUUOs | `tests/uuo.s` | SIMH | identical |
| Relocation, user mode, user I/O trap | `tests/user.s` | SIMH | identical |
| Floating point, all modes | `tests/fp.s` | SIMH | identical |
| Priority interrupt, CTY output | `tests/pi.s` | SIMH | identical over 16,333 instructions |
| Instruction set breadth | `run_fuzz.sh 200 400` | SIMH | 200 random programs identical |
| Synthesis | `run_synth.sh` | Yosys `check` | no errors |
| Panel (manual, not in `run_all.sh`) | `run_panel.sh`, demo program | expected teletype output | banner, factorials, H(10), echo |
