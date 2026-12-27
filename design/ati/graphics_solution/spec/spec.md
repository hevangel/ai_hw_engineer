# Specification: ATI Graphics Solution (CW16800-A, CW16800-B, 18700 GS-SC) display adapter

## 1. Overview

The ATI Graphics Solution is ATI Technologies' first product: an 8-bit
PC/XT-bus display adapter that combines the functions of the IBM Monochrome
Display Adapter (MDA), the Hercules Graphics Card (HGC), the IBM
Color/Graphics Adapter (CGA) and the Plantronics ColorPlus on one board. ATI
added its own 640x200 16-colour mode and 132-column text modes. One
custom CMOS gate array holds the video logic. It drives an
MC6845-compatible CRT controller and 64 KB of display memory.

This model implements the card's digital function as one synchronous
SystemVerilog design (`src/ati_graphics_solution.sv`): ISA I/O and memory
decode, the register file, a 6845-compatible CRTC, 64 KB of dual-ported
display memory, the character generator and the pixel pipeline for every
mode the sources document. Analogue outputs (composite video, the RF and
light-pen connectors) are outside the model.

Issue: <https://github.com/hevangel/ai_hw_engineer/issues/516> (family
<https://github.com/hevangel/ai_hw_engineer/issues/591>).

### 1.1 Variants

One RTL module covers the three chip generations of the Graphics Solution
line. The parameter `VARIANT` selects one:

| `VARIANT` | Card | Chip | Date | Model difference |
|---|---|---|---|---|
| 0 | Graphics Solution (Rev 3, "Hercules card") | CW16800-A gate array + MC6845 | 1985-86 | 3DDh bits 6:4 (Plantronics modes and plane swap) not implemented (A9) |
| 1 | Graphics Solution Plus (and -SP, SR) | CW16800-B gate array + MC6845 | 1987 | Plantronics ColorPlus modes (V1) |
| 2 | Graphics Solution Single Chip (GS-SC, "Small Wonder") | ATI 18700, CRTC on chip | 1988 | Same register function as the Plus ("single-chip version of the Graphics Solution plus", V1); integration only (A11) |

Dates are the card dates in V1/V2; the CW16800-A introduction year is
discussed in the README. The -SP serial/parallel ports, the SR static-RAM
board, composite output and the GS-SC game-port option are board features
outside the model.

## 2. Sources

Primary (ATI):

| Ref | Document | Use |
|---|---|---|
| S1 | ATI, *Graphics Solution* user manual (scan, 17 pp., [DOS Days](https://dosdays.co.uk/media/ati/Small%20Wonder/ATI%20Graphics%20Solution%20-%20user%20manual.pdf), same file at [minuszerodegrees](https://www.minuszerodegrees.net/manuals/ATI/ATI%20-%20Graphics%20Solution%20-%20User%20manual.pdf)) | Modes, monitor table, DIP switches, MultiSwitch keywords |
| S2 | ATI *Graphics Solution Diskette V1.0* ([minuszerodegrees zip](https://www.minuszerodegrees.net/manuals/ATI/ATI%20-%20Graphics%20Solution%20-%20Diskette%20version%201.00.zip)) | Software; files dated 1980-1988 |
| S2a | `GSDEMO1.C` / `IOX.ASM` (14 Apr 1986) on S2 | ATI's programmer example for the 640x200 16-colour mode: ports, values, CRTC tables, pixel layout |
| S2b | `MS.COM` MultiSwitch (10 Dec 1987) on S2 | Mode-switch port writes and 11 CRTC tables, recovered by disassembly (section 9) |
| S2c | `README` (2 Aug 1988) on S2 | Feature list; "introduction of the GRAPHICS SOLUTION in 1985" |

Third-party:

| Ref | Document | Use |
|---|---|---|
| T1 | Motorola MC6845 CRTC data sheet ([The Retro Web copy](https://theretroweb.com/chip/documentation/motorola-mc6845-6a2f13da09320606684404.pdf)) | CRTC registers and counters |
| T2 | Ralf Brown, PORTS.LST ([bochs mirror](https://bochs.sourceforge.io/techspec/PORTS.LST)), entries 03B8, 03BF, 03D8, 03D9, 03DA | Standard MDA/HGC/CGA bits |
| T3 | John Elliott, *Plantronics ColorPlus: Notes*, 28 Mar 2015 (<https://www.seasip.info/VintagePC/plantronics.html>) | 03DDh bits 4-6 |
| T4 | 86Box `src/video/vid_cga_colorplus.c` at commit `7c84f3e9690f17aaa84ef790f7db2b57d23eaaee` | Plantronics plane addressing, palette, swap and 16 KB mirror |
| T5 | The Retro Web card 2320 (<https://theretroweb.com/expansioncards/s/ati-graphics-solution-rev-2-and-rev-3>) | Board chips: CW16800-A, Motorola 6845, 64 KB, DE-9, light-pen header |
| T6 | 86Box ROM set `video/mda/mda.rom` at commit `c49ac7e96ee6737946e2e501308248f9564e734a` | IBM 5788005 MDA/CGA character ROM used as the font stand-in (A1) |

Variant sources (secondary; no ATI document distinguishes the chips at
register level):

| Ref | Document | Use |
|---|---|---|
| V1 | Wikipedia, *ATI Wonder* (<https://en.wikipedia.org/wiki/ATI_Wonder>), revision of 2 July 2026 | Card/chip pairing (Rev 3 CW16800-A 1986, Plus CW16800-B 1987, Small Wonder/GS-SC 18700 1988 "single-chip version of the Graphics Solution plus"), Plantronics credited to the Plus |
| V2 | Vogons Wiki, *ATI* (<https://www.vogonswiki.com/index.php/ATI>) | Card part numbers, FCC dates, chip per card (SR listed with CW16800-C) |
| V3 | The Retro Web, *ATI Small Wonder Graphics Solution ver.1* (<https://theretroweb.com/expansioncards/s/ati-small-wonder-graphics-solution>) | 18700 chip, 64 KB, 640x200 maximum, composite RCA |
| S2c | ATI README (1988), section XI | Current Graphics Solution line: MDA, Hercules, CGA, Plantronics, 132 columns, 640x200x16 |

Where sources disagree (introduction year 1985 vs 1986, DRAM vs SRAM, the
SR's chip) see the README.

## 3. Interfaces

### 3.1 Port list (`ati_graphics_solution`)

| Port | Dir | Width | Description |
|---|---|---|---|
| `clk` | in | 1 | Dot clock (see 6.1); all logic is synchronous to it |
| `rst_n` | in | 1 | Active-low synchronous reset (ISA RESET DRV, inverted) |
| `VARIANT` | param | - | 0 CW16800-A, 1 CW16800-B, 2 18700 GS-SC (1.1) |
| `FONT_FILE` | param | - | Character ROM image for `$readmemh` (A1) |
| `sw_mono_default` | in | 1 | DIP SW1 ON: power up in monochrome/graphics mode (S1 p.3) |
| `sw_mono_monitor` | in | 1 | DIP SW2/SW3 select a TTL monochrome monitor (S1 p.3) |
| `io_wr`, `io_rd` | in | 1 | One-cycle I/O strobes (IOW#/IOR# sampled, AEN qualified) |
| `aen` | in | 1 | ISA AEN; decode suppressed when high |
| `io_addr` | in | 10 | SA[9:0] |
| `mem_wr`, `mem_rd` | in | 1 | One-cycle memory strobes (MEMW#/MEMR#) |
| `mem_addr` | in | 20 | SA[19:0] |
| `bus_din` | in | 8 | SD[7:0] on writes |
| `bus_dout` | out | 8 | SD[7:0] on reads |
| `bus_dout_en` | out | 1 | Card drives SD on this read (decoded) |
| `rgbi` | out | 4 | DE-9 pins 3/4/5/6: `{I,R,G,B}` |
| `mono_video` | out | 1 | DE-9 pin 7 (monochrome video) |
| `hsync`, `vsync` | out | 1 | DE-9 pins 8/9, active high (CRTC polarity) |
| `display_en` | out | 1 | Active display area, aligned with the pixel outputs |
| `clk_sel` | out | 2 | Requested dot-clock source for the board oscillator mux (6.1) |

The ISA interface is modelled at transaction level: a strobe is valid for one
`clk` cycle with address and data stable. Read data are registered: the
card drives `bus_dout` with `bus_dout_en` high in the cycle after the read
strobe (an ISA read cycle lasts several dot clocks, so a real card has this
time). ISA wait-state generation (I/O CH RDY) is not modelled.

Source files: `ati_graphics_solution.sv` (top: decode, registers, fetch,
outputs), `ati_gs_crtc.sv`, `ati_gs_pixel.sv` (combinational pixel
generator), `ati_gs_vram.sv`, `ati_gs_font_rom.sv` and `ati_gs_defs.svh`
(mode codes, control-register bit numbers and the CGA palette function,
included in module bodies).

## 4. Functional description

### 4.1 Address mapping (the two "personalities")

The card answers either as a monochrome adapter or as a colour adapter,
never both. Bit 6 of the ATI control register (5.3) selects monochrome
mapping, otherwise colour mapping. This matches S1 Appendix A: the card
coexists with a CGA when monochrome and with an MDA/HGC when colour.

| Mapping | I/O decoded | Memory decoded |
|---|---|---|
| Monochrome | 3B0h-3B8h, 3BAh, 3BFh | B0000h-B7FFFh; B8000h-BFFFFh when 3BFh bit 1 |
| Colour | 3D0h-3DAh, 3DDh, 3DFh | B8000h-BFFFFh; B0000h-B7FFFh when 3DDh bit 7 |

Display memory is 64 KB (`vram[0000h-FFFFh]`). CPU windows:

| CPU address | Condition | VRAM offset |
|---|---|---|
| B0000h-B7FFFh | mono | `a[14:0]` |
| B8000h-BFFFFh | mono, 3BFh[1] | `8000h | a[14:0]` |
| B0000h-B7FFFh | colour, 3DDh[7] | `a[14:0]` (ATI plane 0) |
| B8000h-BFFFFh | colour, 3DDh[7] | `8000h | a[14:0]` (ATI plane 1) |
| B8000h-BFFFFh | colour, Plantronics graphics | `8000h | (a[14:0] ^ (3DDh[6] ? 4000h : 0))` |
| B8000h-BFFFFh | colour, otherwise | `8000h | a[13:0]` (16 KB mirrored twice, as CGA) |

"Plantronics graphics" means 3DDh[5:4] != 0 and 3D8h[1] = 1 (T4).
Hercules page 1 and the CGA buffer share 8000h-BFFFh, as on a real HGC.

### 4.2 Display modes

| Mode | Selected by | Char width | Fetch per char | Pixels |
|---|---|---|---|---|
| MDA text 80 | mono, 3B8[1]=0, ctl[3]=0 | 9 dots | char, attr @ `2*MA` | 9x14 cell, 9th column copies column 8 for C0h-DFh |
| 132-column mono | mono, ctl[3]=1 | 8 dots | char, attr @ `2*MA` | 8-wide cell |
| HGC graphics | mono, 3B8[1]=1 (3BFh[0] required to set it) | 16 dots | word @ `page*8000h + RA[1:0]*2000h + (2*MA & 1FFFh)` | 1 bpp |
| CGA text 80 / 132 | colour, 3D8[1]=0, 3D8[0]=1 or ctl[4]=1 | 8 dots | char, attr @ `8000h + (2*MA & 3FFFh)` | 8x8 cell |
| CGA text 40 | colour, 3D8[1]=0, 3D8[0]=0, ctl[4]=0 | 16 dots | as above | 8x8 cell, each dot doubled |
| CGA 320x200x4 | colour, 3D8[1]=1, 3D8[4]=0 | 16 dots | word @ `8000h + RA[0]*2000h + (2*MA & 1FFFh)` | 2 bpp, doubled |
| CGA 640x200x2 | colour, 3D8[1]=1, 3D8[4]=1 | 16 dots | as above | 1 bpp |
| Plantronics 320x200x16 | colour, 3D8[1]=1, 3DDh[4]=1 | 16 dots | words at plane A `8000h+o`, plane B `C000h+o` | 2+2 bpp, doubled |
| Plantronics 640x200x4 | colour, 3D8[1]=1, 3DDh[5:4]=10b | 16 dots | as above | 1+1 bpp |
| ATI 640x200x16 | colour, 3D8[1]=1, 3DDh[7]=1 | 8 dots | words at plane 0 `0000h+q`, plane 1 `8000h+q` | 2+2 bpp |

Here `o = RA[0]*2000h + (2*MA & 1FFFh)` and
`q = bank*2000h + (2*MA & 1FFFh)`, where `bank = RA[1:0]` on a colour monitor
and `RA[2:1]` in emulation (ctl[5]=1). The 640x200x16 layout comes from
S2a `Mem_loc()`: offset `(y>>2)*160 + (y&3)*2000h`, bytes holding four
2-bit pixels, most significant pair first.

Mode precedence on the colour side is ATI 640x200x16, then Plantronics
320x200x16, then Plantronics 640x200x4, then CGA graphics, then text.

#### Pixel colour

* **ATI 640x200x16**: the plane 0 pair is `{R,G}` and the plane 1 pair is
  `{B,I}` (S2a: `RED=08h GREEN=04h BLUE=02h HI_INTENSITY=01h`, plane 0
  receives colour bits 3:2, plane 1 bits 1:0). Output `rgbi = {I,R,G,B}`.
* **Plantronics 320x200x16**: the same pairing per pixel (T4 `cols16`), in
  plane A then plane B. Plane B's pair is `{B,I}`.
* **Plantronics 640x200x4**: `idx = {B_bit, A_bit}` into the CGA palette
  (T4): `idx 0 = 3D9[3:0]`. Colours 1-3 are `{2,4,6}`, `{3,5,7}` when 3D9[5]
  is set, or `{3,4,7}` when 3D8[2] is set. 3D9[4] adds intensity.
* **CGA**: as T2. 320x200 uses the palette above. 640x200 uses foreground
  3D9[3:0] on black. Text uses `fg = attr[3:0]` and
  `bg = 3D8[5] ? {0,attr[6:4]} : attr[7:4]`, with blink (3D8[5] and
  attr[7]) blanking the foreground.
* **Border**: on the colour side, outside the display area `rgbi = 3D9[3:0]`
  in text and 320x200 modes and black otherwise (T2: border colour only in
  those modes).
* **MDA text**: IBM MDA rules. Attributes 00h/08h/80h/88h are blank. `x70h`
  is reverse video. `xx1h` (bits 2:0 = 001, bits 6:4 = 000) underlines
  scan line 12. Bit 3 is intensity. Bit 7 blinks when 3B8[5] is set.
* **Monochrome output**: `mono_video` is on for any lit pixel and
  `rgbi[3]` (pin 6, shared intensity) carries intensity. A lit mono pixel
  also drives `rgbi = {I,1,1,1}` so that one frame dump serves both pins.

Blink: a field counter advances on each CRTC vertical-sync start. Characters
blink with `field[4]` (1/32 field rate). The cursor blinks with `field[3]`.

### 4.3 CRTC

A synchronous MC6845-compatible CRTC (T1), clocked by the character-clock
enable. It has registers R0-R17, horizontal and vertical counters, 14-bit
refresh address MA and 5-bit row address RA. R3[3:0] sets the hsync width,
where 0 means 16. The vsync width is fixed at 16 lines. The vertical total
adjust is R5. R10[6:5] gives the cursor mode: 00 steady, 01 off, 10 blinks
at 1/16 field rate, 11 at 1/32. R14/R15 read back. R16/R17 (light pen) read
as 00h. Other registers read as 00h. Interlace (R8) is stored but not
implemented (A6).

### 4.4 Pipeline

The CRTC advances at the end of each character period. During the next
period (at least 8 dots) the fetch unit reads up to four VRAM bytes and one
font byte. At the end of that period the shifter loads them, and they are
displayed over the following period. Sync, display-enable and cursor are
delayed the same one character so that all outputs are aligned.

## 5. Register map

### 5.1 Monochrome mapping

| Port | Access | Function |
|---|---|---|
| 3B0h/3B2h/3B4h/3B6h | W | CRTC index |
| 3B1h/3B3h/3B5h/3B7h | R/W | CRTC data |
| 3B8h | W | Mode: bit 1 graphics (only if 3BFh[0]), bit 3 video enable, bit 5 blink, bit 7 page 1 (only if 3BFh[1]) (T2) |
| 3BAh | R | Status: bit 0 hsync, bit 3 current video dot, bit 7 = NOT vsync; bits 6:4 = 000 (Hercules HGC id) |
| 3BAh | W | ATI control register (5.3), from S2b |
| 3BFh | W | Hercules configuration: bit 0 allow graphics, bit 1 enable upper 32 KB (T2) |

### 5.2 Colour mapping

| Port | Access | Function |
|---|---|---|
| 3D0h/3D2h/3D4h/3D6h | W | CRTC index |
| 3D1h/3D3h/3D5h/3D7h | R/W | CRTC data |
| 3D8h | W | CGA mode (T2) |
| 3D9h | W | CGA colour select (T2) |
| 3DAh | R | Status: bit 0 = NOT display enable, bit 3 vsync, bit 2 = 1 (light pen switch off), bit 1 = 0, bits 7:4 = 1111b |
| 3DDh | W | Extended mode: bit 4 Plantronics 320x200x16, bit 5 Plantronics 640x200x4, bit 6 swap planes (T3/T4); bit 7 ATI 640x200x16 (S2a) |
| 3DFh | W | ATI control register (5.3) (S2a, S2b) |

Undecoded reads do not drive the bus (`bus_dout_en = 0`). Write-only
registers read as undriven.

### 5.3 ATI control register (written at 3DFh in colour mapping, 3BAh in monochrome mapping)

| Bit | Meaning | Evidence |
|---|---|---|
| 7 | Colour (CGA) mapping requested | S2b: every colour path writes 80h/A0h/90h; switch-to-colour writes 3BAh=80h |
| 6 | Monochrome (MDA/HGC) mapping | S2b: switch-to-mono writes 3DFh=40h; mono text writes 3BAh=40h/44h/48h |
| 5 | Colour modes on a TTL monochrome monitor ("emulation") | S2a: emulation path 3DFh=A2h/A0h; S2b: colour + mono-monitor path writes A0h |
| 4 | 132-column timing, colour side | S2b C132 path writes 3DFh=90h with the 132x25 colour table |
| 3 | 132-column timing, monochrome side | S2b L25/L44 paths write 3BAh=48h with 132-character tables |
| 2 | Monochrome modes on an RGB colour monitor | S2b resident reset handler: mono + RGB monitor writes 3BAh=44h, mono + TTL writes 40h |
| 1 | CRTC timing unlock while programming emulation timing (A3) | S2a/S2b write A2h, load the CRTC, then write A0h |
| 0 | Unused | never written as 1 by S2 software |

Reset value: `sw_mono_default ? 40h : (sw_mono_monitor ? A0h : 80h)` (A2).
Mapping is monochrome when bit 6 is set, colour otherwise.

## 6. Timing

### 6.1 Clocks

The CRTC tables in S2b imply three dot clocks (assuming 8- or 9-dot
characters):

| Use | Table (R0) | Implied clock |
|---|---|---|
| CGA modes, ATI 16-colour on RGB | 71h/70h/38h | 14.318 MHz (ISA OSC), 15.7 kHz line |
| MDA/HGC, emulation | 61h (9-dot) / 35h-36h (16-dot) | 16.257 MHz, 18.4 kHz line |
| 132 columns | B5h colour, 9Ah mono (8-dot) | about 22.9 MHz (A5) |
| ATI 640x400 emulation | 61h (8-dot) | 16.257 MHz assumed (A5) |

`clk_sel` reports the clock the current mode needs: 0 = 14.318 MHz (colour
mapping, no emulation, no 132), 1 = 16.257 MHz (monochrome mapping or
emulation), 2 = 132-column clock (ctl[3] on the mono side or ctl[4] on the
colour side). The model has one `clk` input. A board or FPGA wrapper
supplies the selected frequency, so all logic stays in one clock domain.

### 6.2 Reset

Reset clears the CRTC registers, the mode registers (3B8h, 3BFh, 3D8h, 3D9h,
3DDh = 00h) and the counters, and loads the ATI control register from the
switches. Display memory is not cleared.

## 7. Assumptions and unknowns (ledger)

Each item is also marked `ASSUMPTION:` in the RTL.

* **A1 Font ROM.** The ATI character ROM has never been dumped (DOS Days
  lists versions N1.00 and v1.03 as missing). The model loads the IBM
  5788005 MDA/CGA ROM (T6) instead: MDA 9x14 at 0000h (rows 0-7) and 0800h
  (rows 8-13), CGA 8x8 "thick" at 1800h. Mono text uses the MDA font. Colour
  text and 132x44 mono text (R9 < 8) use the CGA font.
* **A2 Reset value** of the ATI control register comes from the DIP-switch
  description (S1 p.3) and the bit meanings in 5.3.
* **A3 ctl[1]** is stored. No timing lock is modelled: CRTC writes always
  take effect.
* **A4 Status bit layouts** for 3BAh/3DAh follow IBM/Hercules (T2). ATI's
  exact unused-bit values are unknown. The 3DAh vertical-retrace bit is the
  CRTC's 16-line vsync. ATI's GSDEMO1 times that bit to tell colour (60 Hz)
  from emulation (50 Hz), which fixes its period, not its width.
* **A5 Clocks.** The 132-column clock (about 22.9 MHz) is inferred from
  the tables. The exact crystal is unknown, and the model only reports
  `clk_sel = 2`. The emulation 640x400 table (S2a and 0D14h: R0=61h,
  414 lines) gives 20.7 kHz / 50.1 Hz at 16.257 MHz with 8-dot characters,
  or 18.4 kHz / 44.5 Hz if the card clocked it at the MDA line rate. The
  model uses 16.257 MHz with 8-dot characters (640 pixels per line), which
  matches the 50 Hz that S2a expects in emulation. Which one the board
  produces is unconfirmed.
* **A6 Interlace** (R8) is not implemented. No S2 table sets it.
* **A7 Cross-monitor conversion.** ctl[5] (colour on mono) and ctl[2] (mono
  on RGB) change only `clk_sel` and, for the 640x200x16 mode, the bank
  selection (`RA[2:1]`). The card's conversion of CGA timing and colours to
  mono shades (S1: "text converted to 9x14 character, colors converted into
  shades"), and of mono to interlaced RGB, is undocumented and not modelled.
* **A8 3DAh write.** The MS.COM INT 10h hook writes 00h to 3DAh on entry.
  Its purpose is unknown, and the write is ignored.
* **A9 Plantronics by variant.** V1 credits Plantronics ColorPlus
  compatibility to the Plus (CW16800-B) and lists only MDA/Hercules/CGA/132
  columns for the CW16800-A card. S2 (1987-88), which describes the Plus-era
  line, advertises Plantronics and S2b programs 3DDh=10h/20h. The model
  therefore implements 3DDh bits 6:4 on VARIANT 1 and 2 and drops them on
  VARIANT 0, keeping bit 7 (ATI 640x200x16, programmed by the 1986 S2a).
  No source shows the CW16800-A ignoring the bits, so this is inferred
  from absence.
* **A10 Light pen** registers and the light-pen header are not modelled.
* **A11 18700 integration.** The GS-SC moves the 6845 into the 18700. The
  model's CRTC is already internal, and the 18700's register behaviour is
  assumed equal to the 6845's (only R14/R15 readable). Any differences in
  the integrated CRTC are undocumented.

## 8. Unsupported

Composite/RF output, light pen, interlace, CGA "snow" (the card advertises
flicker-free operation and the model has none), ISA wait states, the
Graphics Solution/g game port, the -SP serial/parallel ports, and the
cross-monitor conversions of A7.

## 9. Disassembly record for S2b (MS.COM)

All values below are read directly from MS.COM (SHA-256 in
`scripts/get_inputs.py`). Helper routines at 0785h, 078Ch, 0793h, 079Ah, 07A1h
and 07A8h write AL to 3D8h, 3DDh, 3DFh, 3B8h, 3BAh and 3BFh. 073Ch loads a
17-byte table at `[SI]` into the CRTC: R0-R15, then the mode byte. It writes
the mode byte with bit 3 clear before the registers and with bit 3 set
after them.

| Table | R0-R15 | Mode | Use (port writes around it) |
|---|---|---|---|
| 0914h | B5 84 97 0A 1F 06 19 1C 02 07 06 07 00 00 00 00 | 2Dh | 132x25 colour: 3DFh=90h, 3DDh=00h |
| 09E8h | 70 50 58 0A 40 06 32 38 02 03 06 07 00 00 00 00 | 0Ah | ATI 640x200x16 colour: 3DDh=80h |
| 0A59h | 61 50 52 0F 19 06 19 19 02 0D 0B 0C 00 00 00 00 | 29h | MDA text, TTL monitor: 3BAh=40h, 3BFh=00h |
| 0ACFh | same as 0A59h | 29h | MDA text, RGB monitor: 3BAh=44h |
| 0B42h | 9A 84 88 0F 19 06 19 19 02 0D 06 07 00 00 00 00 | 29h | 132x25 mono: 3BAh=48h |
| 0BB5h | 9A 84 88 0F 2D 02 2C 2C 02 07 06 07 00 00 00 00 | 29h | 132x44 mono: 3BAh=48h |
| 0C0Dh | 36 2D 2F 07 5B 00 57 57 02 03 00 00 00 00 00 00 | 0Ah | Hercules page 0: 3BFh=03h |
| 0C6Ah | same as 0C0Dh | 8Ah | Hercules page 1: 3BFh=03h |
| 0D14h | 61 50 52 08 32 06 32 32 02 07 06 07 00 00 00 00 | 0Ah | ATI 640x200x16 emulation: 3DDh=80h, 3DFh=A2h, then A0h |
| 0D70h | 38 28 2D 0A 1F 06 19 1C 02 07 06 07 00 00 00 00 | 2Ch | CGA 40x25 |
| 0DDAh | 71 50 5A 0A 1F 06 19 1C 02 07 06 07 00 00 00 00 | 2Dh | CGA 80x25: 3DDh=00h |

The Plantronics paths set 3D8h=02h and 3DDh=10h (320x200x16) or 20h
(640x200x4), call INT 10h AX=0004h/0006h, and then rewrite 3DDh, because the
BIOS mode set does not know about 3DDh.
