# DEC PDP-7 — Am29xx bit-slice reconstruction

**First introduced: December 1964.** The PDP-7 was DEC's third 18-bit
computer and the first PDP built from Flip-Chip modules; about 120 were made.
It is the machine on which Ken Thompson wrote the first UNIX in 1969. The
introduction date is from the DEC timeline hosted by the Computer History
Museum ([DEC 18-bit timeline](https://archive.computerhistory.org/resources/text/DEC/dec.digital_(DEC)_timeline_1957-1997.102630354/18-bit.htm);
CHM catalogue record [102691359](https://www.computerhistory.org/collections/catalog/102691359/)).

This system rebuilds the PDP-7 on **five AMD Am2901 four-bit slices and one
Am2910 microsequencer** (the same chip set as the PDP-1 reconstruction next
door). The 18-bit word lives in a 20-bit slice chain. The microcode drives the
real slice models: AC and MQ are slice registers, every add, subtract,
compare and shift goes through the slice ALU, and the Am2910 sequences a
97-bit control store. The link, program counter, effective-address register,
the extend-mode and interrupt flip-flops and the EAE step counter are glue
logic, as they would be on a bit-slice board.

The original was built from DEC Flip-Chip modules, a decade before the
Am2900 family existed. Nothing here claims electrical or timing fidelity to
the 1964 machine; the reference for behaviour is the SIMH PDP-7 simulator
(`pdp18b_cpu.c` / `pdp18b_stddev.c` built with `-DPDP7`). See
[the specification](spec/spec.md) and [the report](report/final_report.md).

## Status

| Area | State |
| --- | --- |
| Instruction set (CAL, DAC, JMS, DZM, LAC, XOR, ADD, TAD, XCT, ISZ, AND, SAD, JMP, OPR, LAW, IOT) | microcoded; one-level indirect, autoindex 10-17; matches SIMH instruction by instruction |
| Type 177 EAE (MUL/DIV signed and unsigned, NORM, LRS, LLS, ALS, setup group) | microcoded loops on the slices; matches SIMH, including divide overflow, 64-step normalise and shift counts 0-63 |
| Extend mode, 32K words (Type 148) | SEM/EEM/EMIR/LEM, 15-bit indirect pointers, CAL to field 0 in extend mode, EMIR leaving extend mode on `JMP I` |
| Program interrupt | ION (one-instruction delay), IOF, interrupt to location 1 with L'EM'PC saved in 0, IORS status word (including the clock-enable bit that SIMH leaves out) |
| Teleprinter (03/04) | output timing as SIMH (1000 instructions for the first character, then 100); keyboard via the host bridge with SIMH's KSR conversion |
| Paper-tape reader (01) and punch (02) | alphanumeric and binary read, alphanumeric and binary punch; timing and punched output identical to SIMH |
| Real-time clock (00) | CLON/CLOF/CLSF, location 7 incremented by microcode on each host tick, overflow flag and interrupt (functional test; SIMH runs its clock from wall time) |
| Type 24 serial drum (60-62) | DRLR/DRLW, DRSS/DRCS, DRSF/DRSN/DRCF; 256-word sector transfers through the memory port, drum position and completion time from the instruction count as SIMH, done flag in IORS and as an interrupt; image attached with `--drm FILE` (SIMH format) |
| Type 647 line printer (65, 66) | LPCB with its initialisation time, LPB1/LPB2/LPB3 loads, print / space / print and space with the 8 spacing codes, LPSF/LPSE/LPCF, done in IORS and as an interrupt; the 120-character line buffer is on the printer side (host), printout written with `--lpt FILE` byte-identical to SIMH's |
| Type 550 DECtape (75, 76), TU55 drives 0-7 | MMSE/MMLC/MMRD/MMWR/MMRS and the flag skips; search, read, write, read-all, write-all with SIMH's motion, position and timing equations, headers, checksums, reverse-direction obverse words; interrupt and IORS bit; eight drives (unit field 1-7, 8 = drive 0), each with its own motion and position, so one tape decelerates while another starts; deselecting a moving drive sends it off the reel (detached; a selected drive reports a select error), write lock (`--dtwlk MASK`) and select errors for a drive with no tape or an invalid unit field; CAF decelerates every moving drive; images attached with `--dt FILE` (drive 1) or `--dtN FILE` (SIMH 18b format). The tape engine is the PDP-1 system's |
| CAF, device-33 skips | as SIMH `reset_all(1)` |
| DEC diagnostics | MAINDEC 701 instruction test (1966) and CONTEST II, read from DEC's paper tapes through the RIM loader: the 701 load and full test series match SIMH, CONTEST II matches SIMH for 25 million instructions and reaches its FINAL STOP with the clock test on the RTL |
| Random-program regression | 40 seeds x 2,000 operations (memory reference, OPR, LAW, EAE) identical to SIMH |
| Verilator lint | clean (`-Wall` with documented waivers) |
| Synthesis | 94,220 cells (75,381 in the eight-drive DECtape control, mostly its per-drive position and block arithmetic, 24,046 of them in the two position-distance units; 1,275 in the drum, 764 in the printer control and 7,692 in the Type 340 display control), 360 latch bits, all inside the five Am2901 slices (Yosys 0.33, generic gates, core memory as a stub) |
| Web front panel | lamps, switches, START/STOP/CONTINUE/SINGLE STEP/EXAMINE/DEPOSIT, paper-tape upload and the RIM loader, teletype in and out; driven by the RTL |
| Waveform capture | `--fst FILE` on the simulator writes an FST of the first N microcycles; no in-browser viewer |
| Type 340 display (05, 06, 07, 10) with the Type 342 symbol generator | `src/pdp7_dpy.sv`: display list fetched from core through its own read port; parameter, point, vector, vector continue, increment and character modes, slave and subroutine stops, scale, intensity, raster-edge flags and the hold they cause, CAF. Points leave as (x, y, intensity) strobes (`--dpy FILE`). Against SIMH built with a logging display (`system/_shared/simh_display`), `scripts/test_dpy.py` compares every plotted point in order, the final registers and memory: the directed lists (3,444 points) and 57 random seeds of 40 lists (1,038,257 points) are identical. Timing is not compared (spec A11); no light pen (A13); no real PDP-7 display program has been run |

## Web interface and waveform

![PDP-7 Am29xx front panel after the demonstration program](assets/web-interface.jpg)

The panel after **LOAD DEMO**, **START** and typing `hi` into the teletype
box: `tests/demo.s` prints a banner, a table of squares computed with the EAE
`mul` instruction, then echoes the keyboard. The lamps show the RTL machine's
PC, MA, MB, AC, L, MQ, IR, SC, interrupt and extend-mode state; the run was
stopped with **STOP**. The panel shows no waveform: the web page has no
viewer. A waveform of the same program is written by the simulator instead:

```bash
sh scripts/build_sim.sh
```

```bash
python3 scripts/pdp7asm.py tests/demo.s work/demo.img
```

```bash
work/obj/Vpdp7_am29xx --image work/demo.img --max-micro 20000 --fst work/waveform.fst --fst-cycles 4000
```

`work/waveform.fst` holds the first 4,000 microcycles (top level and one level
down: the slices' Y bus, the Am2910 microaddress, PC, IR, MA, the memory
strobes) and opens in Surfer or GTKWave.

Reproduce the panel (port 8097, `PDP7_PORT` overrides it):

```bash
sh scripts/run_panel.sh
```

Open <http://127.0.0.1:8097/>, press **LOAD DEMO**, then **START**, and type
into the teletype box.

To load a paper tape, press **MOUNT TAPE** and choose a raw 8-channel tape
image, press **TOGGLE IN RIM LOADER** (it puts DEC's loader in 17762-17776 and
sets the address switches to 17770), then **START**. DEC's MAINDEC 701 tape
loads this way and stops at 17670.

The machine follows DEC's PDP-7 manuals, listed in
[the specification](spec/spec.md#primary-references), which also names the
handbook features that are not built (I/O trap mode, the READ-IN key).

## Running

```bash
sh scripts/build_sim.sh
```

```bash
SIMH_PDP7=/path/to/pdp7 sh scripts/run_all.sh
```

`scripts/oracle.py tests/NAME.s` assembles a test with `scripts/pdp7asm.py`
(SIMH's PDP-7 symbol table), runs it on the RTL and on SIMH, and compares the
SIMH history columns (PC, L, AC, MQ before every instruction), the final
registers, all of memory and the punched tape. A memory image
(`NAME.img`) can be given instead of a source file.

`scripts/test_dpy.py [--fuzz SEED [--lists N]]` runs Type 340 display
lists; it needs `SIMH_PDP7_DPY`, SIMH's PDP-7 built by
`sh ../_shared/simh_display/build.sh SIMH_SOURCE OUTDIR` (`OUTDIR/pdp7dpy`).
`run_all.sh` runs it, the directed lists and eight random seeds, when the
variable is set.

`scripts/run_maindec.sh` fetches DEC's MAINDEC 701 and CONTEST II tapes from
the bitsavers archive (they are not stored here), toggles in the RIM loader
(`tests/rim_loader.img`) and reads each tape on the RTL, comparing with SIMH
where SIMH can follow.

- [Specification](spec/spec.md)
- [Verification report](report/final_report.md)
- [Test plan](plans/testplan.md)
