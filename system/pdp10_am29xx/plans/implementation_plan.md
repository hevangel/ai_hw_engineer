# PDP-10 (KA10) Am29xx — implementation plan

Issue [hevangel/ai_engineer#469](https://github.com/hevangel/ai_engineer/issues/469).
Written after the fact to record the order the system was built in; the
results are in [the report](../report/final_report.md).

| Step | Content | State |
| --- | --- | --- |
| 1 | Datapath: 9× Am2901 (36 bits), Q for double-length work, MULQ/DIVQ slice steering, shift fill glue | done |
| 2 | Sequencer: Am2910 with a pipeline register and a 512-entry opcode map; `scripts/ucasm.py` | done |
| 3 | Fast memory (AC 0-17), effective address with indexing and multi-level indirection | done |
| 4 | Integer instruction set: move, boolean, half-word, test, add/subtract, multiply/divide, shifts, jumps, skips, stack, bytes, BLT, XCT | done |
| 5 | KA10 floating point, all modes and long forms, on a 64-bit working fraction | done |
| 6 | UUOs and MUUOs, priority interrupt (seven channels), APR, relocation and protection, user mode | done |
| 7 | Console teletype (CTY 120) with SIMH's output timing | done |
| 8 | Harness, oracle against SIMH `pdp10-ka`, MACRO-10 subset assembler, random generator | done |
| 9 | Web front panel, FST waveform, synthesis, documentation | done |

| 10 | Paper-tape reader (PTR 104) and punch (PTP 100), READ IN from a RIM10 tape, SIMH's `ptr_boot` end state | done |
| 11 | LP10 line printer controller (LPT 124); printer mechanism in the host bench | done |
| 12 | Oracle: SIMH at a pinned commit with its event catch-up fixed (`build_simh_oracle.sh`) | done |
| 13 | TD10 DECtape control (DTC 320, DTS 324), eight transports, tape images in the host | done |

| 14 | Console address switches: ADDRESS BREAK flag and interrupt, ADDRESS STOP, SIMH's modify-read classing (`rmw`) | done |

| 15 | RP10 disk control (DP 250) with eight RP03 drives on a DF10 data channel with its own core port; packs in the host | done |

Not built: other disks and the magnetic tape; no monitor has been run.
DEC's diagnostics are still loaded from their listings (see the report's
boundaries).
