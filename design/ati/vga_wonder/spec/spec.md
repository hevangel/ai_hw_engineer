# Specification: ATI VGA Wonder

Status: **draft. Enough to plan the design; several register meanings and all pixel-level behaviour are unverified.**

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
- **Bus mouse.** The manual lists a Microsoft bus mouse interface as included (optional in the feature list); DOS Days says the first version had none. It is deferred until a board is identified.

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

| High byte | Mode 3 | Then mode 12h |
| --- | --- | --- |
| 06h-08h, 16h, 1Ah, 1Ch-1Fh, 50h upwards (185 values) | colour, 400 lines | accepted |
| 20h-2Fh | colour, 400 lines | refused |
| 10h-12h, 17h, 18h | colour, 200 lines | accepted |
| 04h, 05h, 09h, 0Ch-0Fh, 13h, 19h | colour, 350 lines | accepted |
| 00h-02h, 0Ah, 0Bh, 14h, 15h, 1Bh | mode 7 | accepted |
| 30h-4Fh | mode 7 | refused |

The checks use 04h = 0800h. The bit fields inside the byte are not decoded; the manual's VSETUP names the choices (VGA, EGA, CGA, monochrome) but not the storage.

## 5. Base VGA

The plan is to reuse [design/ibm_vga](../../../ibm_vga/README.md) for the VGA register set and DAC, on the assumption that the 18800 is register compatible (the manual claims "100%").

## 6. Gaps

1. **EEPROM bit fields** are not decoded (section 4). Word 02h is read but its effect was not isolated.
2. Monitor detection is modelled only as the DAC sense comparator.
3. Timing of ATI modes (clock select, interlace) is not checked.
4. Bank switching, packed-pixel memory layout, Hercules/CGA emulation and the bus mouse have not been traced.
5. No ATI DOS software has been run; the available driver disks are from 1992-94 and target later chips, apart from small utilities.
6. No primary 18800 datasheet has been found.

## 7. Assumption ledger

| # | Assumption | Basis |
| --- | --- | --- |
| A1 | EEPROM pins: B3h bit 3 CS, bit 1 SK, bit 0 DI; B7h bit 3 DO | 86Box; the ROM's configuration reads respond to it |
| A2 | 3C2h bit 4 reads 1 when DAC entry 0 outputs are below the IBM VGA sense threshold | design/ibm_vga V21 |
| A3 | B6h bit 4 or 3 doubles the horizontal timing | vgadoc (bit 4); bit 3 inferred from mode 67h |
| A4 | The 18800 is register compatible with IBM VGA | manual claim |
