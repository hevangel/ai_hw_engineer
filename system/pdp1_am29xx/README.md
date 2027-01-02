# DEC PDP-1 — Am29xx bit-slice reconstruction

**First introduced: 1959.** DEC's PDP-1 was the company's first computer and
the first commercial machine designed for interactive use; about fifty were
built. The Computer History Museum's PDP-1 restoration exhibition records the
1959 launch and the machine's role in early interactive computing, including
Spacewar! ([CHM PDP-1 exhibition](https://www.computerhistory.org/pdp-1/introduction)).
The exhibition states the year, not a month, so no month is asserted here.

This system reconstructs the PDP-1's 1961 instruction set on **five AMD
Am2901 four-bit slices and one Am2910 microsequencer**, with the 18-bit
architectural word carried inside a 20-bit slice chain. It is a working
machine, not a behavioural CPU standing in for the parts: the microcode drives
the real slice ALU and register file, the Am2910 sequences the control store,
and 4096 words of core memory (up to 64K with the Type 15 memory extension), the console, the paper-tape reader and punch,
the typewriter and a Type 30 point-plot display are wired around them.

The original PDP-1 was built from DEC 5000-series discrete modules; the Am2900
family arrived in 1975, sixteen years later. This reconstruction answers the
owner-requested question "could the PDP-1 be built from Am29xx parts, and would
it then run its own software?" It makes no claim of transistor-level,
electrical or package-level fidelity to either machine — see
[the specification](spec/spec.md) for the sourced profile, the assumption
ledger and the stated limits.

## Status

| Area | State |
| --- | --- |
| 1961 instruction set (27 legal opcodes incl. `mus`/`dis`) | implemented in microcode and verified |
| External oracle comparison | 148 instructions of nine directed programs match the SIMH PDP-1 exactly (PC/AC/IO/OV/program flags); the directed programs, a differential fuzz and every device test match SIMH |
| Verilator lint | clean (`-Wall` with documented local waivers) |
| Synthesis | 67,467 cells with every peripheral (Yosys 0.33); 360 latch bits, all inside the five Am2901 slices |
| Paper-tape reader and punch (IOT 01, 02, 30, 05, 06) | frame-level reader (`rpa` frames, `rpb` words from channel-8 frames, completion pulse or reader flag and `rrb`) and punch (`ppa`, `ppb`): the RTL copies the historic Spacewar! 3.1 RIM tape (8,570 frames) through all three read modes to its punch, and the punched tape is identical to the predicted frames and to SIMH's (`test_ptr.py`) |
| Console keys | START (up or down), STOP, CONTINUE, EXAMINE, DEPOSIT and READ IN in the microcode, with extension, address, test word, sense and EXTEND switches; READ IN of the Spacewar! 3.1 tape leaves the same memory and start address as SIMH's `boot ptr` (`test_console.py`) |
| Typewriter (IOT 03), IBM Model B with a Soroban encoder and decoder ([source](spec/spec.md#5-io-and-peripherals)) | FIO-DEC codes to the host typewriter model (`host/fiodec.py`), which holds case and ribbon; all 62 printing codes in both cases, case and ribbon shifts and carriage return print the same text as SIMH's typewriter (`test_tty.py`). Keyboard (IOT 04): typed text gives the same FIO-DEC codes, with SIMH's case shifts, program flag 1 and status words as SIMH's keyboard fed by its SEND command (`test_kbd.py`, 30 keys, 39 codes) |
| Type 30 display | functional point-plot model, exercised by the panel demo |
| Sequence break | one channel and 16-channel (`--sbs16`, SIMH `set cpu sbs`); block 4*level gets AC, OV'EXT'PC, IO, entry at +3, `JMP I` 4l+1 dismisses and restores OV. Nesting test (`test_sbs.py`), device-completion breaks (`test_drumsbs.py`) and 16-channel priority/ISB/ASC/DSC/CAC (`test_sbs16.py`) checked against SIMH |
| Type 64 line printer (IOT 45) | output byte-identical to SIMH (`test_lpt.py`) |
| Type 32 clock (IOT 32) | 1 ms counter with host tick (`test_clock.py`); no SIMH comparison (SIMH uses wall time) |
| Type 24 serial drum (IOT 61-64) | memory and drum image identical to SIMH (`test_drum.py`) |
| Type 23 parallel drum (IOT 61-63, `--drp`) | in place of the Type 24 as in SIMH: 32 fields of 4096 words, simultaneous read and write fields, word count, break on address (DBA), drum position (DRA) on SIMH's instruction time base; memory, drum image, positions and break PC identical to SIMH (`test_drp.py`) |
| Spacewar! 3.1 | boots through the RIM loader and paper-tape reader (RPB I); the core image at start equals SIMH's. The game then runs with no player input, and every Type 30 point SIMH plots (27,000-29,000 per run: SIMH paces its display waits by host time) is identical in order, position and intensity on the RTL (`test_spacewar.py` with `PDP1_DPY_BIN`, a headless SIMH display build from `system/_shared/simh_display`). This comparison found the `law i` defect (failure note 2026-12-24). A second run with scripted control-box input (`--ctl-script`) matches in all of its roughly 41,900 points |
| Type 550 DECtape (IOT 01 pulses 03-07) | one transport (unit 1); SIMH motion/position model with an instruction time base; search, read, write, read-all, checksum, reverse complement-obverse. Memory and tape image identical to SIMH over a 1.4M-instruction run (`test_dectape.py`) |
| Type 32 light pen, Spacewar! control boxes (custom hardware built by the players, not a DEC device) | pen sets flag 3 when a plot lands within 16 screen units of the host pen position (`--pen x,y`); IOT 11 reads the host control word (`--ctl`, or `--ctl-script FILE` with `POINTS WORD` lines), as SIMH's `spacewar_switches` (`test_pen.py`, no SIMH run: SIMH needs its display library) |
| Program flags, `lap` | `stf/clf n` (n = 7 all), `szf`, `lap` compared with SIMH (`tests/flags.pdp1`); fixed an assembler off-by-one in `stf/clf`, flags that could only be cleared, missing `lap`, and wrong Type 30 scaling for negative coordinates |
| Check-status word (IOT 33) | every SIMH bit: light pen, reader, typewriter out/in, punch, serial drum, sequence break on, print and space done, parallel drum busy; compared with SIMH after punch, print and space completions (`test_cks.py`); light-pen bit checked in `test_pen.py` |
| Memory extension (Type 15, up to 64K, `--mem K`) | 16-bit PC with bank-relative direct addresses, EEM/LEM (IOT 74), one-level 16-bit indirection in extend mode, OV'EXT'PC link words for JSP/JDA/CAL/LAP and breaks, CAL in the current bank, break dismissal restoring extend mode; unfitted memory reads 0. An 8K program is identical to SIMH instruction by instruction and in memory (`test_ext.py`, which also takes a break in bank 1) |

What runs today: the machine boots from the front panel, executes the full
1961 instruction set, plots points on the Type 30 model, types concise-coded
characters, and halts. The directed regression in `tests/` and the microcode
regression in `scripts/` cover every opcode.

## Web interface and waveform

![PDP-1 Am29xx front panel running Spacewar! 3.1](assets/web-interface.jpg)

The panel with Spacewar! 3.1 running on the RTL, loaded with **MOUNT SPACEWAR!
TAPE** and **READ IN**: the Type 30 display shows the most recent 4,000 points
the program plotted, the console table shows the live
PC/AC/IO/IR/MB/MA/flags of the RTL machine, and the typewriter pane still
shows the message of the demonstration (`tests/demo.pdp1`) that runs when the
server starts. The waveform panel captures
4,000 microcycles to `work/waveform.fst` and embeds the bundled Surfer viewer;
the screenshot above shows the front panel, not the waveform viewer. See
[the report](report/final_report.md) for the capture commands and the current
limits of the Surfer embedding.

Reproduce:

```sh
docker run --rm -p 127.0.0.1:8090:8090 -v "$PWD:/work" -w /work \
    ai-hw-engineer:latest sh system/pdp1_am29xx/scripts/run_panel.sh
```

Open <http://localhost:8090/> and press **LOAD DEMO**; it loads and runs.
The console keys act on the RTL machine: set the address switches and press
**START**, **EXAMINE** or **DEPOSIT** (which stores the test word). **MOUNT TAPE
FILE** puts a raw 8-channel tape image (`.rim`) in the reader; **READ IN** loads
it and starts its program, with no loader in memory. **STOP** halts, **CONTINUE**
goes on. **CAPTURE
4000 CYCLES** writes the FST and opens Surfer at `/surfer/?load=/waveform.fst`.

## Run

The machine is a SystemVerilog model built with Verilator. From the repository
root, in the project tool image:

```sh
sh system/pdp1_am29xx/scripts/build_sim.sh          # builds work/obj/Vpdp1_am29xx
sh system/pdp1_am29xx/scripts/run_panel.sh          # web front panel on :8090
```

Batch use, for the oracle diff or a single program:

```sh
system/pdp1_am29xx/work/obj/Vpdp1_am29xx --batch \
    --image work/demo.hex --trace work/demo.trace --max-micro 4000
```

## Verification and boundaries

```sh
sh system/pdp1_am29xx/scripts/run_lint.sh      # verilator --lint-only -Wall
sh system/pdp1_am29xx/scripts/run_synth.sh     # yosys elaboration and cell count
sh system/pdp1_am29xx/scripts/run_all.sh       # lint, oracle-diff inputs, synthesis
```

The oracle is SIMH's PDP-1 simulator (`PDP1/pdp1_cpu.c`, commit pinned in
`spec/reference/simh_commit.txt`), an independent implementation that runs the
same memory image and prints its instruction history. The comparison covers
PC, AC, IO and OV at every instruction start and stops at the first difference.
Current result: every instruction matches across the directed
programs (arithmetic with positive/negative zero and end-around carry, logic,
all twelve shift/rotate subcodes, jumps and subroutine linkage, the skip group,
index/compare, and the operate group).

The two arithmetic defects this oracle first found (a spurious overflow on
`0o370000 + 0o4000`, and an end-around-carry repair loop on `0o1235 - 1`)
were fixed in the ADD/SUB microcode and glue; `tests/smoke.pdp1` and
`tests/demo.pdp1`, which reproduced them, now match SIMH instruction by
instruction (11 and 717 instructions), and `tests/eac.pdp1` covers signed
zero, sticky OV and the OV'PC link.

Not covered, and stated as limits rather than implied: no transistor-level or
electrical timing, no destructive core read and no PDP-1D extensions.
`mus`/`dis` are the 1961 *step* instructions, compared with SIMH by the fuzz
runs; the later hardware multiply-divide option is not built.

`scripts/run_formal.py` proves every instruction except `xct` and `iot` on the
real microcode and slices (yosys and yosys-abc, about four minutes).

- [Specification](spec/spec.md)
- [Implementation plan](plans/implementation_plan.md)
- [Test plan](plans/testplan.md)
- [Verification report](report/final_report.md)
