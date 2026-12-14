# PDP-11/20 Am29xx — implementation plan

Issue [hevangel/ai_engineer#470](https://github.com/hevangel/ai_engineer/issues/470).

| Step | Content | State |
| --- | --- | --- |
| 1 | Datapath: 4× Am2901 (design/amd_am29xx), byte glue on D, condition-code logic, MAR/IR/PSW glue registers | done |
| 2 | Sequencer: Am2910 with OP/SUB/SRC/DST mapping PROMs; `scripts/ucasm.py` microassembler with `@op`, `@srcmode`, `@dstmode` map directives | done |
| 3 | Microcode: fetch, eight source and destination modes (byte and word), double/single operand, branches, JMP/JSR/RTS, traps, RTI, HALT/WAIT/RESET, CC operators, SWAB | done |
| 4 | Bus aborts (odd address, timeout), yellow-zone stack limit, T bit, reserved instructions | done |
| 5 | Devices: switch register, PSW at 177776, KL11 console, KW11-L clock, interrupt arbitration by BR level | done |
| 6 | Verilator harness `tb/sim_main.cpp`: image load, trace, keyboard, tick, tape, punch, server mode, FST | done |
| 7 | Oracle `scripts/oracle.py` against SIMH `PDP11` (11/20), assembler `scripts/pdp11asm.py`, random generator | done |
| 8 | Real software: MAINDEC-11-DCQKC instruction exerciser (11/20 build) | done |
| 9 | PC11 paper-tape reader and punch; DEC Absolute Loader loading CQKC from tape; tape-copy program | done |
| 10 | Web front panel: lamps, switches, console keys, teletype, microcycle waveform, instruction trace | done |
| 11 | Synthesis with Yosys; documentation | done |
| 12 | First Edition UNIX devices: KE11-A EAE, DC11 (8 lines), RF11 (2 platters) and RK11 with NPR DMA (processor held during a burst), memory DMA port, installed-memory size input | done |
| 13 | Bench: disk images with write-back, console expect/send scripts, ticks at given instruction counts, SIMH's 7P console filter; `scripts/abs2img.py` for absolute-loader tapes | done |
| 14 | UNIX regression `scripts/run_unix.sh`: boot lockstep against SIMH (`scripts/unix_lockstep.py`), C session on both machines (`tests/unix_cc.script`, `scripts/pty_drive.py`) | done |
| 15 | KE11-A rebuilt as a stepping unit (one 17-bit adder, AC:MQ shift register, SC counter; restoring divide, Booth multiply, one-place shifts) holding the processor while it steps; the one-step model kept as `tb/ref/pdp11_ke11_ref.sv` for the unit test `scripts/run_ke11_unit.sh`; directed test `tests/ke11.s` against SIMH | done |
| 16 | Terminals on the DC11 lines: modem control (ring, carrier, DTR answer and hang-up), receive with parity and overrun, transmit to the host; bench `--line N SCRIPT OUT` and the console-script step `connect N`; `pty_drive.py` drives SIMH's lines over TCP; UNIX terminal stage in `run_unix.sh` | done |
| 17 | TC11 DECtape with a TU56 (units 0, 1): SIMH's commands, errors, motion and timing; position counters and serial divider instead of a multiplier; NPR data; events at the processor's service check; bench `--dt N FILE`, oracle `--dt`, `scripts/mkdt.py`; directed test `tests/tc11.s` (`run_tc11.sh`); UNIX `tap` stage in `run_unix.sh` (`pty_drive.py --quit` flushes SIMH's tape) | done |
| 18 | KT11-D memory management as on the 11/40 (option `mmu_i`, bench `--kt11`): PSW modes, user SP in a spare slice register, page registers, relocation to 18 bits (memory up to 124K words), aborts through 250 with MMR0 freeze and MMR2, MFPI/MTPI/MFPD/MTPD, protected RTI, user-mode HALT and RESET, kernel-space trap entry; microcode `space` field (current, previous, kernel); oracle `--kt11` against SIMH's 11/40; directed test `tests/kt11.s` | done |
| 19 | The rest of the 11/40 on the same build: SOB, SXT, XOR, MARK, RTT in microcode (D sources for the MARK/SOB offset and the SXT word, an SXT code rule); 11/40 rules for SWAB, JMP/JSR (R)+, the PSW high byte, the stack limit at the destination write (A22); assembler mnemonics; `tests/m40.s`; `gen_fuzz.py --m40`, `run_fuzz.sh ... m40`; MAINDEC-CQKC built for the 11/40 (`run_cqkc.sh MICRO 40`) | done |
| 20 | LP11 line printer (bench `--lpt FILE`, oracle `--lpt`, `tests/lp11.s`); KL11, PC11 and LP11 completion one count later with the interrupt request raised a count early (A6, `tests/ttwait.s`) | done |
| 21 | KJ11-A stack limit register on the 11/40 build (`kj11_i`, bench `--kj11`): limit register, variable yellow zone, red-zone abort with SP = 4 (microcode condition RED in the trap entry); oracle `--kj11` (SIMH 11/45); `tests/kj11.s`; CQKC `run_cqkc.sh MICRO 40kj` | done |
| 22 | KE11-E EIS on the 11/40 build (`eis_i`, bench `--eis`): AC:Q double-length shifts (RAMQD/RAMQU wiring), conditional ALU source from Q0 or QB (`csrc`), fills N^V and QB, carry-in QB, V accumulator, Am2910 counter loaded from the ALU (`disp=CNT`), condition codes ZAND/MULC/ASH/ASHC/NV1/IMM; MUL, DIV, ASH, ASHC microcode; oracle `--eis`; `tests/eis.s` (generated); `gen_fuzz.py --eis`; CQKC `run_cqkc.sh MICRO 40eis` | done |
| 23 | KE11-F FIS on the 11/40 build (`fis_i`, bench `--fis`): carry and sticky flip-flops (`misc=SETCY/STKY`, carry-ins CY and NSTK), fill from the captured shift-out (SHC), conditions FIS/IR4/IR3, the floating-point trap (244, lowest priority); FADD/FSUB/FMUL/FDIV microcode; oracle `--fis`; `tests/fis.s` (generated by `scripts/gen_fis.py`); `gen_fuzz.py --fis` | done |

Not planned:
the LA30/VT05 terminals, multiple-processor
bus arbitration, NPR cycles interleaved with processor cycles (A13).
