# ATI Graphics Solution verification report: 2026-12-20

## Result

The RTL (`src/`) matches the reference model `scripts/gs_model.py` on
every dot of every dumped frame and on every bus read, in all nine display
modes. The model was written from the specification (ATI's manual, ATI's
`GSDEMO1.C`, the MS.COM disassembly record, the MC6845 data sheet and IBM
conventions), not from the RTL. ATI's own DOS software was run against the
card: its 16-colour demo and five MultiSwitch modes. Their frames match the
model and, independently of the model, the screen that `GSDEMO1.C` draws,
pixel for pixel. The unbounded formal proofs hold, every planted fault is
caught, and the design synthesizes without latches.

All commands ran in `hevangel/ai-hw-engineer:latest` (Verilator 5.054,
Yosys 0.71, SBY with abc pdr and yices, Python 3.14.4, unicorn 2.1.4
installed by the script):

```sh
sh design/ati_graphics_solution/scripts/run_all.sh
```

| Gate | Command | Result |
|---|---|---|
| Inputs | `scripts/get_inputs.py` | IBM 5788005 font (86Box ROM set, pinned commit) SHA-256 `37527f66...9304`, glyph layout checked; ATI diskette zip `bc434d11...ae90`; GSDEMO1.COM, GSDEMO1.C, MS.COM and ALLTEST.COM hashes checked after extraction |
| Lint | `scripts/run_lint.sh` | `verilator --lint-only -Wall` clean; the only waivers are `lint_off` blocks around documented unused register bits and parameters (0 s) |
| Formal | `scripts/run_formal.sh` | abc pdr PASS (unbounded) for the CRTC and the card top (RAM/ROM black-boxed); smtbmc yices: 4 of 4 and 10 of 10 covers reached (4 s) |
| Simulation | `scripts/run_sim.sh 8` | 19 directed and 8 random traces (540,062 trace lines), 32 frames, 9,282,256 dots identical RTL/model; every read equal; mode coverage gate: all 9 modes (37 s) |
| ATI software | `scripts/run_software.sh` | GSDEMO1.COM (colour 60 Hz and emulation 50 Hz) and MS.COM C80, C132, MT, MG1, MG2: 9 frames, 2,642,364 dots identical RTL/model; `check_software.py` checks every box pixel against GSDEMO1.C (16 s) |
| Mutation | `scripts/run_mutation.sh` | 12 of 12 mutants killed by a frame or read mismatch (113 s) |
| Synthesis | `scripts/run_synth.sh` | Yosys `synth -flatten`, `check -assert` clean, 1,526 generic cells, 307 flip-flops; display RAM and font ROM black boxes; no `Latch inferred` (1 s) |
| Whole flow | `scripts/run_all.sh` | PASS in 160 s from a clean work directory (`work/inputs`, `work/pydeps` kept) |

## Display geometry

Measured from the RTL dot stream (identical to the model's). Rates use the
clock that `clk_sel` requests. The 132-column clock is the nominal 22.9 MHz
of assumption A5.

| Mode (CRTC table) | `clk_sel`, MHz | Dots/line | Lines | Active | Line rate | Frame rate |
|---|---|---|---|---|---|---|
| MDA 80x25 (BIOS, MS 0A59h) | 1, 16.257 | 98 x 9 = 882 | 370 | 720 x 350 | 18.43 kHz | 49.82 Hz |
| Hercules 720x348 (MS 0C0Dh) | 1, 16.257 | 55 x 16 = 880 | 368 | 720 x 348 | 18.47 kHz | 50.20 Hz |
| 132x25 mono (MS 0B42h) | 2, ~22.9 | 155 x 8 = 1240 | 370 | 1056 x 350 | 18.47 kHz | 49.91 Hz |
| 132x44 mono (MS 0BB5h) | 2, ~22.9 | 155 x 8 = 1240 | 370 | 1056 x 352 | 18.47 kHz | 49.91 Hz |
| CGA text, 320/640 graphics, Plantronics (BIOS, MS 0DDAh/0D70h) | 0, 14.318 | 912 | 262 | 640 x 200 | 15.70 kHz | 59.92 Hz |
| 132x25 colour (MS 0914h) | 2, ~22.9 | 182 x 8 = 1456 | 262 | 1056 x 200 | 15.73 kHz | 60.03 Hz |
| ATI 640x200x16 colour (GSDEMO1, MS 09E8h) | 0, 14.318 | 113 x 8 = 904 | 266 | 640 x 200 | 15.84 kHz | 59.54 Hz |
| ATI 640x200x16 emulation (GSDEMO1, MS 0D14h) | 1, 16.257 | 98 x 8 = 784 | 414 | 640 x 400 | 20.74 kHz | 50.09 Hz |

The frame rates agree with ATI's own expectation in GSDEMO1.C: 60 ± 5 Hz in
colour and 50 ± 5 Hz in emulation. The emulation line rate depends on the
clock assumption A5 (see Limitations).

## ATI software runs

`scripts/run_dos.py` runs the unmodified .COM files on an 8086 (unicorn)
with a PSP, a BIOS data area, DOS console and exit services, INT 16h
keyboard, INT 1Ah time and the minimum of INT 10h that MS.COM calls.
Every OUT to 3B0h-3BFh/3D0h-3DFh and every memory write to A0000h-BFFFFh
made by ATI's code becomes a trace line. The harness itself touches the
card only in two places: a power-on mode-3 setup standing in for the system
BIOS, and the INT 10h stand-in, which performs the IBM BIOS port and
memory writes.

| Run | ATI's port writes (excerpt) | Frame checked |
|---|---|---|
| GSDEMO1 colour (60 Hz) | 3DDh=80h, CRTC table 70 50 58 0A 40 ..., 3D8h=0Ah, 3D9h=30h | 640x200, 16 bands in ATI's colour order, every pixel; then text mode restored, only the cursor lit |
| GSDEMO1 emulation (50 Hz, mono monitor) | 3DDh=80h, 3DFh=A2h, table 61 50 52 08 32 ..., 3DFh=A0h | 640x400, each source row doubled, every pixel; text restored |
| MS C80 | 3DFh=80h, 3DDh=00h, BIOS mode 3 | 80x25 colour text geometry |
| MS C132 | 3DFh=90h, table B5 84 97 ... | 1056x200, 1456 dots/line |
| MS MT, MG1, MG2 | 3DFh=40h, 3BAh=44h, 3BFh=00h, 3B8h=29h | MDA 720x350, 882x370 |

`MS L25` makes the same port writes as `C132`. `L44` and `M132` appear in
MS.COM's help text, but this version rejects them in the harness ("Invalid
keyword"), so the 132x25 and 132x44 mono tables (0B42h, 0BB5h) are
exercised by directed traces built from the disassembled tables instead.

## Mutation

Each mutant is a one-line `sed` change to a copy of `src/` followed by
`run_sim.sh 0` (directed traces only, in alphabetical order, stopping at
the first mismatch). "First failing trace" is the trace that killed it.

| Mutant | Fault | First failing trace |
|---|---|---|
| plane_pair_order | ATI 16-colour pixel takes B[1]/B[0] in swapped positions | `ati16_color` (frame) |
| ninth_column_range | MDA 9th-column copy for A0h-BFh instead of C0h-DFh | `mda_text` (frame) |
| cga_window_mirror | CGA window decodes 32 KB, no 16 KB mirror | `bus_decode` (read of B8000h) |
| emulation_bank | emulation bank select uses RA[1:0] instead of RA[2:1] | `ati16_emulation` (frame) |
| vsync_length | 15-line vsync | `ati16_color` (frame geometry) |
| cursor_board_blink | cursor not gated by the board blink | `cga_text40` (blink-phase frame) |
| palette_set | CGA palette 1/0 colour 2 swapped | `cga320_pal0` (frame) |
| text_blink_enable | 3D8h bit 5 ignored (attribute bit 7 always blinks) | `cga_text80_bgint` (frame) |
| underline_row | MDA underline on row 13 | `mda_text` (frame) |
| text40_doubling | 40-column pixels not doubled | `cga_text40` (frame) |
| plane_swap | Plantronics plane swap (3DDh bit 6) ignored | `pl320x16` (frame after swapped writes) |
| crtc_row_advance | CRTC start address advances by R1+1 per character row | `ati16_color` (frame) |

## Limitations

- **Font.** The ATI character ROM has never been dumped. The IBM 5788005
  MDA/CGA ROM is a stand-in (A1). Glyph shapes may differ from a real card.
- **Status timing in the DOS runs.** The 3DAh/3BAh values that GSDEMO1 and
  MS.COM read come from the harness's virtual clock at the configured
  refresh rate, not from the RTL. The RTL's status bits are checked
  separately against the model (masked reads in `bus_decode` and the
  random traces). GSDEMO1 measures the refresh before it switches mode, in
  the text mode the card is already showing. In emulation, the real card
  converts CGA timing for the mono monitor, which is not modelled (A7).
- **Emulation clock (A5).** At 16.257 MHz with 8-dot characters the
  emulation table gives 20.7 kHz / 50.1 Hz. If the card clocked it at the
  MDA line rate, it would be 18.4 kHz / 44.5 Hz. No source settles this.
  The 132-column crystal (about 22.9 MHz) is likewise inferred.
- **Not modelled:** cross-monitor colour-to-shade and mono-to-RGB
  conversion (A7), interlace (A6), light pen (A10), composite/RF output,
  ISA wait states, the CW16800-B "Plus" and the -SP/game-port variants.
- **Register map provenance.** Bits not exercised by ATI's software (ctl[1],
  unused status bits) are assumptions (A3, A4). No real-card captures were
  available for comparison.
- **Single clock.** `clk_sel` reports the oscillator the board would
  select; the model runs from one `clk`, and a wrapper must supply the
  matching frequency.
