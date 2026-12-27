# Sega SG-1000

An NTSC Sega SG-1000 in SystemVerilog with a browser front panel: Z80 CPU,
TI TMS9918A video processor with 16 KiB VRAM, TI SN76489AN sound generator,
1 KiB RAM, a cartridge slot, two joypads and the PAUSE switch. It runs the
project's diagnostic cartridge and three freely licensed homebrew games, with
screens matching MAME pixel for pixel.

**First introduced: 15 July 1983** in Japan, Sega's first home console,
released the same day as Nintendo's Famicom
([SG-1000 history](https://en.wikipedia.org/wiki/SG-1000), a secondary
source). Its hardware design led to the Mark III and Master System.

## Web interface and waveform

![SG-1000 web panel running a homebrew game](assets/web-interface.jpg)

Cheril Perils (Mojon Twins) at about frame 1230, started and played from the
panel. **No waveform is shown:** the panel captures an FST that can be
downloaded, but Surfer was not installed where the screenshot was taken, so
the embedded viewer and its signal preset are untested.

## Run

From the repository root, in the project image (publish the port on the
loopback interface only):

```sh
sh system/sega_sg_1000/scripts/run_system.sh
```

Open <http://localhost:8103/> (`SG1000_PORT` changes the port). The script
generates the diagnostic cartridge and downloads the three games from
archive.org into `work/roms/` with pinned hashes. You can also load your own
cartridge image (up to 48 KiB) that you are entitled to use; no commercial
software is included.

Press **Run**, then: arrows, Z, X for player 1; W A S D, G, H for player 2;
P for PAUSE; **Sound on** for audio. The RTL simulation reached about half of
real speed on the development machine, so sound has gaps.

## Verification and boundaries

```sh
sh system/sega_sg_1000/scripts/run_all.sh
```

Needs MAME as well as the project tools (`MAME=<path>`); the project image
does not include it. Lint, board testbench, MAME comparison, backend API test
and synthesis pass. CPU timing is exact per instruction but not per bus
cycle, only NTSC is modelled, and no commercial SG-1000 cartridge was tested.

- [Specification](spec/spec.md)
- [Implementation plan](plans/implementation_plan.md)
- [Test plan](plans/testplan.md)
- [Verification report](report/final_report.md)
