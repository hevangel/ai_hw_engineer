# PDP-11/20 Am29xx — test plan

All tests run from `scripts/run_all.sh` (needs `SIMH_PDP11` pointing at a
SIMH `pdp11` binary). The oracle is SIMH, an independent C implementation;
the RTL shares no code with it.

| Area | Test | Oracle | Pass criterion |
| --- | --- | --- | --- |
| Lint | `run_lint.sh` | Verilator `-Wall` | no warnings beyond documented waivers |
| Traps | `tests/traps.s` | SIMH, per instruction | PC/SP/PSW per instruction, final registers and memory identical; 18 traps incl. odd address, timeout, yellow zone, T bit via RTI |
| Console TTY | `tests/ttyint.s` | SIMH, per instruction | identical; prints "HELLO, PDP-11" by output interrupts |
| Device wait edge | `tests/ttwait.s` | SIMH, per instruction | polls through a 100-count teleprinter wait with three- and four-instruction loops: poll counts 042, 042, 042, 032 |
| KJ11-A stack limit | `oracle.py tests/kj11.s --kj11` | SIMH 11/45, per instruction | register read/write by word and byte, yellow zone for -(SP), JSR and TRAP pushes, limit changes, red zone for -(SP) and JSR (no write, SP = 4, PC and PSW at 0 and 2), RESET |
| KJ11-A with DEC software | `run_cqkc.sh 30000000 40kj` | DEC's expected results | OPT.CP = 105404, stack-limit and red-zone tests pass, no errors |
| EIS | `oracle.py tests/eis.s --eis` | SIMH 11/40 with EIS, per instruction | 223 cases: MUL signs and the 16-bit range, DIV signs, remainders, divide by zero, every overflow case, the most negative quotient, ASH/ASHC every count range, odd registers, register, immediate and memory operands, codes set and clear before: records identical |
| EIS random | `run_fuzz.sh 200 300 eis` | SIMH 11/40 with EIS, per instruction | MUL/DIV/ASH/ASHC mixed into 11/40 programs with any source mode |
| FIS | `oracle.py tests/fis.s --fis` | SIMH 11/40 with EIS and FIS, per instruction | 876 cases: zero, dirty-zero and unnormalized operands on every op, every exponent difference to 40 and the no-op edges, cancellation to one bit and to zero, rounding carries, overflow and underflow on every op (trap 244, no store), divide by zero, random operands; the reserved forms (trap 10); the blocks, R, PSW and trap counts |
| FIS random | `run_fuzz.sh 200 300 fis` | SIMH 11/40 with EIS and FIS, per instruction | FADD/FSUB/FMUL/FDIV mixed into 11/40 programs (random, near and zero exponents), the T bit and other traps around them |
| EIS with DEC software | `run_cqkc.sh 30000000 40eis` | DEC's expected results | OPT.CP = 141404, CQKC's EIS tests pass, no errors |
| Line printer | `oracle.py tests/lp11.s --lpt` | SIMH, per instruction, and the printed file | polled printing (CR and LF wait, other characters none), odd-byte write, IE with DONE, interrupt-driven line, RESET; trace, records and the printed text identical |
| Reserved instructions | `tests/rsv.s` | SIMH, per instruction | SOB, SXT, XOR, MARK, RTT, MUL each trap through 010 (R5 = 6) |
| Instruction set and modes | `run_fuzz.sh 200 300` | SIMH, per instruction | 200 random programs identical (operations, branches, subroutines, JMP, stack, traps, PSW writes, T bit) |
| Real software | `run_cqkc.sh` | DEC MAINDEC-11-DCQKC self-checks | OPT.CP = 001402 (11/20), ≥ 2 passes, no error reports |
| Paper tape | `run_ptload.sh` | SIMH, per instruction, and the tape | DEC Absolute Loader loads CQKC (1.74 M instructions) identically; tape copy punches the input byte for byte |
| KE11-A against SIMH | `oracle.py tests/ke11.s` | SIMH, per instruction | 56 operand sets (DIV signs, remainders, quotient overflow, divide fail, divide by zero; MUL extremes; NOR special cases; LSH/ASH both directions, 32, overflow), word and byte writes (104 operations): every instruction, the 312 result words and the rest of the checked memory identical |
| KE11-A stepping unit | `run_ke11_unit.sh 2000000` | one-step reference model written from SIMH `pdp11_ke.c` | 2 million random and corner-case operations: AC, MQ, SR, SC identical; a planted divide-overflow or sign error is caught |
| Keyboard, clock, console | `run_devices.sh` | expected output | echo, clock priority masking, HALT/CONT/single step/START |
| First Edition UNIX boot | `run_unix.sh` (`unix_lockstep.py`) | SIMH, per instruction | boot ROM, kernel load from the RF11, start-up, init and login prompt: every instruction's PC/SP/PSW identical, RTL clock ticks placed where SIMH's clock interrupts arrived; both consoles print `:login:` |
| UNIX C session | `run_unix.sh` (`tests/unix_cc.script`) | SIMH driven by the same script | log in, build `/usr/lib/crt0.o` with ed and as, compile `hello.c` with cc, run it: transcripts identical, `a.out` prints "hello, world" |
| UNIX DC11 terminal | `run_unix.sh` (`tests/unix_dc11_console.script`, `tests/unix_dc11_line.script`) | SIMH with a TCP terminal on its DC11 line 0, driven by the same scripts | a terminal dials in once UNIX is up, logs in on tty0, writes "hello, console" to the console; the console's user logs in and writes "hello, line" back to tty0; tty0 lists /bin and logs out with control-D, init offers a new login. Console and line transcripts identical (control characters other than NL and TAB dropped) |
| TC11 DECtape | `run_tc11.sh` (`tests/tc11.s`) | SIMH with the same tapes attached, per instruction | about 60 table steps (searches, reads and writes both ways, short and two-block transfers, read all with headers and checksum, write all, select, illegal-operation, nonexistent-memory and block-missed errors, reverse end zone, an interrupt-driven read, a byte write, unit switching, RESET at speed): trace, the polling counts and registers recorded per step, and both final tape images identical |
| UNIX DECtape | `run_unix.sh` (`tests/unix_tap.script`) | SIMH driven by the same script, a blank tape on TC0 | `tap rc` writes two files, `tap t` lists them, `tap x` restores a removed file: transcripts and tape images identical |
| KT11-D memory management | `oracle.py tests/kt11.s --kt11` | SIMH `set cpu 11/40`, 128K, per instruction | register masks and byte writes, relocation above 64K and onto the I/O page, W bit, aborts (non-resident with both ACF codes, read-only, page length up and down, combined errors), freeze, odd address before relocation, non-existent memory through the map, MFPI/MTPI/MFPD/MTPD, user mode (own SP, TRAP, protected RTI, RESET, HALT to 010, aborts with MMR2 and the user page, stack below a downward page, an interrupt from user mode), RESET clearing MMR0: trace with the user SP, 107 recorded words and the checked memory identical |
| 11/40 instructions and rules | `oracle.py tests/m40.s --kt11` | SIMH `set cpu 11/40`, no EIS, per instruction | SOB (loops, the longest offset), SXT (both signs, codes), XOR (register and every memory mode, XOR R,(R)+ and R,-(R)), MARK in DEC's calling sequence, RTI against RTT with T, SWAB clearing V, JMP/JSR (R)+, the PSW high byte, explicit T, and the 11 instructions still reserved: trace, records and memory identical |
| 11/40 random programs | `run_fuzz.sh 200 300 m40` | SIMH 11/40, per instruction | 200 programs with SOB, SXT, XOR, MARK, MFPI/MTPI/MFPD/MTPD, RTT-returning handlers and RTT/RTI tracing identical |
| 11/40 real software | `run_cqkc.sh 30000000 40` | DEC MAINDEC-11-DCQKC (its own 11/34/40/45 listing) self-checks | OPT.CP = 101404 (MMU, KW11-L, TTY, 11/40), ≥ 2 passes, no error reports; a planted SXT or SOB error is reported |
| Synthesis | `run_synth.sh` | Yosys `check` | no errors |

Mutation check: a deliberately wrong SWAB (V not cleared) must make CQKC fail.
