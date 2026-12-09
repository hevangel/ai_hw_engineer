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
| Random programs vs SIMH | `sh scripts/run_fuzz.sh 40 2000` | 40 / 40 seeds identical (memory reference, OPR, LAW, EAE mixes) |
| Keyboard and clock | `python3 scripts/test_io.py` | PASS (functional: SIMH paces both from wall time) |
| Synthesis | `sh scripts/run_synth.sh` | 8,929 cells, 360 latch bits (the five slices' A/B latches), `check -assert` clean, Yosys 0.33 |
| Front panel | `sh scripts/run_panel.sh`, LOAD DEMO, START, type `hi` | banner, squares table and echo `HI` on the teletype; screenshot in `assets/` |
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

`scripts/run_all.sh` runs all of the above in order and ends with
"regression complete".

## Findings

These came up during bring-up. Each was found by the SIMH comparison or by a
tool, not by reading the RTL.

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

Two pre-existing problems in the Am2901 folder are unchanged by this work:
the cascade testbench lint warns UNOPTFLAT on `carry`, and the chip's formal
run does not complete under Yosys 0.33 (an `int` declaration in the ALU
properties is rejected). Both behave the same with the original file.

## Boundaries

* The Type 647 line printer, DECtape, drum and display are not built.
* The real-time clock and the keyboard are tested functionally only. SIMH
  runs both from wall time, so there is no exact trace to compare.
* No real PDP-7 software has been run yet: the original PDP-7 UNIX and
  DECsys tapes need peripherals that are not built. The regression uses
  directed and random programs compared instruction by instruction with SIMH.
* There is no formal property set for the system.
* Nothing claims timing fidelity to the 1964 machine. The microcycle count
  per instruction is a property of this microcode, not of the original.

## Reproduction

SIMH's PDP-7 must be built from the SIMH sources (`make pdp7`) and named
through `SIMH_PDP7`:

```bash
SIMH_PDP7=/path/to/BIN/pdp7 sh system/pdp7_am29xx/scripts/run_all.sh
```
