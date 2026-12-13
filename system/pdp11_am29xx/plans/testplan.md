# PDP-11/20 Am29xx — test plan

All tests run from `scripts/run_all.sh` (needs `SIMH_PDP11` pointing at a
SIMH `pdp11` binary). The oracle is SIMH, an independent C implementation;
the RTL shares no code with it.

| Area | Test | Oracle | Pass criterion |
| --- | --- | --- | --- |
| Lint | `run_lint.sh` | Verilator `-Wall` | no warnings beyond documented waivers |
| Traps | `tests/traps.s` | SIMH, per instruction | PC/SP/PSW per instruction, final registers and memory identical; 18 traps incl. odd address, timeout, yellow zone, T bit via RTI |
| Console TTY | `tests/ttyint.s` | SIMH, per instruction | identical; prints "HELLO, PDP-11" by output interrupts |
| Reserved instructions | `tests/rsv.s` | SIMH, per instruction | SOB, SXT, XOR, MARK, RTT, MUL each trap through 010 (R5 = 6) |
| Instruction set and modes | `run_fuzz.sh 200 300` | SIMH, per instruction | 200 random programs identical (operations, branches, subroutines, JMP, stack, traps, PSW writes, T bit) |
| Real software | `run_cqkc.sh` | DEC MAINDEC-11-DCQKC self-checks | OPT.CP = 001402 (11/20), ≥ 2 passes, no error reports |
| Paper tape | `run_ptload.sh` | SIMH, per instruction, and the tape | DEC Absolute Loader loads CQKC (1.74 M instructions) identically; tape copy punches the input byte for byte |
| Keyboard, clock, console | `run_devices.sh` | expected output | echo, clock priority masking, HALT/CONT/single step/START |
| First Edition UNIX boot | `run_unix.sh` (`unix_lockstep.py`) | SIMH, per instruction | boot ROM, kernel load from the RF11, start-up, init and login prompt: every instruction's PC/SP/PSW identical, RTL clock ticks placed where SIMH's clock interrupts arrived; both consoles print `:login:` |
| UNIX C session | `run_unix.sh` (`tests/unix_cc.script`) | SIMH driven by the same script | log in, build `/usr/lib/crt0.o` with ed and as, compile `hello.c` with cc, run it: transcripts identical, `a.out` prints "hello, world" |
| Synthesis | `run_synth.sh` | Yosys `check` | no errors |

Mutation check: a deliberately wrong SWAB (V not cleared) must make CQKC fail.
