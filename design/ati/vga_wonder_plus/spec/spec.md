# Specification: ATI VGA Wonder+ (28800)

Status: **research draft.** Nothing here is verified against hardware.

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

**Proposed target:** a 28800-5 VGA Wonder+ class card with 1 MB, a plain VGA DAC and the VGA Charger BIOS. DOS Days says the Wonder+ shared BIOS code with other 28800 cards, and this avoids the XL's hi-colour DAC and ROM paging. It is a stand-in, not the 1990 product's firmware.

The alternative is the XL Plus image. It sets mode 64h in the survey below, but belongs to a later board with a different DAC.

## 3. Mode survey

`scripts/sweep_modes.py` with EEPROM word 04h = 1600h and 08h = 5000h. Sizes are CRTC values; 17h bit 2 doubles the 300-line figures, and B6h bit 3 or 4 doubles the 512-dot ones (as on the 18800).

| Mode | CRTC size | Charger | XL | XL Plus |
| --- | --- | --- | --- | --- |
| 53h, 54h, 6Ah | 800x300 | set | not set | set |
| 55h | 512x768 | set | not set | set |
| 61h, 62h | 640x400, 640x480 | set | set | set |
| 63h | 800x300 | set | not set | set |
| 64h | 1024x768 | not set | not set | set |
| 65h, 67h | 512x768 | set | not set | set |

Limits of the survey:

- The stub is the 18800's. It does not model 28800 memory sizing, so "not set" may mean the BIOS saw too little memory. This is the open question for 64h on the Charger.
- The XL image is 64 KB and paged. The stub runs its first 32 KB only, so its column is unreliable.
- 23h, 27h, 33h and 37h were not recorded by any image with these EEPROM words. The 18800 BIOS sets them.

## 4. Differences from the 18800 to design

| Area | 28800 | Source |
| --- | --- | --- |
| Memory | 1 MB; size in B0h bits 3-4 (28800-4 and later) | vgadoc |
| Banking | separate read and write banks in B2h | vgadoc |
| Registers | A0h-AFh added | vgadoc; BIOS writes |
| Modes | 55h planar 1024x768x16, 64h 1024x768x256 | ATI tech note 079; vgadoc |
| Mouse | InPort | vgadoc |

The reusable base is the [18800 card](../../vga_wonder/README.md): its ATI register block, scan unit and the IBM VGA core extension.

## 5. Assumption ledger

| # | Assumption | Basis |
| --- | --- | --- |
| P1 | EEPROM words 04h and 08h mean what they do on the 18800 | same BIOS family; not tested |
| P2 | ROM byte 43h is the chip revision the image was built for | vgadoc |
