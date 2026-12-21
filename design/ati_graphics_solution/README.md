# ATI Graphics Solution (CW16800-A)

The Graphics Solution was ATI Technologies' first product: an 8-bit PC/XT
ISA display adapter that behaves as an IBM Monochrome Display Adapter
(MDA), a Hercules Graphics Card (HGC), an IBM Color/Graphics Adapter (CGA)
or a Plantronics ColorPlus. It adds ATI's own 640x200 16-colour mode and
132-column text. One custom CMOS gate array, the CW16800-A, holds the video
logic, which drives a Motorola 6845 CRT controller and 64 KB of display
memory. A single DE-9 connector serves a TTL monochrome monitor or an RGB
colour monitor, and the card can show colour software on a mono monitor
("emulation", 640x400 at 50 Hz). DIP switches choose the power-on
personality and the monitor type. ATI's MultiSwitch program (`MS.COM`)
switches between them at run time.

## Why it matters

It was the first product of ATI Technologies, whose graphics business AMD
acquired in 2006. It was an early single-gate-array "all-in-one" PC display
adapter: one custom chip in place of a board of TTL, running MDA, Hercules,
CGA and Plantronics software on either monitor type. ATI's later EGA Wonder
and VGA Wonder kept the same idea of one card emulating every earlier
standard.

## First introduced

**1985\*** (per ATI's own README; not independently dated). The README on
ATI's *Graphics Solution Diskette V1.0* (dated 2 August 1988) refers to "the
introduction of the GRAPHICS SOLUTION in 1985". Secondary histories often
give 1986. The earliest dated ATI file that programs the card is
`GSDEMO1.C`, 14 April 1986. No dated announcement or review from 1985 was
found. The CW16800-A revision is the one this model follows. The later
CW16800-B "Graphics Solution Plus" is not modelled.

Sources (full list with URLs, commits and hashes in the
[specification](spec/spec.md), section 2):

- ATI, *Graphics Solution* user manual (modes, monitor table, DIP switches,
  MultiSwitch keywords).
- ATI, *Graphics Solution Diskette V1.0*: `GSDEMO1.C`/`IOX.ASM` (ATI's
  16-colour programming example) and `MS.COM` MultiSwitch, whose port
  writes and 11 CRTC tables were recovered by scoped disassembly after no
  published register map was found (spec section 9).
- Motorola MC6845 data sheet; Ralf Brown's PORTS.LST; John Elliott's
  Plantronics notes; 86Box `vid_cga_colorplus.c` (behaviour cross-check
  only); The Retro Web card 2320 (board photos, chip list).

## What is modeled

The card's digital function as a synthesizable SystemVerilog design with
one clock domain:

| File | Function |
|---|---|
| [`src/ati_graphics_solution.sv`](src/ati_graphics_solution.sv) | card top: ISA I/O and memory decode for both personalities, MDA/HGC/CGA/Plantronics/ATI registers, fetch sequencer, status ports, registered outputs |
| [`src/ati_gs_crtc.sv`](src/ati_gs_crtc.sv) | MC6845-compatible CRT controller |
| [`src/ati_gs_pixel.sv`](src/ati_gs_pixel.sv) | pixel generator for all nine display modes |
| [`src/ati_gs_vram.sv`](src/ati_gs_vram.sv), [`src/ati_gs_font_rom.sv`](src/ati_gs_font_rom.sv) | 64 KB display memory, 8 KB character ROM |
| [`src/ati_gs_defs.svh`](src/ati_gs_defs.svh) | mode codes, control-register bits, CGA palette |

Modes: MDA 80x25 text, Hercules 720x348, CGA 40/80-column text, 320x200x4,
640x200x2, Plantronics 320x200x16 and 640x200x4, ATI 640x200x16 (colour
and 640x400 emulation), 132x25 colour and 132x25/132x44 mono text.

Not modelled: the ATI font ROM (never dumped, so the IBM 5788005 font is a
stand-in), cross-monitor colour-to-shade conversion, interlace, light pen,
composite/RF output, ISA wait states and the analogue outputs. Each gap is a
numbered assumption (A1-A10) in the spec.

```sh
sh design/ati_graphics_solution/scripts/run_all.sh    # in the ai-hw-engineer container
```

The font ROM and ATI's diskette are copyrighted: `scripts/get_inputs.py`
downloads them into the ignored `work/inputs/` and checks their SHA-256.
They are never committed.

- [Specification, register map and assumption ledger](spec/spec.md)
- [Implementation plan](plans/implementation_plan.md)
- [Test plan](plans/testplan.md)
- [Formal plan](plans/formal_plan.md)
- [Verification report](report/final_report.md)

Issue: https://github.com/hevangel/ai_hw_engineer/issues/516
