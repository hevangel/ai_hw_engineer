# Specification: ATI EGA Wonder

Status: **partial. Sections 5.2-5.6 are the EGA Wonder 800+ (1989), recovered from ATI's 800+ utilities. Sections 5.7-5.13 are the original 1987 board: ATI register file at 2C8h/2C9h, NMI-based SoftSense trap, a per-index map recovered from BIOS v4.03, runs of ATI's GSDEMO1, ATI's SMS.COM and directed CGA/MDA/Hercules programs through the ROM's trap handler, the extended modes per monitor type checked against the manual, RTL of the gate array (5.12), and the full card in RTL with frame checks (5.13). The gate array's own behaviour, the standard EGA registers (C&T chip set) and scan conversion are still unsourced (section 6).**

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

**How SoftSense works (the reason most of these registers exist).** The gate array traps CPU writes to CGA/MDA ports, stores each as a (value, port-code) pair, and raises **NMI**. On a PC/AT the BIOS installs this at bootstrap (INT 19h hook, 597B): it points INT 2 at C000:0100, saves the previous vector in ATI indices 0Ch-0Fh and sets 0Bh bit 3. On other machines it installs at init (58DC). The handler:

1. reads index 01h; if bit 4 is set the NMI did not come from the card and it chains to the saved vector;
2. writes 01h = 2Eh OR 04h (replay in progress) and reads the trap count from index 2Ch (entries = (2Ch + 1) AND 7, so 07h = empty);
3. for each entry n reads the value at index 20h+2n and the port code at 21h+2n, and replays it. For a 6845 index write it writes the value to the EGA CRTC; for a 6845 data write it takes the register number from index 08h and writes the **EGA value for that register from the current mode's parameter table** (`table[0Ah + reg]`, table pointer in 18h/19h). CGA or MDA timings are therefore replaced by EGA timings;
4. for writes to the mode register (port code low nibble 8) it derives a BIOS mode from the CGA mode bits and switches mode (code at 4CBF);
5. writes 01h with b2 clear and b0 set, then b0 clear (re-arm pulse), and re-enables NMI on the AT (port 70h bit 7, port 61h bit 3 pulse).

Port code byte (index 21h+2n), from the dispatch code: **bit 4 set** = a 3Bxh/3Dxh port, low nibble = port A3-A0 (0-7 the 6845, even = index, odd = data; 8 = mode register; 9 = colour select; Ah = 3xAh; Fh = 3xFh). Whether 3Bx or 3Dx is meant comes from the BIOS's current CRTC base (BDA 63h), not from the code. **Bit 4 clear** = a 3Cxh port with the same nibble (0/1 attribute, 2 misc output, 4/5 sequencer; 4F4A). The FIFO is walked in pairs: every second entry's code is re-derived by 4C82 (for 6845 codes, value <= 18h is treated as an index write), which suggests the hardware records the second byte of a word OUT with the first byte's code. The GSDEMO1 run uses byte OUTs only and does not exercise this.

**Register table.** "Confirmed" means the ROM's use and the traced values agree; "inferred" means the meaning is read from code but not cross-checked.

| Index | Use in BIOS v4.03 | Evidence |
| --- | --- | --- |
| 00h | b3 = **trap enable** (ASSUMPTION A8, supported by 5.10): cleared by the BIOS before it touches 3Bxh/3Dxh itself (1C50) and restored from 0Bh afterwards (1C63); `SMS DISAB` clears it, `SMS ENAB` sets it | rule tested in 5.10 |
| 01h | Trap control and status. **Write** = control: on NMI entry the handler writes (2Eh OR 04h), i.e. b2 = replay in progress; on exit it writes (2Eh OR 01h) AND FBh and then the same with b0 = 0, a 1->0 pulse that re-arms the trap. b6 = **third clock-select bit**: the misc-output routine (55EF) turns a requested clock 3 (3C2h bits 2-3 = 11) into misc clock 1 plus 01h b6, so 01h b6 selects the 54 MHz oscillator (A11, 5.11); b3 is cleared around the misc write. **Read** = status: b4 set = the NMI did not come from the card (handler chains to the saved INT 2 vector) | write sequence traced (5.9); b6 from code and mode sets (5.11); b4 inferred |
| 03h | write-only; read back at 0Ah (A9). b0-1 = Hercules configuration (3BFh bits 0-1: allow graphics, page 1): a trapped 3BFh=03h lands here; mode 7, 27h, 37h set b0. b4 is set and cleared around misc-output writes (5638/564D) and is left set by `SMS C80`/`C40` and by the NMI-path switch to mode 4; meaning not determined. (An earlier reading, "b4 = graphics mode", came from runs where the stub did not read 03h back through 0Ah; it is withdrawn.) | 5.10, 5.11 |
| 08h | latched 6845 register number: the handler takes the register for a trapped 3x5h data write from 08h bits 0-4 (52A9). The BIOS never writes it, so the gate array must latch it from the last 3x4h write | ROM use confirmed by trace; the latch is a stub assumption (A6) |
| 0Bh | b3 = SoftSense installed: set by the INT 19h hook (591E) together with the NMI vector; while set, every INT 10h call re-checks that INT 2 still points at C000:0100 and restores it. (An earlier reading, "clear = chain to INT 42h", was wrong: INT 10h chains to INT 42h only for functions 1Ch and above.) b2 tested in the trap path; b5-7 = 3C2h input bits 0-2 shifted left 5 (5A4A), ATI's monitor-type switches 5-7. `0B & E0h = E0h` selects a special path that writes 3BAh/3DAh `SMS DISAB` clears b3 (with 00h b3), `SMS ENAB` sets it, matching the manual's SW8 "ATI enhanced features" | b3 confirmed by trace (00h before boot, 08h after) and SMS runs; b5-7 inferred |
| 0Ch-0Fh | saved INT 2 (NMI) vector: 0C/0D offset, 0E/0F segment (big-endian pairs) | confirmed (58E0, 4BB5) |
| 10h | CRTC offset register (CRTC 13h) value of the current mode: 14h for 40-column, 28h for 80-column | confirmed: equals `table[0Ah+13h]` for every mode traced |
| 11h | trapped data value / scratch: the NMI loop copies entry values here; compared to 18h as a CRTC register bound | inferred |
| 12h | shadow of the CGA mode register (3D8h); 4CBF derives BIOS mode 0-6 from its bits (b0 80-col, b1 graphics, b2 B&W, b4 640-dot); 2Ch-2Eh code toggles b5 (blink) | inferred |
| 13h | written from `table[22h]` on mode set (1F0B); reads 0FFh after reset in the stub | inferred |
| 14h | b0 = default Hercules mode 640x400 (`SMS H640x400` sets it, `H720x348` clears it); b7 = VGA BIOS entry points enabled (`SMS VGABIOS` sets it, `EGABIOS` clears it); b2 tested on INT 10h entry, skips re-checking the NMI vector | b0/b7 from SMS runs (5.10); b2 inferred |
| 16h-17h | saved INT 19h (bootstrap) vector offset, high byte in 16h: on a PC/AT (model byte FCh) with no ROM at C800h, init replaces INT 19h with C000:597B and stores the old offset here; 597B returns to F000:(16h,17h) | confirmed (595B, 5987; the bench's boot step) |
| 18h-19h | **pointer to the current mode's 64-byte EGA parameter table** in ROM (18h high, 19h low) | confirmed: 0614h/0654h/0694h/06D4h for modes 0-3, 0314h mode 7, 0254h mode 4, 0494h 0Dh, 0594h 0Fh, 05D4h 10h; each matches the table's columns, char height and CRTC values |
| 1Ah | current BIOS video mode number | confirmed (equals AL of the mode set) |
| 1Bh | BIOS flag byte: b0 = SoftSense hook installed (set by 597B); b5 tracks CRTC register 9 > 7; values 18h before boot, 19h after, 1Dh/3Dh after trapped mode-register writes | b0 confirmed by trace; rest inferred |
| 20h-2Bh | trap FIFO: up to 6 entries of (value at 20h+2n, port code at 21h+2n) | inferred (4BFA loop) |
| 2Ch | trap count (low 3 bits = entries - 1) | inferred |
| 2Eh | read-back of the 01h control value (the handler builds its 01h writes from it) | traced (5.9) |

### 5.9 SoftSense run with authentic CGA software (GSDEMO1.COM)

`scripts/check_softsense.py` boots ROM v4.03 on the stub PC (init, INT 19h, mode 3) and runs ATI's `GSDEMO1.COM` (Graphics Solution diskette V1.0, 1986). That program programs the CGA 6845, mode register and colour select directly. With `--trap`, every byte the program writes to 3B0h-3BFh/3D0h-3DFh goes into the FIFO and raises NMI (stub behaviour, ledger A6). The program measures 60 Hz on 3DAh and takes its colour 640x200 path: 3D8h=02h, 3DDh=80h, CRTC 00h-0Fh = 70 50 58 0A 40 06 32 38 02 03 06 07 00 00 00 00, 3D8h=0Ah, 3D9h=30h, then its text-mode sequence on exit. 76 writes are trapped and the ROM handles each one.

| Check (expected value from outside the run) | Result |
| --- | --- |
| Each trapped 3D5h data write becomes the current mode's EGA table value: CGA 70 50 58 0A 40 06 32 38 ... is written to the EGA CRTC as 5B 4F 53 37 51 5B 6C 1F 00 0D 0B 0C (mode 3 table at 06D4h); 32 data writes | pass |
| 3D8h=0Ah (IBM CGA: graphics, colour, video on, 40-column timing) selects BIOS mode 4: ATI 1Ah = 04h, 18h/19h = 0254h, 03h bit 4 set, 10h = 14h | pass |
| The mode 4 set loads CRTC 00h-18h (cursor shape excluded), sequencer 0B 03 00 02, misc 23h and graphics controller from the 0254h table | pass |
| 3D9h=30h (palette 1, intensified, black) gives attribute 0-3 = 00 13 15 17, overscan 00 | pass |
| 3D8h=2Dh (the IBM CGA mode 2 value) while in mode 4 switches to BIOS mode 2 | pass |
| 3DDh and 3DFh (Graphics Solution extension registers) cause no register writes | observed; consistent with DOS Days, which says the EGA Wonder dropped the Plantronics mode |

A mutation that clears bit 4 of the stub's port code fails 6 of the 8 checks, so the checks depend on the encoding. Mode-register writes with video disabled (02h), and writes that stay within the 0/1 or 2/3 pair (code at 4D4A), do not switch modes.

What the run establishes: the ROM, the trap stub and IBM CGA semantics agree for byte OUTs to 3D4h/3D5h/3D8h/3D9h/3DDh/3DFh in colour mode. It does not establish the gate array's actual trap conditions (which ports, in which modes, whether the original write also reaches the EGA), word-OUT pairing, the MDA/Hercules (3Bxh) path, the 3Cxh path, FIFO overflow or timing. Those need the chip or a primary description of it.

### 5.10 Directed tests, SMS.COM and the hardware trap rule

**Bench defects found and fixed while testing.** (0) Programs run one after another were loaded at the same segment, so GSDEMO1 started over SMS's leftover code and data; each program now gets its own zeroed segment (1000h, 2000h, ...). (1) `rom_run.py` mapped the video ROM as RAM. BIOS mode 6 clears B800:0000-FFFF, which reaches C7FFFh, so the ROM overwrote its own code at 2808h and looped; the ROM is now read-only and writes to it are ignored (32768 per mode 6 set). Earlier single mode-6 runs were unaffected only because nothing ran afterwards. (2) The stub did not return 01h on a read of 2Eh, although 5.8 already said 2Eh is that read-back. INT 10h calls made inside the NMI handler then cleared the replay mask. (3) 0Ah did not read back 03h (A9), so a trapped 3BFh write could never enable Hercules graphics. (4) Both read-backs (2Eh, 0Ah) were applied only with `--trap`, so plain mode-set runs lost bits in every read-modify-write of 01h and 03h; fixed in 5.11, which is why 01h b6 and the 03h values differ from 5.8's first mode-set trace.

**Hardware trap rule.** The default stub traps program writes by CS, which a gate array cannot see. `--trap-rule hw` decides from card state only: trap 3Bxh/3Dxh writes while ATI 00h bit 3 is set and 01h bit 2 is clear (A8), and log any trap taken while the ROM is executing as SPURIOUS. Compared with the CS rule:

| Run | Traps (hw / cs) | Spurious | Event-log difference |
| --- | --- | --- | --- |
| BIOS modes 0-7, 0Dh-10h after boot | 0 / 0 | 0 | none |
| GSDEMO1 (5.9) | 76 / 76 | 0 | none |
| `SMS.COM` keywords C80 CE80 C40 CE40 CV80 M80 MV80 H640x400 H720x348 ENAB DISAB VGABIOS EGABIOS CGABIOS | 88 / 88 in total (22 each for the four mono keywords) | 0 | none |

So the ROM never writes a CGA/MDA port while 00h b3 = 1 and 01h b2 = 0, which is what a hardware enable needs. Moving the enable to 00h bit 2 (mutation) drops GSDEMO1 to 0 traps, so its CGA timing would reach the EGA CRTC unfiltered.

**`SMS.COM` v2.07 (ATI's own EGA Wonder mode switcher)** runs to completion for all 14 keywords above. The register each keyword changes is listed in the 5.8 table (00h, 03h, 0Bh, 14h). For `M80` and the Hercules keywords, SMS probes the other adapter's CRTC (writes 3B4h/3B5h index 0Eh/0Fh, then 3D4h/3D5h after switching to mode 7). The ROM replays those trapped cursor-address writes unchanged onto the *current* CRTC (3D4h in mode 3, 3B4h in mode 7), confirming that the base comes from BDA 63h and not from the port code. Keyword `132` reports "m132 is not support by this monitor" with `--dips 9`; the 132-column modes are not exercised.

**Directed programs** (`scripts/check_directed.py`, 17 checks, all pass). Expected values come from IBM CGA/MDA, Hercules and ISA-bus behaviour and from the ROM tables:

| Test | Expected (source) | Result |
| --- | --- | --- |
| 3D8h = 2C 28 2D 29 2A 2E 1E 29 from mode 3 | BIOS modes 0 0 2 2 4 5 6 3. IBM BIOS values for modes 0-6; text modes 0/1 and 2/3 differ only in bit 2 (colour burst), which is invisible on an RGB/EGA monitor, and the ROM keeps the mode (4D4A compares exactly those pairs) | pass |
| Byte OUTs 3D4h/3D5h for CRTC 01h, 0Eh, 0Fh, 0Ah | timing and cursor-shape registers from the mode 3 table (01h = 4Fh, 0Ah = 0Bh), cursor address passes through (0Eh = 12h, 0Fh = 34h) | pass |
| Same values as `OUT 3D4h,AX` | two FIFO entries per OUT (8-bit ISA splits a word cycle). Static prediction from 4C82: the second entry is re-classified by value, so data <= 18h (0Eh = 12h, 0Ah = 06h) is replayed as an index write and lost; data > 18h (01h, 0Fh) is replayed | pass (matches prediction) |
| `OUT 3D8h,AX` (0Ah, 30h) vs two byte OUTs | same EGA register writes (codes 8/9 are not re-classified) | pass |
| Mode 7, 3B8h = 0Ah without 3BFh | stays in mode 7 (Hercules: graphics needs 3BFh bit 0) | pass |
| Mode 7, 3BFh = 03h, 3B8h = 02h, Hercules graphics CRTC (35 2D 2E 07 5B 02 57 57 02 03 00 00), 3B8h = 0Ah, 3B8h = 20h, text CRTC, 3B8h = 28h | 03h b0-1 = 3; video-off writes (02h, 20h) ignored; 0Ah switches to a graphics mode; 28h returns to mode 7 | pass: graphics mode is ATI BIOS mode 17h, table 0714h, CRTC 00h-09h loaded from it |
| Every directed run | no SPURIOUS traps | pass |

**SMS ENAB / DISAB followed by GSDEMO1** (hardware trap rule; part of `check_softsense.py`). The manual (App. A) says SW8 OFF makes the card "identical to the IBM EGA". After `SMS DISAB` (00h b3 = 0, 0Bh b3 = 0) GSDEMO1 takes no traps and its CGA CRTC values 70 50 58 0A 40 06 32 38 02 03 06 07 reach the EGA CRTC unchanged; after `SMS ENAB` it takes the same 76 traps as in 5.9 and no write reaches the CRTC directly. Pass.

**Open hardware question raised by the word-OUT result.** EGA software commonly writes the CRTC with `OUT 3D4h,AX`, often with data <= 18h (start address, cursor address high bytes). If the real gate array traps 3D4h/3D5h in EGA modes and captures word OUTs as two entries, such writes would be lost. Either the hardware does not trap 3D4h/3D5h while an EGA mode is active (01h b5/b6 and 0Bh b2 are tested in the trap path and may control this), or it records word cycles differently. The ROM alone cannot decide this, and the stub's current choice (trap all 3Bxh/3Dxh writes while enabled) is the least selective option.

### 5.11 Extended modes per monitor type (manual App. E, Table 1, App. F)

`scripts/check_modes.py` sets BIOS modes 3, 7, 11h, 12h, 23h, 27h, 33h, 37h, 51h-54h and 58h for each monitor setting in manual Table A-2 and reads the mode table the ROM selects (ATI 18h/19h). Switches 5-7 reach the ROM as 3C2h input bits 0-2 (copied to ATI 0Bh bits 5-7, 5A4A); reading them with bit 0 = SW5 and OFF = 1 (A10) gives MultiSync = 2, EGA = 6, RGB/composite = 4, TTL mono = 5, 25 kHz = 3, Compaq = 7. 37 checks, all pass:

| Monitor | Result (manual reference) |
| --- | --- |
| MultiSync | 23h 132x25 (1056x350), 33h 132x44 (1056x352), 27h/37h mono 132x25/132x44, 11h/12h/51h 640x480, 52h 94x29 = 752x410, 53h 100x40 = 800x562, 54h 100x42 = 800x602, 58h 80x33 = 640x462 text (App. E). The manual's "80 x 30" for modes 11h/12h is not what v4.03 does: it uses an 8x14 font, 80x34 |
| EGA, TTL mono | 132x25 and 132x44; 800-pixel modes not set up (Table 1, App. E "MultiSync only") |
| RGB | 23h/33h both 132x25 on a 200-line display (section 2.8: "132 x 25 color") |
| 25 kHz | 752x410 for 52h and 53h; no 132-column mode (Table 1 lists 752x410 and no 132 columns) |

Every selected table's column count equals its CRTC 01h + 1, and 0Bh bits 5-7 hold the monitor value after every mode set. Reversing the switch bit order (mutation) fails 10 checks.

**Dot clocks (A11).** The manual gives no clocks. The rev 1 board carries 48.771 and 54.000 MHz oscillators, and 48.771 / 3 = 16.257 MHz, the IBM EGA 640-dot clock. Fitted on mode 23h for the EGA and RGB monitors: misc clock 1 = 48.771 MHz, clock 3 (misc 1 + ATI 01h b6) = 54.000 MHz, sequencer register 1 bit 7 = divide by 2 (set in every 132-column and extended table), otherwise divide by 3; clock 0 = 14.318 MHz undivided. Out of sample, the same rule gives the manual's App. F rates: EGA mode 3 21.85 kHz / 59.7 Hz, TTL mono mode 7 18.43 kHz / 49.8 Hz and 132-column 18.47 kHz / 49.9 Hz (manual 18.432 kHz / 50 Hz), 25 kHz mode 52h 25.96 kHz, and every MultiSync mode within 15-31.5 kHz. Sequencer register 1 bit 7 is reserved on the IBM EGA, so the divide select is an ATI addition (inferred). The divide-by-3 for the standard clock and the meaning of seq 1 bit 7 need the gate array or the C&T datasheets to confirm.

**800x560 and 800x600 are not interlaced.** Their tables set CRTC 17h bit 2 (IBM EGA: vertical counter clocked every second horizontal retrace), so 281/301 counted lines are 562/602 scan lines at about 48/45 Hz at 28.1 kHz. No ATI register write distinguishes 53h/54h from 52h other than the clock bit and the 10h offset value.

### 5.12 RTL of the gate array

`src/ati_egaw_gate.sv` implements the gate-array functions the ROM relies on (implementation plan Phase 1a). The EGA chips, video memory, clocks and scan conversion are outside it. Ports: ISA I/O at transaction level, `ega_wr_block` (this write is trapped, so the EGA must not see it), `nmi` (level, high = asserted, released only by the re-arm pulse; the PC's NMI is edge-triggered) and `clk_sel2` (01h bit 6).

Behaviour beyond what 5.8-5.11 already state, all ASSUMPTION A12: index 08h is also updated by untrapped writes to 3B4h/3D4h, and indices 09h and 06h snoop the EGA's write-only sequencer (3C4h) and graphics-controller (3CEh) indices. The ROM reads 08h, 09h and 06h before it temporarily writes those index registers and restores them afterwards (265E/2679), which only works if the card keeps a copy. Indices 30h-FFh read 00h and ignore writes; ROM v4.03 accesses 31h and 4Eh once each (rom_sites.py), not on any path the checks run.

Results (`scripts/run_all.sh`; tools Verilator 5.054 and Yosys 0.72, the repository's pinned versions): lint clean with `-Wall`; formal prove and 5/5 covers (plans/formal_plan.md); Yosys synthesis 1555 cells, 388 flip-flops, no latches. With the RTL as the card (`--card rtl`), boot plus mode sets 3, 7 and 4 produce the same 1577-event log as the Python stub, and all 64 checks pass. Two RTL mutations are caught by the software regression: moving the trap enable to 00h bit 2 (6 failures) and dropping bit 4 of the port code (38 failures).

### 5.13 Full card in RTL and frame checks

`src/ati_ega_wonder.sv` is the card top: `ati_egaw_gate`, the IBM EGA model from [design/ibm_ega](../../ibm_ega/README.md) (reused unmodified) in place of the C&T 82C431-434 set (ASSUMPTION A14: register-compatible with the IBM EGA), and `ati_egaw_rom` (32 KB, CPU order, A13) answering C0000h-C7FFFh instead of the IBM ROM. A trapped write is held off the EGA's IOW for the whole strobe. Input Status 0 bits 0-3 carry switches 5-8.

**SW8 is Input Status 0 bit 3 (A15).** The ROM tests 3C2h bit 3 at four places (2502, 2F76, 30C0, 58C2). At 58C2 the bootstrap skips installing the NMI handler when it is 1, so the card stays a plain EGA: this is the manual's SW8 OFF ("identical to the IBM EGA"). The Python stub had always returned 0 there (SW8 ON). With the IBM EGA model the bit reads 1 (pull-ups, E4), which disabled SoftSense until the card top drove it.

`rom_run.py --card full` runs everything through the Verilated card: I/O 200h-3FFh, memory A0000h-BFFFFh (unicorn MMIO), 3DAh retrace from the real CRTC, NMI from the gate array; one clock per 16.257 MHz dot (48.771 / 3), INT 1Ah from card time. `scripts/check_frames.py` compares one complete displayed frame with an image rebuilt from the ROM font (8x14 at 644Ch, located by its glyphs), the ROM's mode table and IBM EGA text/planar rules. 10 checks, all pass:

| Test | Result |
| --- | --- |
| A: BIOS mode 3, 80x25 text written to B800h | 640x350 pixels equal |
| B: same screen after a CGA program (IBM PC BIOS mode 3 sequence, 39 writes, all trapped) | equals A: CGA text shown as 8x14 on the EGA monitor (manual section 1.0) |
| C: B with SW8 OFF | no traps; the CGA values reach the EGA CRTC and vertical sync is lost (no frame in 5 million dots) |
| D: BIOS mode 10h, four planes written through the Map Mask | 640x350 pixels equal |
| E: A, then `OUT 3D4h,AX` = 010Ch | two FIFO entries; data 01h is dropped as predicted from 4C82 (spec 5.10), frame equals A |
| F: A, then `OUT 3D4h,AX` = 280Ch | data replayed, start address 2800h, cleared buffer shown |

A card mutation that lets trapped writes reach the EGA passes A-D (the ROM's replay overwrites the raw values) but fails E with 213828 differing dots, so E is the check that covers the write block. Yosys synthesis of the card top, planes and ROMs black-boxed: 6152 cells, 1247 flip-flops, no latches. The 64 ROM/software checks of 5.9-5.11 also pass with `EGAW_CARD=full`, where every EGA read, the retrace timing GSDEMO1 measures and the NMI come from the RTL card (INT 1Ah calls now also advance card time, which GSDEMO1's 60 Hz measurement needs).

Limits: standard EGA clocks only (no 48.771/54 MHz generator, no sequencer divide select, A11), so the 132-column and MultiSync modes are not frame-checked; no monitor conversion (RGB interlace, TTL shades, composite); ROM code runs from the CPU's own copy, so ROM reads through the card are not exercised.

**Not yet determined:** which indices are hardware and which are plain storage. Several (0Ch-0Fh, 16h-17h, 18h-1Bh) behave like BIOS scratch RAM inside the gate array. The FIFO capture, the NMI generation and 01h/2Ch/2Eh must be hardware. No primary ATI register document has been found. Indices 02h, 04h, 06h, 07h and 09h are read or written at a few sites (rom_sites.py) and are not interpreted yet. 0Ah is the read-back of 03h (A9): the ROM never writes 0Ah, and every write to 03h is built from a read of 0Ah with bit 4 kept (3757, 37E3, 386F, 50B3, 4506 and others).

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
| A6 | SoftSense trap stub (rom_run.py --trap): program writes to 3B0h-3BFh/3D0h-3DFh are blocked, stored one byte per FIFO entry as (value, 10h OR port[3:0]), 2Ch = entries - 1, 6845 index writes latched into 08h, NMI after the instruction, 01h b0 1->0 empties the FIFO | Derived from how ROM v4.03 reads these indices; agrees with the ROM and CGA semantics for GSDEMO1 (5.9). Not checked against the gate array |
| A7 | A write to 3C1h is an attribute-controller data write (the ROM uses OUT 3C0h,AX) | Inferred from the ROM's access pattern; IBM EGA documentation not yet checked |
| A8 | Trap enable is ATI 00h bit 3, masked while 01h bit 2 (replay) is set; when enabled, every write to 3B0h-3BFh/3D0h-3DFh is trapped | Hardware rule gives the same result as the CS oracle in every run, with no ROM self-traps (5.10). Which ports and modes the real chip traps is unknown (5.10 open question) |
| A10 | DIP switches 5-7 are 3C2h input bits 0-2, bit 0 = SW5, OFF = 1 | Monitor-dependent mode tables match the manual for all five Table A-2 monitors (5.11); bit order checked by mutation |
| A11 | Dot clocks: misc clock 1 = 48.771 MHz, clock 3 (misc 1 + ATI 01h b6) = 54.000 MHz, sequencer 1 bit 7 = divide by 2 else by 3; clock 0 = 14.318 MHz | Fitted on two rows, confirmed by seven other rates against App. F (5.11). Not checked against the gate array or C&T datasheets |
| A12 | Gate-array snoops: 08h = last 6845 index (trapped index writes and untrapped 3B4h/3D4h writes), 09h = last 3C4h index, 06h = last 3CEh index | Needed by the ROM's save/restore of the EGA index registers (265E/2679); implemented in RTL (5.12). Not checked against the chip |
| A13 | The ATI ROM image is in CPU order (no address-line permutation on the board) | The dump boots from offset 0 with the signature at 30h-4Fh |
| A14 | The C&T 82C431-434 EGA set is register-compatible with the IBM EGA; the IBM EGA model stands in for it | No C&T datasheet; frame checks in standard modes pass (5.13) |
| A15 | DIP switch 8 (ATI enhanced features) is Input Status 0 bit 3, 1 = OFF | ROM skips the SoftSense install when it is 1 (58C2), matching manual App. A (5.13) |
| A9 | ATI 0Ah reads back 03h, as 2Eh reads back 01h | Every 03h write is read-modify-write through 0Ah; needed for Hercules graphics (5.10). Not checked against the chip |
