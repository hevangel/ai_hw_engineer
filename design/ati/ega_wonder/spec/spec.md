# Specification: ATI EGA Wonder

Status: **partial, sourced from the Operation Manual only. Not sufficient to start RTL** (see section 6).

## 1. Identification

| Item | Finding | Source |
| --- | --- | --- |
| Product | ATI EGA Wonder, 8-bit ISA, 256 KB video RAM, size 6.6" x 3.9", +5 V at 0.1 A | Manual ed. 2.3, App. F |
| FCC ID | EXM5RSEGA0 (printed in manual); Retro Web lists EXM5RSEGA0 | Manual p.43; Retro Web |
| Main chip | Not named in the manual. vgadoc lists ATI **18800** (V3); Retro Web lists ATI 18800 and a "16890" part. The issue text's "16800 / 18700" is **not confirmed**: 16800/18700 are the Graphics Solution chips ([../graphics_solution](../graphics_solution/README.md)) | vgadoc; Retro Web |
| Board part number | A VCF Forums post reports "P/N 16892 REV 1" (unverified, no photo checked) | VCF Forums |
| BIOS signature | vgadoc: bytes `22` at C000:0040 identify the EGA Wonder; `32` identifies the 800+ | vgadoc |
| Manual edition | 2.3, January 1988, "OEM version"; the 800+ is a separate 1989 manual | Manual |

Exact board and chip revision: **unresolved**. It needs a board photo or a primary ATI datasheet.

## 2. Features stated by the manual

- EGA: 640x350 16/64 colours, 640x350 4-colour mono, 640x200 16, 320x200 16, RAM-loadable character generator (up to 512 codes), smooth scrolling and pixel panning.
- With switch 8 ON: hardware-level CGA, MDA and Hercules compatibility, SoftSense automatic mode switching, display conversion per monitor.
- MultiSync only: VGA mode 11h (640x480x2), 12h (640x480x16 of 64), 640x480, 752x410 and 800x560 16-colour modes. BIOS also lists modes 54h (800x600) and 58h (640x462 text).
- 132-column text: BIOS modes 23h/27h (132x25) and 33h/37h (132x44).
- Monitors: MultiSync, EGA, RGB, 25 kHz, TTL mono, composite (PC Portable) and Compaq internal (optional module).
- Sync: 21.8 kHz/60 Hz (EGA), 15.75 kHz/60 Hz (RGB, composite), 18.432 kHz/50 Hz (TTL mono, 25 kHz, MultiSync as printed). Video clock: on-board 25.175 MHz oscillator (jumper P7) or EXTOSC from the feature connector.

## 3. Configuration (manual App. A-C)

Switches 1-4 select the power-up mode (ON/OFF): MDA = OFF OFF ON OFF; CGA 40x25 = ON OFF OFF ON; CGA 80x25 = OFF OFF OFF ON; EGA normal = ON ON ON OFF; EGA enhanced = OFF ON ON OFF.

Switches 5-7 select the monitor (5/6/7), as text-extracted from Table A-2: MultiSync ON/OFF/ON; Enhanced ON/OFF/OFF; RGB ON/ON/OFF; TTL mono OFF/ON/OFF; 25 kHz OFF/OFF/ON (jumper P8 on pins 2-3); composite (PC Portable) ON/ON/OFF; Compaq internal OFF/OFF/OFF. RGB and composite extract identically, which may be an OCR error. Re-read the table from the page image before using it.

Switch 8 ON enables the ATI enhanced features. With it OFF the card is "identical to the IBM EGA" and SafetySwitch forces a power-up mode safe for the selected monitor.

Jumpers: P6 1-2 = 2XX ports, 2-3 = 3XX (default); P7 clock source; P8 pin 8 of DB9 is H sync (1-2) or composite sync (2-3, Taxan 650); P9 enables composite on J1 (2-3) or feature connector (1-2).

## 4. BIOS interface (manual App. E)

INT 10h function 12h BL=10h returns BH colour/mono, BL = 3 (256 KB), CH feature bits, CL = DIP switches 1-4. The mode table in App. E is the source for modes above. All numbers there are hexadecimal.

## 5. Behaviour known only from secondary sources

None used as fact yet. vgadoc documents ATI extended registers at 1CEh/1CFh for the later 28800 and 68800 chips, not for the EGA Wonder. Do not assume the same map.

## 6. Gaps blocking an implementation

1. **No register-level documentation.** The manual describes BIOS calls only. The ATI-specific I/O ports (mode, emulation and monitor-conversion control) are not listed.
2. **Chip identity and revision** are unconfirmed (section 1).
3. **Video BIOS ROM** is not dumped here. Register behaviour could be recovered by disassembling it, as was done from ATI's diskette files for the Graphics Solution.
4. **Scan-conversion algorithms** (EGA to RGB interlace, TTL shade mapping, 64-shade composite) are described only by outcome.
5. **Timing tables** for 752x410, 800x560 and 132-column modes are not in the manual.
6. The 800+ manual (1989) was located but not read; it may carry more programming detail.

## 7. Assumption ledger

| # | Assumption | Status |
| --- | --- | --- |
| A1 | Standard IBM EGA register set (3C0-3CF, 3B4/3D4, 3BA/3DA) behaves per the IBM EGA technical reference | Not yet sourced for this card; IBM reference to be cited from [../../ibm_ega](../../ibm_ega/README.md) |
| A2 | CGA/MDA/Hercules emulation reuses the Graphics Solution register semantics | **Unvalidated**; the manual does not say |
| A3 | Chip is ATI 18800 | Secondary sources only |
