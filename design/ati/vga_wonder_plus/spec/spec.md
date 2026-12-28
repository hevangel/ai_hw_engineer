# Specification: ATI VGA Wonder+ (28800)

Status: **implemented in RTL for a 28800-5 card with 1 MB.** Register meanings come from the BIOS and secondary sources; nothing is compared with hardware (sections 5 and 6).

## 1. Identification

| Item | Finding | Source |
| --- | --- | --- |
| Gate array | 28800-2, -4 or -5 on the VGA Wonder+; -6 on the XL per DOS Days, which vgadoc instead gives to the XL24 | DOS Days; vgadoc |
| Memory | 256 KB, 512 KB or 1 MB | DOS Days |
| Bus | ISA, 16-bit | DOS Days |
| RAMDAC | Triad TR9C1710 on the Wonder+; Sierra HiColor on the XL | DOS Days |
| Clock chip | ATI 18810 | DOS Days; vgadoc |
| Bus mouse | on the board (not on the Basic-16); vgadoc says InPort, unlike the 18800 | DOS Days; vgadoc |

## 2. Target revision

The 1990 Wonder+ BIOS (v1.03 per DOS Days) and its manual are listed as missing. The three images found are all later:

| Image | Self-description | ROM byte 43h | SHA-256 (start) |
| --- | --- | --- | --- |
| `bios.bin` | VGA Charger, P/N 113-14202-002, 1988-92 | 5 (28800-5) | `d34009de` |
| `ATI_VGAWonder_XL.bin` | VGAWonder XL, P/N 11201122030, 1988-91 | 5 | `6ab50497` |
| `VGAWonder1024D_XL_Plus_VGABIOS_U19.BIN` | VGA1024DXL, P/N 113-14405-002, 1988-92 | 5 | `576236f6` |

**Target:** a 28800-5 VGA Wonder+ class card with 1 MB, a plain VGA DAC and the VGA Charger BIOS (first 32 KB). DOS Days says the Wonder+ shared BIOS code with other 28800 cards, and this avoids the XL's hi-colour DAC and ROM paging. It is a stand-in, not the 1990 product's firmware. The XL Plus BIOS is used only to check mode 64h, which the Charger BIOS does not list.

## 3. Modes the BIOSes list

`scripts/query_modes.py` asks each BIOS as ATI's VVESA.COM does (INT 10h AX=12mm BX=5506h).

| Card memory | Charger | XL (first 32 KB) | XL Plus |
| --- | --- | --- | --- |
| 256 KB | 53 54 55 5B 61 62 63 65 67 6A | 21 22 5B 61 62 72 | 53 54 55 5B 61 62 63 65 67 6A 72 73 |
| 512 KB | adds 23 27 33 37 | adds 23 27 33 37 | adds 23 27 33 37 |
| 1 MB | as 512 KB | as 512 KB | adds 64 |

The BIOS records the 132-column modes as mode 3 with 132 columns. `scripts/sweep_modes.py` gives the CRTC values per mode.

## 4. RTL

### 4.1 Structure

| File | Content |
| --- | --- |
| `src/ati_vga_wonder_plus.sv` | card top |
| `src/ati28800_regs.sv` | 1CEh/1CFh, A0h-BFh, revision, memory size, 93C46 pins |
| `src/ati_inport_mouse.sv` | InPort bus mouse |
| shared with the [18800](../../vga_wonder/README.md) | scan unit, plane RAM (here 256 KB per map), BIOS ROM |
| [design/ibm_vga](../../../ibm_vga/README.md) with `ATI_VGA_EXT` | VGA function |

### 4.2 Memory and banking

The 64 KB window is banked by B2h. Bits 4-1 are the bank. With BEh bit 3, bits 4-1 are the write bank and bits 0 and 7-5 the read bank. In packed modes a bank is 64 KB of pixels; in planar modes it is 64 KB of each map. B0h bits 4-3 read 01b for 1 MB, 10b for 512 KB and 00b for 256 KB, and smaller cards wrap.

| Mode | Selected by | Format |
| --- | --- | --- |
| 61h-64h | B0h bit 5 | packed 8 bpp |
| 65h | B0h bit 5 and B6h bit 4 | packed 4 bpp |
| 67h | B6h bits 4-3 = 01b | 2 bpp |
| 55h | B3h bit 6 | planar 4 bpp, 16 dots per character clock |
| 54h, 6Ah | VGA registers | planar 4 bpp |

### 4.3 Clock selection

The clock generator (ATI 18811-0) is outside the card. `clk_sel_o` = {B9h bit 1, BEh bit 4, Misc Output bits 3-2} and `clk_div_o` = B8h bits 7-6. With the frequency table in 86Box the BIOS's CRTC values give the VGA, VESA 800x600 56 Hz and 8514 interlaced rates that `check_card.py` tests.

## 5. Gaps

1. No 28800 datasheet, and no 1990 Wonder+ BIOS or manual.
2. ATI's DOS utilities run on the RTL (`scripts/check_dos.py`: VINSTALL, L43, CLR, VVESA modes 100h, 101h, 103h) on a minimal DOS stub, not under DOS. VESA mode 105h (1024x768x256) is not tried: the Charger BIOS has no mode 64h. No ATI display driver and no Windows software has been run.
3. No independent full-card model or real card. Expected images are built from the CPU writes under the assumptions below.
4. Not modelled: 16-bit bus and zero wait states, ROM paging, hi-colour DACs, linear addressing, the A8h/A9h line counter, 3-of-4 scanning, the TTL connector.
5. Modes 53h and 5Bh are listed by the BIOS and not checked.
6. No value of EEPROM word 04h's high byte made the Charger BIOS set the B4h emulation bits, so the CGA and Hercules checks write B4h themselves. The CGA check also selects 8-dot characters itself.
7. Formal proofs cover the register block only.
8. In 132-column colour text the Charger BIOS leaves the underline row inside the character cell. The IBM VGA core draws underline only in monochrome attribute mode, so none shows; whether a real card underlines blue text there is not confirmed.

## 6. Assumption ledger

| # | Assumption | Basis |
| --- | --- | --- |
| P1 | EEPROM words 04h and 08h mean what they do on the 18800 | same BIOS family |
| P2 | ROM byte 43h is the chip revision the image was built for | vgadoc |
| P3 | 256-colour start addresses count in units of 2, offsets in 8 bytes per map (also 55h offsets) | vgadoc B3h bit 6; 86Box |
| P4 | B2h bank layout; a planar bank is 64 KB per map | vgadoc; 86Box |
| P5 | Clock select bit order and frequencies | 86Box |
| P6 | InPort register behaviour and rates | vgadoc; 86Box `mouse_bus.c` |
| P7 | B5h bits 1-0 = 11b let the monitor comparator see palette entry 0 with the screen off | vgadoc names the bits as blanking select and invert; the BIOS rejects modes without this |
| P8 | B0h bits 4-3 memory-size encoding | 86Box |
| P9 | Interlace is BEh bit 1; a field shows (VDE+1)/2 lines | 86Box; mode 65h CRTC values |
| P10 | CGA and Hercules behaviour as on the 18800 (its A12, A13) | [18800 spec](../../vga_wonder/spec/spec.md) |
