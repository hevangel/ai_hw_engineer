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

Not planned in this round: memory management (KT11), EIS/FIS options, RK05
or other mass storage, the LA30/VT05 terminals, multiple-processor bus
arbitration, UNIBUS NPR (DMA).
