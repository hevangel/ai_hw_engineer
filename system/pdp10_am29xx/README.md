# DEC PDP-10 (KA10) — Am29xx bit-slice reconstruction

**PDP-10 debut: September 1967** ("September 1967: The PDP-10 debuts", DEC
36-bit timeline hosted by the Computer History Museum,
[36-bit.htm](https://archive.computerhistory.org/resources/text/DEC/dec.digital_(DEC)_timeline_1957-1997.102630354/36-bit.htm)).
The KA10 was the first PDP-10 processor: a 36-bit machine with sixteen
fast-memory accumulators, a two-segment relocation/protection scheme for
time-sharing and a seven-channel priority interrupt system.

This system rebuilds the KA10 on **nine AMD Am2901 four-bit slices and one
Am2910 microsequencer** (the chip set of the PDP-1, PDP-7 and PDP-8
reconstructions next door). The 36-bit word is exactly nine slices wide. The
microcode drives the real slice models: every add, subtract, compare, shift,
multiply step, divide step and floating-point fraction operation goes through
the slice ALU, and the Am2910 sequences a 122-bit control store of 676 words.
Fast memory (AC 0-17), the PC, the effective-address adder, the flags, the
step counter (SC), the PI system, the relocation registers and the I/O bus
are glue logic, as they would be on a bit-slice board.

The original was built from DEC Flip-Chip modules years before the Am2900
family existed. Nothing here claims electrical or timing fidelity to the 1967
machine; the behavioural reference is SIMH's KA10 (`kx10_cpu.c` built for
the KA). See [the specification](spec/spec.md) and
[the report](report/final_report.md).

## Status

| Area | State |
| --- | --- |
| Integer instruction set (MOVE, boolean, half-word, test, ADD/SUB, IMUL/MUL, IDIV/DIV, shifts and rotates incl. ASHC/ROTC/LSHC/JFFO, CAI/CAM, JUMP/SKIP/AOJ/AOS/SOJ/SOS, EXCH, BLT, AOBJP/N, JRST incl. JRSTF/JEN/HALT, JFCL, XCT, stack, JSR/JSP/JSA/JRA, byte instructions) | microcoded; matches SIMH instruction by instruction, flags included |
| Floating point (UFA, DFN, FSC, FAD/FSB/FMP/FDV in all eight modes, FADL/FSBL/FMPL/FDVL) | microcoded on a 64-bit working fraction carried as a slice register plus Q; rounding, long forms, exponent overflow/underflow and divide check as SIMH |
| Effective address | indexing and multi-level indirection, interruptible between levels |
| UUOs | LUUO 001-037 through 40/41, MUUO 000/040-077 and unassigned codes through 40/41 or 60/61 |
| Priority interrupt | seven channels, hold/restore, JEN dismiss, interrupt between indirect levels and in BLT |
| User mode | relocation and protection (PL/RL, PH/RH, write-protect flag) from DATAO APR, user I/O trapping, JRST 1 entry, exec return through traps |
| APR | flags, clock flag/enable from the host tick, overflow and floating-overflow interrupt enables, console data switches by DATAI APR |
| Console teletype (CTY 120) | output and keyboard with SIMH's 10,000-count output wait; interrupt-driven output matches SIMH to the instruction |
| Paper tape (PTR 104, PTP 100) and READ IN | ASCII and binary reading and punching, BLKI by interrupt, end of tape; READ IN loads a RIM10 block and starts it as SIMH's `boot ptr` (`--readin --tape T --punch P`, `scripts/mkptape.py` makes tapes) |
| DECtape (TD10, DTC 320 / DTS 324) | eight TU55/TU56 transports with SIMH's motion timing: search, read, read all, write data, forward and reverse, job-done and data-request interrupts (`--dt U:FILE` on SIMH 18b/36b images, `scripts/mkdtape.py`) |
| RP10 disk (DP 250) on a DF10 channel | eight RP03 drives with SIMH's timing: seek, recalibrate, read and write from channel programs (IOWD, skip, jump, control word store), search and sector errors, end of cylinder, missing core, write header refused (`--dp U:FILE` on SIMH disk images, `scripts/mkdisk.py`) |
| Console address switches | ADDRESS BREAK (APR flag and interrupt) and ADDRESS STOP on instruction fetch, data fetch or write at the address in the switches, as SIMH's AS/ACOND (`--as ADDR --acond C`, `--cont N` to continue after stops) |
| Line printer (LP10, LPT 124) | controller with status, both interrupt levels, clear and SIMH's timing; the bench formats the page as SIMH does (`--lpt FILE`) |
| Random-program regression | integer and floating-point mixes identical to SIMH (see the report) |
| DEC diagnostics | the 21 KA10 processor diagnostics of the KLAD pack (MAINDEC-10-DAKAA..DAKDB: basic instruction 1-13, reliability 1-4, advanced 1-2, arithmetic, random instruction) run under DEC's Subroutine Program where required; 20 run error-free, DAKAA-DAKAG identical to SIMH instruction by instruction, and DAKBD stops in memory sizing exactly as on SIMH (`scripts/run_diags.sh`) |
| Memory size | 16K-256K words (`--memk`); references above it set the non-existent-memory flag |
| Verilator lint | clean (`-Wall`, documented waivers) |
| Synthesis | 63,377 cells (the RP10 with its eight drives' state is 28,489 of them, the TD10 9,269), 648 latch bits (the nine slices' A/B latches), Yosys 0.33, core memory as a stub |
| Web front panel | lamps (PC, IR, MA, flags, PI), 16 ACs, address and data switches, START/STOP/CONTINUE/SINGLE INST/EXAMINE/DEPOSIT, teletype in and out; driven by the RTL |
| Waveform capture | `--fst FILE` on the simulator writes an FST of the first N microcycles |
| Not built | the RP10's second control (254), other disks and tapes; the panel has no READ IN key, printer view or address-condition switches |

## Web interface and waveform

![PDP-10 KA10 web front panel after the demo program and typed input](assets/web-interface.jpg)

The screenshot shows the panel after **LOAD DEMO**, **START**, and typing
`hi` at the echo prompt, then **STOP** (236,762 instructions, 3,680,000
microcycles). The panel has no waveform view, so no waveform is shown;
waveforms are written as FST files (below) and opened in Surfer or GTKWave.

```bash
sh scripts/run_panel.sh
```

Open <http://127.0.0.1:8099/> (`PDP10_PORT` overrides the port), press
**LOAD DEMO**, then **START**. `tests/demo.s` prints a banner, 1! to 12!
(IMUL, with decimal output by IDIV), the harmonic number H(10) × 1000
computed in floating point and converted with the UFA trick (2928), then
echoes the keyboard. In server mode the teletype runs with a 100-count output
wait instead of SIMH's 10,000 (`tty_fast_i`), because the panel is not a
SIMH comparison.

A waveform of the same program:

```bash
sh scripts/build_sim.sh
```

```bash
python3 scripts/pdp10asm.py tests/demo.s work/demo.img
```

```bash
work/obj/Vpdp10_am29xx --image work/demo.img --max-micro 20000 --fst work/waveform.fst --fst-cycles 4000
```

## Running

The oracle is SIMH's KA10 at a pinned commit with one fix to its event
queue (the report, finding 16). Build it once:

```bash
sh scripts/build_simh_oracle.sh /tmp/simh
```

```bash
SIMH_PDP10=/tmp/simh/BIN/pdp10-ka sh scripts/run_all.sh
```

`scripts/oracle.py tests/NAME.s` assembles a test with
`scripts/pdp10asm.py` (a MACRO-10 subset), runs it on the RTL and on SIMH,
and compares SIMH's `show cpu history` rows (PC, AC, E, flags, instruction)
with the RTL's instruction trace row by row, then the final PC and flags,
the accumulators and memory. `scripts/gen_fuzz.py` makes random programs for
the same comparison.

`scripts/run_diags.sh` fetches DEC's KA10 diagnostic listings from the
KLAD pack at pdp-10.trailing-edge.com (not stored here), extracts them with
`scripts/lst10img.py`, and runs them on the RTL, under DEC's Subroutine
Program where they need it.

- [Specification](spec/spec.md)
- [Plans](plans/implementation_plan.md) and [test plan](plans/testplan.md)
- [Verification report](report/final_report.md)
