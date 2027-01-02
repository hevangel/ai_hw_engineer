# Specification: ATI VGA Wonder

Status: **18800 implemented in RTL. Many register meanings come from secondary sources, and nothing has been compared with a real card (sections 6 and 7).**

## 1. Identification

| Item | Finding | Source |
| --- | --- | --- |
| Gate array | ATI 18800 (18800-1 is used by later cards) | DOS Days; vgadoc |
| Other parts | ATI 18830, Inmos G171 RAMDAC, KM93C46 EEPROM, 41464 DRAM | DOS Days |
| Memory | 256 KB or 512 KB | Manual; DOS Days |
| Connectors | 15-pin analog and 9-pin TTL | DOS Days; manual |
| BIOS | V3-1.02, 32 KB, built 1988/11/11; `761295520` at 31h, `31` at 40h, register base 1CEh at 10h | ROM |

The 28800 (VGAWonder+) named in issue #518 is a later chip and is out of scope here.

Conflicts in the sources:

- **Bus width.** DOS Days calls this an 8-bit card; the manual says it configures itself for 8 or 16 bits.
- **Bus mouse.** The manual lists a Microsoft bus mouse interface as included (optional in the feature list); DOS Days says the first version had none. The RTL includes it, behind the `mouse_en_i` strap (section 5.5).

## 2. Modes (manual Appendix B)

VGA modes 0-7, 0Dh-13h. ATI modes: 23h/27h 132x25, 33h/37h 132x44, 54h 800x600x16, 61h 640x400x256, 62h 640x480x256, 63h 800x600x256, 65h 1024x768x16, 67h 1024x768x4. 61h-63h and 65h need 512 KB. 54h and 63h need a multisync monitor; 65h and 67h need multisync or 8514 and are interlaced.

Memory (manual Appendix B): 54h is 16-colour planar, 256 KB, as VGA. 61h-63h are 256-colour, one byte per pixel as mode 13h, in 64 KB pages at A0000h (4, 5 and 8 pages). 65h is two 4-bit pixels per byte, 8 pages. 67h is planar, 2 bits per pixel. The page is selected in register B2h under plane mask E1h, so the page number is bits 4-1.

## 3. ATI registers

Index 1CEh, data 1CFh. The manual documents only BBh (bits 3-0 monitor type, bit 5 = 512 KB). The rest comes from the ROM's writes, with meanings from vgadoc's 188xx column and 86Box. Values are the last write per mode (`scripts/trace_rom.py`).

| Index | Meaning (secondary) | What the ROM does |
| --- | --- | --- |
| B0h | 256-colour enable, display start bits 16-17 | 26h, 30h, 38h in 61h, 62h, 63h; 30h in 65h |
| B1h | EGA compatibility, scan doubling | 33h text and EGA-type modes, 2Bh in 200-line modes, 01h packed modes, 41h in 65h/67h |
| B2h | bits 4-1 page (manual); bit 0 interlace, bit 6 clock select (secondary) | 01h in 65h/67h (interlace per vgadoc); 40h in 63h |
| B3h | EEPROM CS/SK/DI | serial reads |
| B4h | emulation control, CRTC write protect | 88h in VGA modes, 00h in packed modes |
| B6h | high resolution control | 39h in 65h, 29h in 67h (bit 4 or 3, horizontal doubling) |
| B7h | bit 3 = EEPROM data out | polled |
| B8h | write protect, clock divide | varies with mode |
| B5h, B9h, BAh, BDh, BEh | see vgadoc | written, not analysed |
| BBh | monitor and memory status | low nibble follows EEPROM word 8 bits 15-12; bit 5 follows memory size |

The ROM's handling of 1CEh matches the EGA Wonder 800+ style (spec 5.2 of [ega_wonder](../../ega_wonder/spec/spec.md)), not the 1987 card's 2C8h.

## 4. Configuration EEPROM

93C46 (64 x 16). The BIOS reads words 02h, 04h and 08h at init. Found by search on the ROM, not documented:

| Word | Effect |
| --- | --- |
| 04h high byte | power-up personality; see the sweep below |
| 08h bits 15-12 | monitor type: 0 = from detection (BBh 3 = PS/2 colour here), 5 = multisync, 9 = NEC 2A, Dh = multisync XL |

Sweep of all 256 values of the word 04h high byte (other words 0), setting mode 3 and then 12h:

| High byte | Mode 3 text | Then mode 12h |
| --- | --- | --- |
| 16h, 1Ah, 1Ch, 1Dh, 1Eh and most values from 50h up (182 values) | VGA 720x400 (9x16) | accepted |
| 20h-2Fh | 640x400 (8x16) | refused |
| 06h-08h | 640x400 (8x8 double-scanned, CGA style) | accepted |
| 04h, 05h, 09h, 0Ch, 0Dh and others (33 values) | 350 lines (8x14, EGA) | accepted |
| 10h-12h, 17h, 18h | 200 lines (CGA) | accepted |
| 00h-02h, 0Ah, 0Bh, 14h, 15h, 1Bh, 03h | mode 7 | accepted |
| 40h-4Fh and related | mode 7 | refused |

The checks use 04h = 1600h (VGA). The bit fields inside the byte are not decoded; the manual's VSETUP names the choices but not the storage.

## 5. RTL

### 5.1 Structure

| File | Content |
| --- | --- |
| `src/ati_vga_wonder.sv` | card top; snoops the CRTC, CGA and Hercules registers the other blocks need |
| `src/ati18800_regs.sv` | 1CEh/1CFh, indices A0h-BFh, 93C46 pins, memory strap |
| `src/ati_vga_scan.sv` | display address and pixel unpacking for ATI and emulation graphics |
| `src/ati_vga_plane_ram.sv` | one 128 KB map (four give 512 KB) |
| `src/ati_vga_mouse.sv` | bus mouse |
| `src/ati_vga_rom.sv` | 32 KB ATI BIOS |

The VGA register set, CRTC, sequencer, attribute controller and DAC are [design/ibm_vga](../../../ibm_vga/README.md), assumed register compatible (the manual claims "100%"). The card builds it with `ATI_VGA_EXT`, which adds the banked window, 17-bit map addresses, interlace, 16-dot characters, the B4h write protects, an external dot clock and the scan unit's hooks. Without the define the core preprocesses to the same text as before. `scripts/check_core_compat.sh` runs the core's directed and random lockstep tests with the define set and the new inputs at 0.

A 256 KB card (`mem_512k_i` = 0) wraps each map at 64 KB.

### 5.2 Scan modes

| Mode | Selected by | Format | Pixel path |
| --- | --- | --- | --- |
| 61h-63h | B0h 256-colour bits, B6h bit 4 = 0 | packed 8 bpp | attribute palette per nibble, then DAC |
| 65h | same, B6h bit 4 = 1 | packed 4 bpp, high nibble first | attribute palette |
| 67h | B6h bit 3 | 2 bpp, 16 pixels per byte position, maps 2/3 first | attribute palette |
| CGA | B4h bit 0, 3D8h bit 1 | 640x200 or 320x200, doubled to 400 lines | attribute palette |
| Hercules | B4h bit 1, 3B8h bit 1, 3BFh bit 0 | 720x348, pages selected by 3B8h bit 7 | attribute palette |

Other modes use the VGA core's own display path. In packed modes the processor sees one 64 KB page of B2h bits 3-1 at A0000h.

### 5.3 Clock selection

The clock generator is outside the card. `clk_sel_o` = {BEh bit 4, B2h bit 6, Misc Output bits 3-2}, `clk_div_o` = B8h bits 7-6 (divide by 1 to 4), and the generator returns `dot_ce_i`. Frequencies are vgadoc's 18800 table; the values the checked modes select are:

| Select (low three bits) | MHz |
| --- | --- |
| 0, 5 | 50.175 |
| 1 | 56.644 |
| 3, 4 | 44.900 |
| 7 | 36.000 |

With these, the ROM's CRTC values give 36 MHz / 56.4 Hz for 800x600 (VESA 56 Hz) and 44.9 MHz / 35.52 kHz for 1024x768 interlaced (IBM 8514), which supports the table. 640x480 runs from 50.175/2 = 25.09 MHz, 0.3% below IBM's 25.175.

In the 600-line modes CRTC 17h bit 2 doubles the vertical timing and the card displays 602 lines (86Box does the same). Interlace (B2h bit 0) alternates fields and reports them on `field_o`; no half-line sync offset is generated.

### 5.4 CGA and Hercules

B4h bit 0 or bit 1 turns emulation on. The VGA CRTC timing registers are then write protected, so software can program a 6845 as it would on the original card without disturbing the VGA timing. Hercules programs read vertical sync in 3BAh bit 7.

### 5.5 Bus mouse

Ports 23Ch-23Fh (238h-23Bh with `mouse_sec_i`): quadrature inputs, X/Y counters read as nibbles with a hold bit, buttons, IRQ strap, interrupt enable and a 30 Hz interrupt.

## 6. Gaps

1. No primary 18800 datasheet has been found.
2. **Not modelled:** the 16-bit bus path (the RTL is an 8-bit slot), the clock generator, the TTL connector's output and the half-line sync offset.
3. ATI's DOS utilities run on the RTL (`scripts/check_dos.py`: VINSTALL 132-column modes, L43, CLR, VVESA modes 100h, 101h, 103h) on a minimal DOS stub, not under DOS. No ATI display driver and no Windows software has been run.
4. No independent full-card model exists. ATI behaviour is checked against images and values derived from the assumptions below.
5. EEPROM bit fields are not decoded (section 4). The effect of word 02h was not isolated.
6. Monitor detection is modelled only as the DAC sense comparator.
7. CGA and Hercules behaviour and the mouse registers are not confirmed by the manual or the ROM. CGA text modes are not checked.
8. The horizontal and vertical rates are computed from the clock outputs and CRTC values; sync periods are not measured.

## 7. Assumption ledger

| # | Assumption | Basis |
| --- | --- | --- |
| A1 | EEPROM pins: B3h bit 3 CS, bit 1 SK, bit 0 DI; B7h bit 3 DO | 86Box; the ROM's configuration reads respond to it |
| A2 | 3C2h bit 4 reads 1 when DAC entry 0 outputs are below the IBM VGA sense threshold | design/ibm_vga V21 |
| A3 | B6h bit 4 or 3 doubles the horizontal timing | vgadoc (bit 4); bit 3 inferred from mode 67h |
| A4 | The 18800 is register compatible with IBM VGA | manual claim |
| A5 | 1CEh/1CFh decode on A15-A0 | the ROM's base word; the card's decode is not documented |
| A6 | The ROM dump is in CPU order | it starts 55h AAh |
| A7 | B0h bit 4 doubles the display start and offset | 512 KB layout the ROM's offset values need |
| A8 | B4h write-protect groups: bit 2 CRTC 09h; bit 3 10h, 12h, 15h, 16h; bit 4 0Ah, 0Bh; bit 5 08h, 14h; bit 6 00h-07h; bit 7 cancels CRTC 11h bit 7 | vgadoc |
| A9 | CRTC 17h bit 2 halves the vertical timing clock only; the row scan advances every line | needed for full-height 800x600 |
| A10 | Interlace: vertical registers count frame lines and a field takes every second one | mode 65h/67h CRTC values |
| A11 | Packed 4 bpp shows the high nibble first | not documented |
| A12 | CGA and Hercules memory layout and 3D8h/3D9h/3B8h/3BFh behaviour | the original adapters' conventions; 86Box |
| A13 | Emulation mode write-protects the VGA timing registers | needed for programs that write 6845 values |
| A14 | Bus mouse register behaviour and 30 Hz rate | vgadoc (18820) |
