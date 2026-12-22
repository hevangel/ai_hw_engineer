# ATI Graphics Solution test plan

The simulation checks compare the RTL with the reference model
`scripts/gs_model.py`, written from the spec and not from the RTL. The
bench `tb/gs_tb.cpp` replays a bus trace on the pins (I/O and memory
strobes, address, data, AEN, reset with the DIP switches). It writes each
read value and whole frames: one byte per dot holding RGBI, mono video,
display enable, hsync and vsync, with the field number and `clk_sel` in the
header. The model recomputes every dot of every dumped frame from the same
trace. It also checks line length, hsync width, lines per frame, the
16-line vsync, the border colour and the requested clock, and compares
every read (status ports with documented masks).

| Check | Source of truth | Script |
|---|---|---|
| 19 directed traces: MDA text with attributes, blink and cursor; 132x25 and 132x44 mono; Hercules pages 0/1; CGA 80x25 (blink and background-intensity variants) and 40x25 with cursor and blink phase; 132x25 colour; CGA 320x200 palettes 0/1, intensity and B/W; 640x200x2; Plantronics 320x200x16 (with plane swap) and 640x200x4 (both palettes); ATI 640x200x16 colour and emulation; bus decode (personality switch, windows, 16 KB CGA mirror, AEN, undecoded ports, write-only registers) | Model; CRTC tables are the IBM BIOS and the MS.COM tables (spec 9) | `gen_tests.py`, `run_sim.sh` |
| Random traces (default 8 in `run_all.sh`), cycling through 12 mode kinds with random register, attribute and memory contents | Model | `gen_tests.py --seeds`, `run_sim.sh` |
| Mode coverage gate: every one of mda, hgc, text80, text40, cga320, cga640, pl320, pl640, ati16 checked | Model coverage file | `run_sim.sh` |
| ATI GSDEMO1.COM in the colour configuration (60 Hz) and the emulation configuration (mono monitor, 50 Hz): the 16-colour box screen and the restored text screen | Model, plus every pixel against the bands GSDEMO1.C draws (colour order, rows 21-180, columns 21-620, RED=08h and HI_INTENSITY=01h bit mapping) and a blank text screen with only the cursor | `run_dos.py`, `check_software.py`, `run_software.sh` |
| ATI MS.COM MultiSwitch keywords C80, C132, MT, MG1, MG2 (non-resident) | Model, plus the geometry of the mode the manual names | same |
| Variants: every row above runs on VARIANT 0 (CW16800-A), 1 (CW16800-B) and 2 (18700 GS-SC), each against `gs_model.py --variant`. The mode gate requires all 9 modes on 1 and 2. On 0 it requires the 7 non-Plantronics modes and fails if pl320/pl640 ever appear (the Plantronics traces must render as CGA there) | Model with the variant's register set (spec 1.1, A9) | `run_sim.sh`, `run_software.sh` |
| Mutation check: 14 planted faults (plane-pair order, 9th-column range, CGA mirror, emulation bank, vsync length, cursor blink, palette set, blink enable, underline row, 40-column doubling, Plantronics swap, CRTC row advance, Plantronics kept on the CW16800-A, Plantronics dropped on the Plus) must each produce a mismatch on some variant | Bench and model | `run_mutation.sh` |

Not covered by simulation: CPU wait states and display-memory contention
timing (not modelled). Interlace, light pen and cross-monitor conversion are not
modelled (A6, A10, A7). The status-bit timing seen by the DOS programs comes
from the harness's virtual clock, not from the RTL (see the report).
