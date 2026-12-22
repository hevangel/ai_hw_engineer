# Specification: ATI EGA Wonder

Status: **partial. The ATI extended-register interface is now recovered from ATI's own utilities (section 5), for the EGA Wonder 800+ (1989); the original 1987 board is not yet covered. Standard EGA/CGA/MDA/Hercules registers and the scan-conversion behaviour are still unsourced (section 6).**

## 1. Identification

| Item | Finding | Source |
| --- | --- | --- |
| Product | ATI EGA Wonder, 8-bit ISA, 256 KB video RAM, size 6.6" x 3.9", +5 V at 0.1 A | Manual ed. 2.3, App. F |
| FCC ID | EXM5RSEGA0 (printed in manual); Retro Web lists EXM5RSEGA0 | Manual p.43; Retro Web |
| Chip set | **Chips & Technologies four-chip EGA set plus one ATI gate array** (from the board photo, see 1.1). The issue's "ATI 16800 / 18700" and the secondary-source "ATI 18800" are **not** this board: 16800/18700 are Graphics Solution parts, and 18800 is the 800+/VGA Wonder generation | Board photo (rev 1, P/N 16892); DOS Days lists C&T P82C431/P82C434 |
| Board | **P/N 16892 REV 1, copyright 1987**, ROM label "ATI EGA WONDER VER. 4.03". DOS Days lists P/N 16890 (v1), 16892 (v1 or v2), 16900 (v3) and four revisions whose numbers and dates are not chronological | Board photo; DOS Days |
| BIOS signature | ROM v4.03 holds `23NSV ` at offset 40h, build date `1987/7/10 15:06` at 50h, text "ATI EGA Wonder Bios, Version 4.03" at 12Fh. vgadoc's `22` for the EGA Wonder does not match this ROM (`23`) | ROM dump |
| Manual edition | 2.3, January 1988, "OEM version"; the 800+ is a separate 1989 manual | Manual |

### 1.1 Board photo (DOS Days, contributor Bradley Marshall, rev 1)

Visible parts, read from the photo (a few markings are small and may be misread): U4 C&T P82C431 (100-pin-class PLCC), U10 C&T P82C434A, U5 C&T P82C433, U11 C&T F82C432B; U6 a large PLCC marked "S8712 SCX6244 SUT/V5" with a National Semiconductor logo, which is the ATI custom gate array (marking only; the ATI part number is not printed); eight Fujitsu MB81464-12 (64K x 4) DRAMs = 256 KB; U18 the 32 KB BIOS EPROM; PALs PLS153N (VGX x2, VGD x2 labels); 74LS244 x2, 74LS245, 74LS11, 74F153; 8-position DIP switch SW1; jumpers P3 to P9; two oscillators marked **ATI 48.771000 MHz** and **ATI 54.000000 MHz**; DE-9 and composite RCA outputs; 2x16 feature connector.

Conflicts to resolve: the manual's Appendix C says the on-board oscillator is 25.175 MHz, but the photographed board carries 48.771 and 54.000 MHz parts. This may be a different revision or a manual error. The C&T EGA set is documented by Chips & Technologies, not by ATI; its datasheets are not yet obtained.

Exact chip revision of the ATI gate array: **unresolved**.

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

## 5. ATI extended registers (recovered from ATI software)

### 5.1 Inputs and method

Inputs: ATI's *EGA Wonder 800+ install disks* v1.01 (2 Oct 1990, `800pd1.zip` / `800pd2.zip`, archive.org item `ati-ega-wonder`; SHA-256 in `scripts/get_inputs.py`). The utilities inside are dated April 1989: `ECONFIG.COM` v1.01 (mode/monitor configuration), `ESETUP.COM` (power-up configuration), `ATI-INFO.COM` v1.03, `ETEST.COM`. They are **800+ software, not the 1987 EGA Wonder's**. No source code is available.

Method: `scripts/trace_io.py` runs a utility on an 8086 emulator (unicorn) with a stub PC and no card model, and logs every IN/OUT. `scripts/rmw.py` runs each command twice, once with every register read returning 00 and once FF, to separate bits a command sets, clears or leaves alone. Results are what ATI's code does, not a measured board.

### 5.2 Port interface (evidence: all four utilities)

- **Index port 1CEh, data port 1CFh.** The utilities write the index to 1CEh and then read or write 1CFh. Indices seen: B1, B3, B4, B6, B7, B8, BA, BB, BD.
- **The base is read from the video ROM**, word at C000:0010h, per vgadoc. A run with 2CEh in that word made `ECONFIG` use 2CEh/2CFh, so the base is not hard-coded. Whether the 1987 EGA Wonder uses the same base, and how jumper P6 (2XX/3XX) moves it, is **not established**.
- Register semantics follow vgadoc's "188xx" column for the ATI 18800. Where a trace agrees, the row says *confirmed*; where it does not, *conflict*.

### 5.3 Register table

| Index | Name (vgadoc) | Bits and behaviour | Evidence from ATI code |
| --- | --- | --- | --- |
| B1 | EGA compatibility, double scan | b0 EGA I/O address compat; b1 EGA register compat; b2 general purpose; b3-5 scan function; b6 vertical timing /2 | Every mode change read-modify-writes B1: sets b0, clears b2, then clears b0-1 (EGA modes). CGA sets b2 on exit. Bit meaning of b0/b1 *consistent*, not proven |
| B3 | EEPROM control | b0 DI, b1 clock source, b2 interface enable, b3 chip select | *Confirmed* by `ATI-INFO` (see 5.5) |
| B4 | Emulation control | b0 CGA emulation, b1 Hercules emulation, b2-b6 write-protect groups of CRTC registers, b7 CRT11[7] override | `ECONFIG 25` and `44` (132-column) clear b0-1. *Consistent* |
| B6 | High resolution enable | b1 640x400 Hercules, b4 16-colour APA, b5 vertical interrupt enable, b7 blanking disable | Mode changes clear b1 (read FFh gives FDh written), so b1 is the Hercules 640x400 control, *consistent* with vgadoc. With reads of 00h the code instead writes 20h to B6 and an EOI (OUT 20h,20h): the path depends on the value read and is **not understood** |
| B7 | Status | b3 EEPROM data out, b4 ROM decode on, b5 I/O at 3xx/2xx, b2 DRAM | `ATI-INFO` reads b3 sixteen times per EEPROM word. *Confirmed* for b3 |
| B8 | Write protect, clock divide | b0 palette write protect, b1 overscan protect, b2 VGA protect, b3 3C2 protect, b6-7 clock divide | Mode change clears b1, sets b2 (CGA) and then clears. *Consistent* |
| BA | Monitor circuit | b0-2 delay chain, b3 disable secondary red, b4 EGA colour simulation on RGB, b5 grey-scale circuit, b6 reserved | **Conflict.** ATI's README documents `ECONFIG MASK BA FF 40` (disable TTL grey optimisation) and `MASK BA BF 0` (restore): the control is **b6**, which vgadoc lists as reserved |
| BB | Input status | b0-3 monitor type (0 EGA, 2 TTL mono, 4 RGB, 5 MultiSync, others per vgadoc); b4 general; b5 512 KB if set | Read first by every `ECONFIG` mode command; `ATI-INFO` prints the monitor name from it. Monitor names in `ATI-INFO` include Taxan 650 25 kHz, Compaq internal, NEC 2A/3D/XL |
| BD | EGA switch settings | b4-7 = the four power-up DIP switches (SW1 = b7 ... SW4 = b4, OFF = 1); b3 composite sync select; b0 composite sync polarity | *Confirmed* against manual Table A-1: `ECONFIG CE80` (EGA enhanced) writes 9xh, `C80` (EGA normal) 1xh, `M80`/MDA/H720/H640 Dxh, exactly SW1-4 = OFF ON ON OFF, ON ON ON OFF, OFF OFF ON OFF. `ECONFIG CGA` writes 0xh, not the table's CGA values, so the CGA row is **not** explained |

Unseen in the traces: B0, B2, B5, B9, BC, BE, BF. vgadoc places B2 b5 (internal DIP enable), B0 (display start bits 16-17, 256-colour) and B9 (ROM space, clock bit) there, but nothing here exercises them.

### 5.4 Command effects

| Command | Register sequence (read value 00/FF used to derive masks) |
| --- | --- |
| `ECONFIG MASK BA FF 40` | BA = BA OR 40h |
| `ECONFIG CE80` / `C80` / `M80` | read BB, B1; BD[7:4] = 9 / 1 / D; B6 b1 cleared; B1 b0 set, b2 clear; B8 b1 clear; B1 b0-1 clear |
| `ECONFIG MDA`, `H720`, `H640` | Mono personality: CRTC cursor-address probe at 3B4h/3B5h (registers 0Eh/0Fh written 00h/01h and read back, detecting an MDA-compatible CRTC), then the BD = Dxh sequence above. `H720` and `H640` are **indistinguishable** in this run, so the register that selects 640x400 (B6 b1, per vgadoc) is not confirmed |
| `ECONFIG CGA` | Same as CE80 with BD[7:4] = 0, then extra B4, B8 (b2 set) and B1 (b2 set) writes |
| `ECONFIG 25` / `44` | B4 &= FCh (CGA and Hercules emulation off), then INT 10h AX=1225h / 1244h (the manual's AH=12h family) and a mode set with AL=25h / 44h. 132-column timing lives in the BIOS, not in a register write seen here |

Most mode commands end by calling the video BIOS; the stub PC has no BIOS, so register writes the ROM makes during a mode set (CRTC, sequencer, attribute, graphics controller) are **not** captured.

### 5.5 EEPROM (power-up configuration)

`ATI-INFO` reads a serial EEPROM by bit-banging B3 and B7, in the pattern of a 3-wire (Microwire-type) part: enable the interface (B3 = 04h), raise chip select (0Ch), clock with b1 (0Eh/0Ch) while driving the data bit on b0 (0Dh/0Fh/0Dh), then clock sixteen times reading B7 b3. The first command bits are 1,1,0 followed by a six-bit address, which matches a READ on a 93C46-style device. The part number and organisation are **not** confirmed. `ESETUP` writes the same interface to store the power-up mode and monitor type; `ATI-INFO` prints these as "Video Power-on Configuration: (EEPROM)".

### 5.6 What this does not give

- Standard EGA, CGA, MDA and Hercules register behaviour (3B4/3D4, 3C0-3CF, 3B8, 3BF, 3D8, 3D9). Take these from the IBM EGA documents and the existing [ibm_ega](../../ibm_ega/README.md) and [graphics_solution](../graphics_solution/README.md) designs, and record each as an assumption.
- Mode timing tables and the scan-conversion logic (they are in the video BIOS ROM and the gate array).
- Anything specific to the 1987 board: the 800+ software may program features the original board lacks.

### 5.7 The original 1987 EGA Wonder: video BIOS v4.03 and SMS.COM

Inputs from [DOS Days](https://dosdays.co.uk/topics/Manufacturers/ati/ati_ega_wonder.php): `ATI EGA WONDER VER. 4.03 ROM 27C256.bin` (32 KB, SHA-256 `988fe8da...d626d`, dumped from a rev 1 board by a DOS Days contributor), `sms207.zip` (`SMS.COM` v2.07, copyright 1987,88, dated 21 Jun 1989), GEM/3 drivers. DOS Days says the original utility disk and the v1.04C ROM are missing. These files are copyrighted, fetched by `scripts/get_inputs.py`.

Findings (static disassembly and emulation):

- **The original card uses a different register window from the 800+.** The v4.03 BIOS contains 24 `mov dx,2C8h` sequences and no use of 1CEh. It reads and writes an **index port at 2C8h and a data port at 2C9h**, through small shared routines (index write, read, read-modify-write OR and AND, 16-bit index/data word write, bit-clear of bit 3). This matches jumper P6 (2XX/3XX).
- **SMS.COM selects the window from the ROM.** It reads the byte at C000:0044h; if it equals `V` (56h) it uses 2C8h/2C9h, otherwise 3C8h/3C9h. ROM v4.03 holds `V` there. So 3C8h/3C9h is the other jumper choice, and offset 44h of the ROM is a flag, not an address.
- **Indices differ too.** During BIOS init the ATI window is written at indices 00h to 1Eh (no B0h to BDh as on the 800+). The 800+ table in 5.3 therefore does **not** carry over; A4 in the ledger is refuted for the index map.
- **Standard EGA ports are used as well:** 3C0/3C1, 3C2, 3C4/3C5, 3CE/3CF, 3D4/3D5 and 3DA/3BA, plus 2C8h/2C9h.
- BIOS error texts: "Invalid switch setting on EGA Wonder", "System check reports Math-co-processor switch improperly enabled".

What was then not known: the meaning of each ATI index; see 5.8. `scripts/rom_run.py` runs the ROM's init on a stub PC (shadow registers, no card model) and logs the port writes. Init completes, but a mode-set call stops after one event because the ROM depends on answers the stub does not give. Getting the per-mode register tables needs a better card stub or a disassembly of the mode-set routines. `SMS.COM` was only statically examined; tracing it needs the stub to hand it a real INT 10h vector.

### 5.8 ATI registers at 2C8h/2C9h (1987 board, recovered from BIOS v4.03)

Method: static disassembly of the INT 10h entry (C000:391B), the NMI handler (C000:0100 -> 4B7E) and the per-entry trap routine (5279), plus `scripts/rom_run.py`, which now runs mode sets to completion once the stub returns DIP switches the IBM EGA way (3C2h bits 2-3 select a switch, 3C2h bit 4 reads it). `scripts/ati_modes.py` prints the final ATI values per mode and `scripts/rom_sites.py` lists every helper call site with its index. All addresses are ROM offsets.

**Access protocol.** Write the index to 2C8h, then read or write 2C9h. A 16-bit `OUT 2C8h,AX` (AL = index, AH = data) is used for writes. All accesses run with interrupts off. ROM helpers: read (1BDC, 1C39), write (1BEA, 1C45), write pair to idx and idx+1 (1BF5, high byte first), read pair (1C05), OR mask (1C1B), AND mask (1C2A).

**How SoftSense works (the reason most of these registers exist).** The gate array traps CPU writes to CGA/MDA ports, stores each as a (value, port-code) pair, and raises **NMI**. The BIOS points INT 2 at C000:0100, saving the previous vector in ATI indices 0Ch-0Fh. The handler:

1. reads index 01h; if bit 4 is set the NMI did not come from the card and it chains to the saved vector;
2. sets index 2Eh bit 2 (handling in progress) and reads the trap count from index 2Ch (low 3 bits, +1);
3. for each entry n reads the value at index 20h+2n and the port code at 21h+2n, and replays it. For a 6845 index write it writes the value to the EGA CRTC; for a 6845 data write it takes the register number from index 08h and writes the **EGA value for that register from the current mode's parameter table** (`table[0Ah + reg]`, table pointer in 18h/19h). CGA or MDA timings are therefore replaced by EGA timings;
4. for writes to the mode register (port code low nibble 8) it derives a BIOS mode from the CGA mode bits and switches mode (code at 4CBF);
5. clears 2Eh bit 2, sets 2Eh bit 0, then pulses index 01h bit 0 to re-arm.

Port code byte (index 21h+2n): bit 4 set = 3Bx/3Dx 6845-class port, low nibble = port offset (0-7 = CRTC index/data, even = index, odd = data; 8 = mode register; others go to 500D/509A, with B4h special-cased); bit 4 clear = other port (handled at 4F4A). The exact bit assignment is inferred from the branch structure.

**Register table.** "Confirmed" means the ROM's use and the traced values agree; "inferred" means the meaning is read from code but not cross-checked.

| Index | Use in BIOS v4.03 | Evidence |
| --- | --- | --- |
| 00h | bit 3 cleared before VRAM/font work and copied from 0Bh afterwards (1C50, 1C63): a mode/enable bit mirrored from 0Bh | inferred |
| 01h | NMI and trap control: b0 pulsed 1->0 to re-arm the trap; b1 cleared on INT 10h entry; b4 = NMI not from card (read); b5 and b6 tested in the trap path | inferred |
| 03h | b4 = graphics (APA) mode, set for BIOS modes 4, 5, 6, 0Dh, 0Eh, 0Fh and clear for 0-3, 7, 10h; b0-1 written 0-3 by emulation set-up (3760-3903), b2 cleared in 450D | b4 confirmed by trace |
| 08h | captured 6845 index register (low 5 bits used) | inferred (5279) |
| 0Bh | b3 = ATI enhanced features active (INT 10h only takes over when set; otherwise chains to INT 42h like an inactive IBM EGA); b2 tested in trap path; b5-7 = 3C2h input bits 0-2 shifted left 5 (5A4A), which are ATI's extra DIP switches 5-7 (monitor type). `0B & E0h = E0h` selects a special path that writes 3BAh/3DAh | b3 confirmed by trace; b5-7 inferred |
| 0Ch-0Fh | saved INT 2 (NMI) vector: 0C/0D offset, 0E/0F segment (big-endian pairs) | confirmed (58E0, 4BB5) |
| 10h | CRTC offset register (CRTC 13h) value of the current mode: 14h for 40-column, 28h for 80-column | confirmed: equals `table[0Ah+13h]` for every mode traced |
| 11h | trapped data value / scratch: the NMI loop copies entry values here; compared to 18h as a CRTC register bound | inferred |
| 12h | shadow of the CGA mode register (3D8h); 4CBF derives BIOS mode 0-6 from its bits (b0 80-col, b1 graphics, b2 B&W, b4 640-dot); 2Ch-2Eh code toggles b5 (blink) | inferred |
| 13h | written from `table[22h]` on mode set (1F0B); reads 0FFh after reset in the stub | inferred |
| 14h | b2 tested on INT 10h entry: when set, the BIOS skips re-checking the NMI vector | inferred |
| 16h-17h | saved far return address used by the NMI chaining code (597B) | inferred |
| 18h-19h | **pointer to the current mode's 64-byte EGA parameter table** in ROM (18h high, 19h low) | confirmed: 0614h/0654h/0694h/06D4h for modes 0-3, 0314h mode 7, 0254h mode 4, 0494h 0Dh, 0594h 0Fh, 05D4h 10h; each matches the table's columns, char height and CRTC values |
| 1Ah | current BIOS video mode number | confirmed (equals AL of the mode set) |
| 1Bh | BIOS flag byte: b0 = NMI hook installed; b5 tracks CRTC register 9 > 7 | inferred |
| 20h-2Bh | trap FIFO: up to 6 entries of (value at 20h+2n, port code at 21h+2n) | inferred (4BFA loop) |
| 2Ch | trap count (low 3 bits = entries - 1) | inferred |
| 2Eh | trap handling control: b2 set while the BIOS replays the FIFO; b0 set and b1 cleared on exit | inferred |

**Not yet determined:** which indices are hardware and which are plain storage. Several (0Ch-0Fh, 16h-17h, 18h-1Bh) behave like BIOS scratch RAM inside the gate array. The FIFO capture, the NMI generation and 01h/2Ch/2Eh must be hardware. No primary ATI register document has been found. Indices 02h, 04h, 06h, 07h, 09h, 0Ah are read or written at a few sites (rom_sites.py) and are not interpreted yet.

**Model consequence.** An RTL model of the original card is an IBM EGA (C&T 82C431-434 set) plus an ATI gate array that holds a register file at 2C8h/2C9h, decodes and captures CGA/MDA/Hercules port writes into the FIFO, and raises NMI. CGA/MDA compatibility then depends on the BIOS NMI handler running on the CPU, so a verification bench must run the real v4.03 ROM.

## 6. Gaps blocking an implementation

1. **Register documentation is secondary or reverse-engineered.** The 1988 manual lists BIOS calls only. Section 5 covers the ATI index/data registers for the **800+**, recovered from ATI utilities; B0, B2, B5, B9, BE are untested, and the original 1987 board is unconfirmed.
2. **Chip identity and revision** are unconfirmed (section 1).
3. **Video BIOS ROM** is not dumped. `ATIVIDEO.SYS` (a RAM copy of the 800+ BIOS, 592 bytes, "ATiVideo version 1.03") only loads it, so mode-set register tables remain unrecovered. The ROM is where CRTC/sequencer/attribute programming per mode lives.
4. **Scan-conversion algorithms** (EGA to RGB interlace, TTL shade mapping, 64-shade composite) are described only by outcome.
5. **Timing tables** for 752x410, 800x560 and 132-column modes are not in the manual.
6. The 800+ manual (1989) was located but not read; it may carry more programming detail.

## 7. Assumption ledger

| # | Assumption | Status |
| --- | --- | --- |
| A1 | Standard IBM EGA register set (3C0-3CF, 3B4/3D4, 3BA/3DA) behaves per the IBM EGA technical reference | Not yet sourced for this card; IBM reference to be cited from [../../ibm_ega](../../ibm_ega/README.md) |
| A2 | CGA/MDA/Hercules emulation reuses the Graphics Solution register semantics | **Unvalidated**; the manual does not say |
| A3 | Chip is ATI 18800 | Secondary sources only |
| A4 | The 800+ register interface (1CEh/1CFh, sections 5.2-5.6) applies to the 1987 EGA Wonder | **Refuted** for the port and index map (5.7). Keep 5.3 as 800+ only |
| A5 | vgadoc 188xx bit meanings hold where the traces are silent | **Unvalidated**; BA b6 already conflicts |
