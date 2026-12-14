# PDP-10 (KA10) Am29xx — test plan

Lesson from the 2026-12-12 post-mortem: when the reference emulator's
default sets a resource to its architectural maximum (here 256K words of
core), test a smaller configuration too, so boundary behaviour is reached.

All tests run from `scripts/run_all.sh` (needs `SIMH_PDP10` pointing at the
SIMH `pdp10-ka` built by `scripts/build_simh_oracle.sh`, an independent C
implementation with its event catch-up fixed; see the report, finding 16).

| Area | Test | Oracle | Pass criterion |
| --- | --- | --- | --- |
| Lint | `run_lint.sh` | Verilator `-Wall` | no warnings beyond documented waivers |
| Basic integer, stack, bytes | `tests/smoke.s` | SIMH, per instruction | history rows (PC, AC, E, flags), final ACs and memory identical |
| Flags, JRST forms, BLT, XCT, JSA/JRA | `tests/jrst.s` | SIMH | identical |
| UUOs and MUUOs | `tests/uuo.s` | SIMH | identical |
| Relocation, user mode, user I/O trap | `tests/user.s` | SIMH | identical |
| Floating point, all modes | `tests/fp.s` | SIMH | identical |
| Priority interrupt, CTY output | `tests/pi.s` | SIMH | identical over 14,328 instructions |
| Paper tape and READ IN | `tests/ptape.s` on a tape from `mkptape.py`, `oracle.py --readin` | SIMH `boot ptr` | identical over 134,865 instructions, punched tapes identical |
| RP10 disk | `tests/dpk.s` on a pack from `mkdisk.py`, `oracle.py --dp`, `--memk 64` | SIMH `attach dpa0` | identical over 20,918 instructions, pack images identical |
| DECtape | `tests/dtape.s` on a tape from `mkdtape.py`, `oracle.py --dt` | SIMH `attach dt0` | identical over 151,365 instructions, tape images identical |
| Line printer | `tests/lpt.s`, `oracle.py --lpt` | SIMH `attach lpt` | identical, printed files identical byte for byte |
| Console address switches | `tests/abrk.s`, `oracle.py --as 2000 --acond C [--cont N]`: break on data fetch (11), write (05), instruction fetch (21); stop on fetch and write (26, 20 continues) and on data fetch (12, 14 continues) | SIMH `dep as`, `dep acond` | identical; the break log classifies 25 kinds of reference as SIMH does |
| Instruction set breadth | `run_fuzz.sh 200 400` | SIMH | 200 random programs identical |
| DEC KA10 diagnostics | `run_diags.sh` (DAKAA-DAKDB, 21 programs, with DEC's Subroutine Program for DAKAI on) | DEC's self-checks; SIMH for DAKAA-DAKAG and DAKBD | 3 iterations to the planted HALT (stand-alone), or ≥ 2 passes with no fault report (under SUBRTN); DAKAA-DAKAG identical to SIMH; DAKBD's teletype output equal to SIMH's |
| Smaller memory | DAKAH and DAKBD at 128K words (`--memk 128`) | as above | non-existent memory sets the NXM flag and aborts the reference |
| Synthesis | `run_synth.sh` | Yosys `check` | no errors |
| Panel (manual, not in `run_all.sh`) | `run_panel.sh`, demo program | expected teletype output | banner, factorials, H(10), echo |
