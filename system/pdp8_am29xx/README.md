# PDP-8 (1965) on an Am29xx bit-slice datapath

A functional reconstruction of the original 1965 PDP-8 built from **three AMD
Am2901 4-bit slices**, an **Am2910 microprogram sequencer** and a microcoded
control store: 12-bit words, 4K of core, the eight opcode groups, auto-index,
the front panel, an ASR-33 style console and paper-tape reader/punch. Status:
CPU, memory, panel and console are implemented and verified against an
independent instruction-set model and SIMH; DEC's MAINDEC-8E processor
diagnostics pass against SIMH; DEC's FOCAL, 1969 interpreter loads from its
original paper tape and plays the 1969 *Lunar Module* (lunar lander) game,
printing the same output as SIMH, character for character.

The original PDP-8 did not use Am29xx parts — those are 1970s components. This
is a retro-computer implemented with deliberately later chips; the architecture
is the 1965 machine, the implementation technology is bit-slice. Reused chip
models come from the canonical [Am29xx family](../../design/amd_am29xx/README.md)
(`amd_am2901`, `amd_am2910`).

## History

Digital Equipment Corporation introduced the PDP-8 in **1965** at **$18,500**.
It was a 12-bit, single-accumulator machine with 4K words of core memory, sold
as a "Programmable Data Processor" because the company's backers did not want
DEC to be seen selling "computers". The PDP-8 family became the best-selling
computer in the world by 1973 and is often described as the Model T of the
industry: the first computer mass-produced at a price almost anyone could
afford. Sources: D. W. Jones, [PDP-8 FAQ](https://homepage.divms.uiowa.edu/~jones/pdp8/faqs/)
(model table: PDP-8, 1965, $18,500, 12 bits, ~50,000 sold; "the first computer
to be mass produced at a cost that just about anyone could afford"), and the DEC
PDP-8 handbook material summarised in the [specification](spec/spec.md).

The Am2901 slice first appeared in **1975** (contemporary August 1975
*Microcomputer Digest* coverage cited in
[the chip profile](../../design/amd_am29xx/amd_am2901/README.md)); the Am2910
is documented as existing **by 1978**, with its exact introduction year not
established ([chip profile](../../design/amd_am29xx/amd_am2910/README.md)).

## Peripherals (host-media ports, checked against SIMH)

| Device | Code | Check |
| --- | --- | --- |
| LP08 line printer | 066 | output vs SIMH |
| DK8-EA clock | 013 | register/skip behaviour; tick from host |
| RX8E / RX01 floppy | 075 | disk image and memory vs SIMH |
| RK8E / RK05 disk (DMA) | 074 | disk image and memory vs SIMH |
| TM8E / TU10 tape (one drive) | 070-072 | tape image and memory vs SIMH |
| ASR-33 low-speed reader / punch | 03 / 04 | the reader's frames reach the program as keyboard characters (`+lsr`), and the punch records the printer stream (`+tty`). DEC's low-speed RIM loader reads the DEC-08-LBAA binary loader tape, and that loader reads FOCAL. The result equals SIMH's memory (`test_loaders.py`). DEC's Binary Punch-Teletype (DEC-08-YX1A-PB, 1969) punches FOCAL's 0200-3777 through the teleprinter with the operator's switch settings at its halts (`+swseq`). The 4,121-frame tape equals SIMH's, except the last trailer frame, which SIMH has not sent when the program halts. The binary loader reads it back through the low-speed reader into a cleared block with AC 0 (`test_punch.py`) |
| High-speed reader / punch (Type 750 / 75) | 01 / 02 | separate flags and data path (`+ptr`, `+ptp`); the same loader chain through the high-speed RIM loader gives the same memory (`test_loaders.py`) |
| TC08 / TU56 DECtape (units 0-7, 12b format) | 076-077 | search, write, reverse read, read-all with headers and checksum; memory, tape image and per-wait poll counts (instruction-level timing) vs SIMH (`test_dt8.py`); unit select, a deselected tape running off the reel, write lock, unattached units and CAF decelerating every moving unit vs SIMH (`test_dt8_units.py`) |

Run with `TB=work/obj_new/Vtb_top python3 scripts/test_periph8.py` (and `scripts/test_dt8.py`) after `. work/env.sh`.
TC08 timing uses SIMH's time base, one tick per instruction; a due tape event holds the
processor at its instruction-boundary test while the data-break cycles (7754/7755) run.
Simplifications: RK8E ignores memory-extension fields, RX8E has no
RX02 or timing, TM8E compare mode only reads and units 1-7 are absent. MAINDEC-8E D0AB, D0BB,
D0DB, D0EB, D0FC and D0GC pass in full lockstep with SIMH; D0CC is checked in lockstep for its first 60,000 instructions and was also run to completion once (1.13 billion instructions, about 3.9 hours) with the halt address, AC, link and all 4K of memory equal to SIMH's.

## Web interface and waveform

![PDP-8 web front panel and live waveform](assets/web-interface-waveform.png)

The panel is driven by the synthesizable RTL, not by a software model. The
capture shows a looping printer program (`PDP-8 AM29XX READY`) running with the
panel in free-run: the PC, MA and MB lamp rows track the instruction stream,
the console panel shows the printer output, and the waveform draws the last 160
cycles of PC, AC, LINK and RUN from the simulator's trace ring. AC is flat
because the loop clears it for every character; PC shows the staircase of
successive instruction addresses.

Reproduce:

```sh
sh scripts/build.sh
PDP8_PORT=8099 python3 host/server.py           # inside the container
# browser: http://localhost:8099/?run=1
```

`?run=1` starts free-run on load. Without it, use the RUN (free), STEP and key
buttons. The page was captured with headless Chrome at 1400x980 after the loop
had printed several banners.

## Run

```sh
# from the repository root, with the ai-hw-engineer image
docker run --rm -p 8099:8099 -v "$PWD:/repo" -w /repo/system/pdp8_am29xx \
    ai-hw-engineer:latest sh -c 'sh scripts/build.sh && PDP8_PORT=8099 python3 host/server.py'
```

Then open `http://localhost:8099/`. The front panel offers:

- twelve switch-register toggles (address, deposit data and OSR operand),
- LOAD ADDR, EXAMINE, DEPOSIT, START, STOP, CONT, STEP,
- a console field that types into the keyboard device and shows printed output,
- a paper-tape file picker that loads the reader image.

Initial actions for a hand-entered program: toggle the address, LOAD ADDR,
toggle the data, DEPOSIT, repeat, then LOAD ADDR to the first word and START.

## Verification and boundaries

```sh
docker run --rm -v "$PWD:/repo" -w /repo ai-hw-engineer:latest \
    sh system/pdp8_am29xx/scripts/run_all.sh
```

Runs the microassembler, lint, both testbenches, the host simulator build, 47
instruction-set agreement tests (exhaustive operate encodings, directed
addressing/control, 40 random programs) against the independent model in
`scripts/pdp8_ref.py`, the panel/interrupt sequence, and Yosys synthesis.
Latest results: **47 passed, 0 failed; panel and interrupt PASS; synthesis
5,365 cells (4,829 LUT4, 216 latches, 319 flip-flops)** for the CPU-only
build; with every peripheral the generic-gate netlist is 250,099 cells (see
the report).

Known boundaries, recorded in full in the [report](report/final_report.md):

- **DEC MAINDEC-8E diagnostics D0AB, D0BB, D0DB, D0EB, D0FC and D0GC run to
  their expected halts in lockstep with SIMH** (D0CC, which runs for hours even in SIMH, is checked in lockstep for its first 60,000 instructions; a one-off full run reached the same halt, AC, link and memory as SIMH; `scripts/run_maindec.py`,
  needs a SIMH build).
- **FOCAL, 1969 and the Lunar Module game** (`scripts/run_focal.py`, about 25
  minutes, run by `run_all.sh` when `SIMH_PDP8` is set): the RTL loads DEC's
  DEC-08-AJAE-PD tape (FOCAL, 1969 with 4K INIT, read from an original tape in
  Cam Farnell's collection on ibiblio, checked by SHA-256). A typist then
  answers the initial dialogue, types the 40-line *Lunar Module* listing from
  DEC's *FOCAL Demonstration Programs* (DEC-08-XJFA-D, 1970;
  `tests/focal/lunar.fc`), lists it, plays one game and declines another.
  The 6,278 printed characters equal SIMH's, ending at FOCAL's `*` prompt.
  The fuel rates reproduce DEC's printed sample run: on the Moon at 191.27
  seconds, 9.44 M.P.H., 550 lbs of fuel left, "GOOD LANDING-(COULD BE
  BETTER)". The typist waits for each prompt and types ten characters a
  second, like an ASR-33 (spec A14). Blanks inside the listing's quoted
  strings are estimates (spec A15).
- **DECtape is the TC08** (a PDP-8/I-era controller), not the 1965 Type 552
  controller with TU55 transports. Its programming interface differs, and
  the 552 is not built.
- **OS/8 is not claimed.** OS/8 needs at least 8K of memory and a system
  device. This machine has 4K and no memory extension, so OS/8 does not
  boot. The RK8E, RX8E and TC08 controllers are checked with directed
  programs only.
- **No EAE**: group 3 provides only CLA/MQA/MQL/SWP; BSW and the processor
  IOTs (SKON, SRQ, GTF, RTF, SGT, CAF) are PDP-8/E-compatible additions.
- **Not cycle accurate**: a memory-reference instruction is roughly 12-18
  microcycles; character timing is instantaneous.
- **Interrupt coverage is directed**, not exhaustive.
- Verification compares the RTL against a model written from DEC and SIMH
  documentation. Agreement with SIMH is not proof of agreement with the
  original hardware; the assumption ledger lists every such item.

- [Specification](spec/spec.md)
- [Implementation plan](plans/implementation_plan.md)
- [Test plan](plans/testplan.md)
- [Verification report](report/final_report.md)
- [Microprogram source](src/pdp8_microcode.asm)
