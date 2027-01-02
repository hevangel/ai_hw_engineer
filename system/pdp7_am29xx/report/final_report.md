# Verification report — PDP-7 Am29xx reconstruction

Date: 2026-12-09. Issue [hevangel/ai_engineer#468](https://github.com/hevangel/ai_engineer/issues/468).

## Reference

The behavioural reference is SIMH's PDP-7 (`pdp18b_cpu.c`, `pdp18b_stddev.c`,
built with `-DPDP7`), an independent C implementation that shares no code with
this RTL. The assembler's symbol table is extracted from SIMH's
`pdp18b_sys.c`, so the opcode encodings in the tests also come from SIMH
rather than from the RTL author's reading of the handbook.

`scripts/oracle.py` runs a program on both machines and compares:

* the SIMH `show cpu history` columns (PC, L, AC, MQ before every executed
  instruction) with the RTL's instruction-start trace, row by row;
* the final PC, L, AC, MQ and SC;
* every word of the 32K memory;
* the punched tape, frame by frame, where a test punches.

## Results

| Check | Command | Result |
| --- | --- | --- |
| Lint | `sh scripts/run_lint.sh` | clean (`verilator --lint-only -Wall`, documented waivers) |
| Directed tests vs SIMH | `scripts/oracle.py tests/NAME.s` | all PASS (table below) |
| DEC diagnostics | `sh scripts/run_maindec.sh` | PASS: MAINDEC 701 and CONTEST II (table below), 2 min 37 s |
| Random programs vs SIMH | `sh scripts/run_fuzz.sh 40 2000` | 40 / 40 seeds identical (memory reference, OPR, LAW, EAE mixes) |
| Type 340 display vs SIMH | `SIMH_PDP7_DPY=... python3 scripts/test_dpy.py [--fuzz SEED --lists 40]` | directed lists: 3,444 points identical in order (x, y, intensity), final registers and memory identical, 8 edge flags; random lists: 57 seeds x 40 lists, 1,038,257 points identical |
| Keyboard and clock | `python3 scripts/test_io.py` | PASS (functional: SIMH paces both from wall time) |
| Synthesis | `sh scripts/run_synth.sh` | 94,220 cells (75,381 in the eight-drive DECtape control, mostly its per-drive position and block arithmetic, 24,046 of them in the two position-distance units; 1,275 in the drum, 764 in the printer control and 7,692 in the Type 340 display control), 360 latch bits (the five slices' A/B latches), `check -assert` clean, Yosys 0.33 |
| Front panel | `sh scripts/run_panel.sh`, LOAD DEMO, START, type `hi` | banner, squares table and echo `HI` on the teletype; screenshot in `assets/` |
| Panel tape loading | `python3 scripts/test_panel.py` | a RIM tape uploaded to the server, loaded by the RIM loader: 64 of 64 words correct; the MAINDEC 701 tape loads from the page and halts with PC 17670 |
| Waveform | `Vpdp7_am29xx --fst work/waveform.fst --fst-cycles 4000` | FST written (28 KB for 4,000 microcycles of the demo) |

| Directed test | Covers | Instructions compared |
| --- | --- | --- |
| `smoke` | LAC/DAC/ADD/ISZ/JMP/HLT | 10 |
| `jumps` | JMS, JMP I, XCT chains, SAD, CAL, skips | 55 |
| `extend` | SEM/EEM/LEM/EMIR, 15-bit pointers, cross-field JMS/JMP | 30 |
| `eae` | MUL/DIV signed and unsigned, divide overflow, NORM, LRS/LLS/ALS, setup group | 211 |
| `misc` (`--sr 123456`) | autoindex, OAS, every OPR group, TAD/ADD link rules, LAW | 1,129 |
| `intr` | ION delay, interrupt entry, IORS, teleprinter completion | 1,340 |
| `tape` | reader (alpha and binary) and punch, timing and output frames | 1,594 (4 punched frames identical) |
| `lpt` (`--lpt`) | Type 647 initialisation, 1-3 character loads, print / space / both, cancelled print, interrupt, LPSE, IORS | 1,551 (20-byte printout identical) |
| `dectape` (`--dt`) | Type 550: search, write, reverse search, read-all through a turnaround, read with checksum, interrupt, CAF while moving, MMRS+MMLC in one IOT, IORS, MMEF | 886,327 (the last 65,536 step by step; final state, all memory and the tape identical) |
| `dtunits` (`--dtunits 1035 --dtlock 3`) | Type 550 drives: drive 1 writes while drive 0 (unit field 8) starts and writes, read back across drives, write lock, no tape, no drive, a drive deselected at speed runs off the reel and reports a select error when reselected, deselect while accelerating, CAF with two drives moving | 1,405,992 (halts at `end`; the last 65,536 step by step; final state, all memory and the four tapes identical) |
| `drum` (`--drm`) | Type 24 write, read back, read under interrupt, read to nonexistent memory, DRCS next sector, IORS | 15,368 (drum images identical) |

| DEC diagnostic (paper tape) | How it runs | Result |
| --- | --- | --- |
| MAINDEC 701 instruction test (DIGITAL-7-54-M, 1966), RIM load | RIM loader at 17770 reads the tape; the tape's own loader loads the test and halts at 17667 | 753,914 instructions; final state and memory identical to SIMH |
| MAINDEC 701, one test series | start 201, switches 000002 | normal halt at 2623 after 17,829,932 instructions; final state, memory and the last 65,536 instructions identical to SIMH |
| CONTEST II (DIGITAL-4-15A-M), switches 300003 | RIM load and run, compared with SIMH | first 25,000,000 instructions identical (load, instruction tests, checkerboard) |
| CONTEST II, whole program | RTL alone with 60 Hz ticks | FINAL STOP at 17726 after 33,463,881 instructions |

As a check that MAINDEC 701 detects faults on this RTL, SAD's XOR was changed
to OR in the microcode. The test halted at 765, in its SAD test, after 201,039
instructions. The microcode was then restored.

`scripts/run_all.sh` runs all of the above in order and ends with
"regression complete" (3 min 28 s on this container).

## Findings

These came up during bring-up. Each was found by the SIMH comparison, by
DEC's diagnostics or by a tool, not by reading the RTL.

1. **Rising-edge race through the Am2901 A latch.** TAD and RAL produced the
   wrong link. The slice RAM writes during the low phase, and at the next
   rising edge the transparent A latch reopens onto the new value, so glue
   sampling the slices' Y output at that edge saw the next state, not the
   result. The fix is a Y register captured at the falling edge (`y_q`) and a
   falling-edge copy of the shifter's link-out. Every edge-sampled consumer
   (link, EA, memory write data, sequencer conditions) uses the copy.
2. **Teleprinter timing.** SIMH's console output takes 1,000 instructions for
   the first character and 100 after that (`sim_putchar_s` sets the wait to
   `SERIAL_OUT_WAIT`). Modelling a constant 100 moved the first interrupt.
   The RTL now counts the same way (assumption A2).
3. **IORS bit 000002.** SIMH sets the Type 647 printer error bit when no
   printer is attached. The RTL reports the printer as absent in the same way
   (A5).
4. **SIMH history compression.** `ex` collapses equal runs into
   "a: thru b: same as above", which the memory comparison first misread as
   mismatches. The parser now expands these runs.
5. **EAE MUL details.** `mul` with no count means 64 steps (SC = 0), and the
   MUL prefix itself loads MQ from AC. The demonstration program had assumed
   otherwise; SIMH and the RTL agreed, and the program was fixed.
6. **Yosys 0.33 and the shared Am2901.** Synthesis of every Am29xx system
   stopped with "No latch inferred" on the slice register file read inside
   `always_latch`. The register-file reads in
   `design/amd_am29xx/amd_am2901/src/amd_am2901.sv` are now combinational
   assigns, and only the read data are latched. Checks after the change: the
   chip's own simulation (98,304 cases) passes, chip lint is clean, the chip
   synthesises to 72 latch bits, and the PDP-1 and PDP-8 systems now
   synthesise too (65,258 and 162,214 cells).

7. **IORS clock-enable bit (found by DEC's CONTEST II).** CONTEST II halted
   at 17246, which its writeup lists as "CLON did not turn on enable flag".
   The PDP-7 Users Handbook (F-75, Figure 16) gives IORS bit 7 (002000) as
   clock enable. SIMH defines that bit (`IOS_CLKON`) but never sets it, and
   the RTL had copied SIMH, so the SIMH comparison could not catch it. The
   RTL now reports the bit (A7). CONTEST II then passes its clock interrupt
   test and reaches its FINAL STOP. Post-mortem:
   `failure_notes/2026-12-12-pdp7-iors-clock-enable.md`.
8. **SIMH's clock after `step` (drum).** The first drum comparison
   completed 640 instructions earlier in SIMH than in the RTL. SIMH's first
   `step` command starts the instruction clock (`sim_gtime`) at 16,000, its
   timer calibration, while `run` starts it at 0 as the RTL does; the drum
   position is read from that clock. `oracle.py --drm` therefore runs SIMH
   to the program's halt with `run`. A second fault was in the test: its
   interrupt handler turned interrupts back on, so later done flags were
   taken by the handler and the polling loop never saw them.
9. **Printer done with no printer (found by DEC's CONTEST II).** With the
   Type 647 control added, CONTEST II stopped reaching its FINAL STOP and
   halted at 17311 with IORS 002006. Its flag-clearing sequence at 17215
   includes LPCB (706502); the control set done 1000 instructions later, as
   SIMH does even with no file attached, and the later IORS check found the
   printer done bit. A machine without a printer has no control to raise the
   flag, so with no printer fitted devices 65 and 66 now do nothing (A9).
10. **IOT results are ORed into AC (DECtape).** The first DECtape comparison
    differed at an MMRS+MMLC IOT without the AC-clear bit: SIMH ends every
    IOT with `LAC = LAC | iot_data`, so a status read without the clear bit
    gives AC OR status. The DECtape control, carried over from the PDP-1
    (where the device result replaces IO), replaced AC. Its result is now
    ORed in.
11. **SIMH does not save a written Type 550 tape.** In `pdp18b_dt.c` only the
    TC02 write path sets the unit's `WRITTEN` flag, so after a Type 550
    write SIMH's detach leaves the file empty. The oracle reads SIMH's tape
    buffer with `ex dt1 0-443777` instead of the file.

Two pre-existing problems in the Am2901 folder are unchanged by this work:
the cascade testbench lint warns UNOPTFLAT on `carry`, and the chip's formal
run does not complete under Yosys 0.33 (an `int` declaration in the ALU
properties is rejected). Both behave the same with the original file.

12. **Type 340 vector-continue at an edge (found by the directed display
    test, before commit).** A non-intensified vector-continue word that
    reached the raster edge raised its edge flag one cycle after the word
    ended, so the display kept fetching. It ran on into the next display
    list and plotted two extra points. The flags of a vector clamp now go
    through the same path as the dot flags, which commits them when the word
    ends.
13. **SIMH's PDP-7 display needs the Graphics-2 devices off.** With `set dpy
    enabled` alone SIMH reports a device number conflict at 05 with G2OUT
    and stops at the first instruction. The test disables G2OUT and G2IN.
14. **06 pulse 02 restarts a running display.** It clears the status, so a
    display that is still active fetches the word at its new address within
    a few instructions on the RTL, while SIMH waits up to 100 us. A test that
    reads DAC right after 06 pulse 02 therefore races. `test_dpy.py` stops
    the display with CAF first; the race is the hardware's, not a defect.
15. **The display oracle is built from SIMH's own display code.**
    `system/_shared/simh_display/build.sh` links SIMH's PDP-7 with a null
    window system that logs every `display_point` call. The point log is then
    SIMH's complete output.

## Boundaries

* The Type 340 display is checked against SIMH's display code on generated
  display lists only: the directed lists and 57 random seeds, 1.04 million
  points identical in order, with the final registers and memory. No real
  PDP-7 display program (for example the PDP-7 UNIX Space Travel port) has
  been run. Display timing is not compared, because SIMH's service interval
  comes from its calibrated host rate (spec A11). The vector dot pattern is
  SIMH's (A12), not a model of the 340's analogue vector generator.
* The real-time clock and the keyboard are tested functionally only. SIMH
  runs both from wall time, so there is no exact trace to compare.
* The real software run is DEC's MAINDEC 701 and CONTEST II diagnostics.
  CONTEST II runs with its reader, punch and teleprinter tests switched off
  (switches 1, 2 and 16 up); MAINDEC 701 starts at 201, after the console
  lamp checks at 170-200 that need an operator. PDP-7 UNIX and DECsys have
  not been run.
* After CONTEST II's clock test starts, the RTL is judged by the
  diagnostic's own checks, not by SIMH: SIMH has no clock-enable bit in
  IORS and runs its clock from wall time.
* There is no formal property set for the system.
* Nothing claims timing fidelity to the 1964 machine. The microcycle count
  per instruction is a property of this microcode, not of the original.

## Reproduction

SIMH's PDP-7 must be built from the SIMH sources (`make pdp7`) and named
through `SIMH_PDP7`:

```bash
SIMH_PDP7=/path/to/BIN/pdp7 sh system/pdp7_am29xx/scripts/run_all.sh
```
