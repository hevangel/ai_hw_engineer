# Chip Designs

This directory contains the historical chip designs recreated and verified by the project. Each entry records the year in which the chip was first introduced and links to the design folder.

## Chip index

Sorted by first-introduced year; within a year, entries are grouped by company and then chip number. Dating conventions used in the Year column:

- `1970*` â€” the earliest located dated documentation or announcement, not a confirmed first-shipment date; each case is discussed in the [date provenance notes](#date-provenance-notes) below.
- `By 1978*` â€” located documentation proves availability no later than that year; the exact introduction year is unknown.
- Parenthesized qualifiers describe the kind of evidence behind the date (announcement, marketing material, availability evidence, manufacturer history).

| Year | Chip | Description | Design |
|---:|---|---|---|
| 1964 (announced 7 April 1964) | IBM System/360 | Family architecture: byte addressing, 24-bit addresses, 16 general registers, PSW, channel I/O; shared core implements 67 instructions including the fixed-point group, SS moves/compares/logical operations, translate, EXECUTE, SVC, the packed-decimal group and EDIT/EDIT AND MARK, with program interruptions 1/2/3/4/5/6/7/8/9/10/11, storage protection keys, operand and instruction-address exceptions and an external timer interruption | [ibm_system360](ibm_system360/) |
| 1970* (commercial; silicon 1969) | AMD Am9300 | Four-bit parallel-load/JK serial shift register; asynchronous master clear | [amd_am9300](amd_am9300/) |
| 1970* | AMD Am2501 | Four-bit binary synchronous up/down counter with preset and carry look-ahead | [amd_am2501](amd_am25xx/amd_am2501//) |
| 1970 | 74181 / SN74LS181 | 4-bit TTL arithmetic logic unit and function generator | [ttl_74xx](ttl_74xx/) |
| 1971* | AMD Am2505 | Four-by-two-bit Booth multiplier/partial-product slice; both logic polarities | [amd_am2505](amd_am25xx/amd_am2505//) |
| 1971* | AMD Am3101 | 16x4 asynchronous bipolar RAM; inverted open-collector outputs | [amd_am3101](amd_am3101/) |
| 1971 | Intel 4001 | 2048-bit mask-programmable ROM + 4-bit I/O port chip (MCS-4) | [intel_4001](intel_mcs4/intel_4001//) |
| 1971 | Intel 4002 | 320-bit RAM (256Ã—4 main + 16Ã—4 status) + 4-bit output port (MCS-4) | [intel_4002](intel_mcs4/intel_4002//) |
| 1971 | Intel 4003 | 10-bit serial-in/parallel-out shift-register I/O expander (MCS-4) | [intel_4003](intel_mcs4/intel_4003//) |
| 1971 | Intel 4004 | 4-bit microprocessor (MCS-4); authentic Busicom manual regression | [intel_4004](intel_mcs4/intel_4004//) |
| 1972 | Intel 8008 | 8-bit microprocessor (MCS-8); SCELBAL software regression | [intel_8008](intel_mcs8/intel_8008//) |
| 1973* | Intel 3205 | One-of-eight binary decoder with active-low outputs and three chip enables; MCS-8 chip-select and state decode | [intel_3205](intel_mcs8/intel_3205//) |
| 1973* | Intel 3404 | Six-bit latch as independent 4-bit and 2-bit inverting sections with separate write enables; MCS-8 address and flag latch | [intel_3404](intel_mcs8/intel_3404//) |
| 1974* | AMD Am9102 / Am9102A / Am9102B | 1024x1 asynchronous NMOS RAM; tri-state output and retained-power standby | [amd_am9102](amd_am9102/) |
| 1974* | AMD Am2600 | Single retriggerable monostable; five-input trigger network, dual active-low clears; RC-set pulse width abstracted to a reference clock | [amd_am26xx/members/am2600](amd_am26xx/members/am2600//) |
| 1974* | AMD Am2602 | Dual retriggerable resettable monostable; !I0 ∨ I1 trigger per channel | [amd_am26xx/members/am2602](amd_am26xx/members/am2602//) |
| 1974* | AMD Am26L02 | Low-power dual retriggerable resettable monostable; Am2602 truth table, 100 ns minimum pulse | [amd_am26xx/members/am26l02](amd_am26xx/members/am26l02//) |
| 1974* | AMD Am26S02 | Schottky dual retriggerable resettable monostable; contract fixed by the 1974 preliminary and 1978 final function tables | [amd_am26xx/members/am26s02](amd_am26xx/members/am26s02//) |
| 1974* | AMD Am26123 | Dual retriggerable resettable monostable, 74123-compatible !A && B trigger; output-stability latch grade | [amd_am26xx/members/am26123](amd_am26xx/members/am26123//) |
| 1974* | AMD Am2614 | Quad single-ended inverting line driver; two data inputs and a common strobe per pair | [amd_am26xx/members/am2614](amd_am26xx/members/am2614//) |
| 1974* | AMD Am2615 | Dual differential line receiver; per-receiver strobe and documented open-line fail-safe | [amd_am26xx/members/am2615](amd_am26xx/members/am2615//) |
| 1974* | AMD Am26S10 | Quad open-collector bus transceiver; inverting driver, always-active inverting receiver | [amd_am26xx/members/am26s10](amd_am26xx/members/am26s10//) |
| 1974* | AMD Am26S11 | Quad open-collector bus transceiver; non-inverting driver on the Am26S10 pin map | [amd_am26xx/members/am26s11](amd_am26xx/members/am26s11//) |
| 1974* | AMD Am26S12 | Quad open-collector bus transceiver; dual-enable AND, 2.0/1.4 V receiver hysteresis | [amd_am26xx/members/am26s12](amd_am26xx/members/am26s12//) |
| 1974* | AMD Am26S12A | Same transceiver at the revised 2.25/1.2 V receiver hysteresis grade; shared source with an explicit revision selection | [amd_am26xx/members/am26s12a](amd_am26xx/members/am26s12a//) |
| 1974 | Intel 8080 | 8-bit microprocessor; all 256 opcodes on a functional transaction bus, plus a native machine-cycle top | [intel_8080](intel_8080/) |
| 1974 (March announcement) | Motorola MC6800 | 8-bit microprocessor; full documented ISA (197 opcodes) passing an independent-oracle vector regression and 50 vendored hakanrw/mc6800 self-checking programs; formal bmc/prove/cover | [motorola_6800](motorola_6800/) |
| 1975 | AMD Am2901 | Four-bit ALU/register processor slice; documented Am2901A native clock phases and all 512 microinstructions | [amd_am2901](amd_am29xx/amd_am2901//) |
| 1975* (announcement) | AMD Am2902 | Four-group carry look-ahead generator; active-low P/G and hierarchical expansion | [amd_am2902](amd_am29xx/amd_am2902//) |
| 1975* (marketing) | AMD Am2909 | Four-bit microprogram sequencer; four-word return stack, separate register/direct buses and OR branching | [amd_am2909](amd_am29xx/amd_am2909//) |
| 1975* (Am9080A evidence) | AMD Am9080 / Am9080A | 8-bit processor; complete documented Am9080A instruction set and functional transaction bus | [amd_am9080](amd_am9080/) |
| 1975 | MOS Technology 6502 physical-bus variant | Documented NMOS ISA with pin/cycle timing for the Apple II revision-0 motherboard | [mos_6502_cycle](mos_6502_family/mos_6502/cycle//) |
| 1975 | MOS Technology 6502 | 8-bit microprocessor; functional and native bus engines, all opcode slots, independent timing and historical software regressions; silicon/board gates open | [mos_6502](mos_6502_family/mos_6502//) |
| 1975* (historically reported; primary launch unconfirmed) | MOS Technology 6507 | Thirteen-bit physical bus, native NMOS CPU, internal IRQ/NMI ties; package and historical software regressions | [mos_6507](mos_6507/) |
| By 1982* (preliminary datasheet; launch unconfirmed) | MOS Technology 6510 | Native NMOS CPU with integrated processor port and AEC drivers; digital and real-software gates pass, physical/reset discrepancies open | [mos_6510](mos_6510/) |
| By 1981* (preliminary datasheet; launch unconfirmed) | MOS Technology 6526 CIA | Ports, linked timers, serial, TOD/alarm and interrupts; assembled sampled CIA and eleven original KERNAL-backed Lorenz programs, Transactor read-loss profiles, original serial delay/load and 66 TOD software samples verified; physical revision qualification open | [mos_6526](mos_6526/) |
| 1975* | Intel 8251 / 8251A | Programmable synchronous/asynchronous serial interface (USART) | [intel_8251](intel_8251/) |
| 1975* / 1982* | Intel 8253 / 8254 | Three-channel programmable interval timers | [intel_8253_8254](intel_8253_8254/) |
| 1975* | Intel 8255 / 8255A | 24-line programmable peripheral interface | [intel_8255](intel_8255/) |
| By 1976* (KIM-1 manual; launch year unconfirmed) | MOS Technology 6530 RRIOT | Mask ROM, 64-byte RAM, ports and timer; both KIM-1 masks and original monitor regression | [mos_6530](mos_6530/) |
| 1976* (availability evidence) | AMD Am2911 | Four-bit microprogram sequencer; shared direct/register bus, four-word return stack | [amd_am2911](amd_am29xx/amd_am2911//) |
| 1976 | Intel 8048 / 8049 / 8035 / 8748 (MCS-48) | Parameterized 8-bit single-chip microcontroller (1K–2K ROM, 64–128B RAM, external `EA`/8035 program bus, `MOVX`, dual register banks, 8-level stack, timer/counter, `INT#`/`RETR`); lint on all 3 configs, formal BMC/cover (5/5), MCS-48 simulation, and Yosys synthesis (0 latches) | [intel_8048](intel_8048/) |
| 1976 | Intel 8085 | 8-bit microprocessor extending the 8080 with single +5V, on-chip clock (`X1/X2` ÷ 2), multiplexed `AD7:0` bus, `RIM`/`SIM`, `SID`/`SOD`, `TRAP`, and `RST 7.5/6.5/5.5`; formal BMC/prove/cover, native 8085 feature suite, `TST8080.COM` (654), `8080PRE.COM` (1,063), `CPUTEST.COM` (33.97M instructions) on native pins, and Yosys synthesis (0 latches) | [intel_8085](intel_8085/) |
| 1976 | Intel 8259 / 8259A | Eight-input programmable interrupt controller; manufacturer-based request-withdrawal regression | [intel_8259](intel_8259/) |
| 1976 | RCA CDP1802 (COSMAC) | 8-bit static CMOS register-oriented microprocessor (16 × 16-bit `R[0..15]`, selectable `P`/`X`, on-chip `DMA-IN`/`DMA-OUT`, `LOAD` mode, `Q`, `EF1..EF4`, interrupts); Verilator lint, SymbiYosys BMC/cover, lockstep oracle + COSMAC Elf Q-blink/DMA/INT sim, Yosys synthesis (0 `$dlatch`) | [rca_1802](rca_1802/) |
| 1976 (July launch) | Zilog Z80 | 8-bit microprocessor; 8080-compatible ISA plus alternate register file, IX/IY, bit and block instructions, three interrupt modes and DRAM refresh. The complete NMOS instruction set with MEMPTR and the Q latch matches the SingleStepTests/z80 corpus, bus transfers included. Interrupts, HALT refresh, a native M-cycle engine, formal and synthesis; internal T-states of the native engine are open | [zilog_z80](zilog_z80/) |
| 1977 (manufacturer history) | AMD Am9511 | Signed integer/native floating arithmetic, conversions and transcendental processing unit | [amd_am9511](amd_am9511/) |
| 1977* | AMD Am26LS31 | Quad differential RS-422 line driver; complementary 3-state pairs and OR-ed complementary enables | [amd_am26xx/members/am26ls31](amd_am26xx/members/am26ls31//) |
| 1977* | AMD Am26LS32 | Quad differential RS-422/RS-423 line receiver; ±200 mV over ±7 V, fail-safe open-line outputs | [amd_am26xx/members/am26ls32](amd_am26xx/members/am26ls32//) |
| 1977* | AMD Am26LS33 | Quad differential line receiver; the LS32 contract at ±500 mV over ±15 V | [amd_am26xx/members/am26ls33](amd_am26xx/members/am26ls33//) |
| 1978* | AMD Am26LS29 | Quad three-state single-ended RS-423 line driver; per-output slew-rate control | [amd_am26xx/members/am26ls29](amd_am26xx/members/am26ls29//) |
| 1978* | AMD Am26LS30 | Mode-switched dual differential RS-422 / quad single-ended RS-423 line driver; both published function tables verified | [amd_am26xx/members/am26ls30](amd_am26xx/members/am26ls30//) |
| 1979* (planned availability, AMD 1979 Designer's Guide) | AMD Am9513 / Am9513A | Programmable system timing controller with five 16-bit counters, FOUT and time of day. Sampled digital model with Am9513A Mode X. | [amd_am9513](amd_am9513/) |
| 1979 (manufacturer history) | AMD Am9512 | Stack-oriented floating-point processor: 32/64-bit add, subtract, multiply and divide, 16 commands, 8-bit host interface; exact-rational arithmetic regression, directed busy-bus checks and formal transport verification | [amd_am9512](amd_am9512/) |
| 1979* | AMD Am2616 | Quad MIL-188C and RS-232C line driver; mark-forcing per-driver inhibits | [amd_am26xx/members/am2616](amd_am26xx/members/am2616//) |
| 1979* | AMD Am2617 | Quad RS-232C line receiver; guaranteed thresholds and per-receiver response control | [amd_am26xx/members/am2617](amd_am26xx/members/am2617//) |
| 1979* | AMD Am26L123 | Low-power dual retriggerable resettable monostable; selection-guide-to-26123 contract composition | [amd_am26xx/members/am26l123](amd_am26xx/members/am26l123//) |
| 1977* (board use) | Apple II revision-0 support packages | 4116 RAM, ROM, 2513, TTL/bus interfaces and analog support; package years vary | [apple_ii_chips](apple_ii_chips/) |
| By 1977* (preliminary datasheet; launch unconfirmed) | MOS Technology 6522 VIA | Ports, input latches, handshake, timers and eight serial modes; sampled contract verified, NMOS timing open | [mos_6522](mos_6522/) |
| 1977* | Intel 8273 | HDLC/SDLC serial protocol controller; framing, NRZI, CRC, DMA and loop relay | [intel_8273](intel_8273/) |
| 1977* | Intel 8275 | DMA-fed programmable CRT controller; raster, attributes, cursor and light pen | [intel_8275](intel_8275/) |
| 1977* | Intel 8279 / 8279-5 | Programmable keyboard/display interface | [intel_8279](intel_8279/) |
| By 1978* (exact year unknown) | AMD Am2903 | Enhanced four-bit processor slice; expandable native RAM, multiply/divide/normalize, parity and sign extension | [amd_am2903](amd_am29xx/amd_am2903//) |
| By 1978* (advance information; exact launch year unknown) | AMD Am2904 | Micro/machine status registers, conditional tests, carry and shift control | [amd_am2904](amd_am29xx/amd_am2904//) |
| By 1978* (exact year unknown) | AMD Am2910 | Twelve-bit microprogram controller; five-level stack, loop counter and sixteen instructions | [amd_am2910](amd_am29xx/amd_am2910//) |
| By 1978* (exact year unknown) | AMD Am2913 | Eight-input priority interrupt expander with five output gates | [amd_am2913](amd_am29xx/amd_am2913//) |
| By 1978* (exact year unknown) | AMD Am2914 | Eight-level vectored interrupt controller; pulse capture, masks, thresholds and cascade | [amd_am2914](amd_am29xx/amd_am2914//) |
| By 1978* (exact year unknown) | AMD Am2918 | Quad D register with continuous Q and three-state Y outputs | [amd_am2918](amd_am29xx/amd_am2918//) |
| By 1978* (public announcement; exact shipment unknown) | AMD Am9517 | Four-channel multimode DMA, memory copy/fill and cascade expansion | [amd_am9517](amd_am9517/) |
| 1980 | AMD Am9518 | NBS/DES data ciphering processor; ECB/CBC/8-bit-CFB, master/slave/key ports, E/D/master key registers, IV registers and per-byte key parity | [amd_am9518](amd_am9518/) |
| 1978 | Intel 8086 | 16-bit microprocessor; complete documented ISA and native digital BIU with independent physical-chip tests | [intel_8086](intel_8086_8088/intel_8086/) |
| 1979 | Intel 8088 | 8-bit-bus 16-bit microprocessor; shared 8086 execution unit behind a four-byte byte-fetch BIU with independent physical-8088 tests | [intel_8088](intel_8086_8088/intel_8088/) |
| 1978 | Motorola MC6809 | 8-bit microprocessor; full documented ISA (pages 1/2/3, indexed postbyte indirection, TFR/EXG, MUL, long branches, FIRQ/CWAI/SYNC) passing the hardware-validated reyco2000 functional and interrupt suites; formal bmc/prove/cover | [motorola_6809](motorola_6809/) |
| 1979* | TI SN76489AN | Programmable sound generator: three tone channels, noise and per-channel attenuation; used by the Sega SG-1000 | [ti_sn76489](ti_sn76489/) |
| 1979 (September announcement) | Motorola MC68000 | Work in progress: 16/32-bit processor core implemented against the SingleStepTests 680x0 suite; **1,000,058 / 1,000,060 vectors pass (99.9998%, 123 / 124 opcode files 100%)** with iterative 32-cycle divider and Verilator lint clean; remaining 2 diffs are corrupted upstream `ASL.b` records (`op=e502`); Yosys `synth` refactor, formal and real-software regression remain open | [motorola_68000](motorola_68000/) |
| 1979* (family) | Intel 8237 / 8237A | Four-channel programmable DMA controller; original IBM PC BIOS integration | [intel_8237](intel_8237/) |
| 1980 | Intel 8051 / 8031 / 8052 (MCS-51) | Parameterized 8-bit Harvard microcontroller (128–256B IRAM, external 16-bit program/data buses, Boolean bit-addressable ALU, SFR map incl. 8052 Timer 2 SFRs, Timers 0/1 Modes 0–2, UART, two-level interrupts); lint (8051/8052), formal BMC/cover (4/4), MCS-51 simulation, and Yosys synthesis (0 latches) | [intel_8051](intel_8051/) |
| 1980 | Intel 8087 | Architectural numeric coprocessor core; 80-bit stack, original ESC instructions and transactional memory interface | [intel_8087](intel_8087/) |
| 1980* / 1982* | Intel 8272 / 8272A | Four-drive decoded-media floppy controller; FM/MFM/CRC helpers and original IBM PC BIOS/DMA regression | [intel_8272](intel_8272/) |
| By 1981* (data-book evidence; launch unconfirmed) | Motorola MC146818 | Real-time clock plus 64-byte CMOS RAM (the IBM PC AT RT/CMOS): BCD/binary calendar with leap years and daylight saving, alarm with don't-care codes, periodic interrupt/SQW, update cycle, RESET/PS pins, multiplexed Motorola bus; data-sheet reference model in lockstep (directed, 32 random seeds), IBM AT BIOS port 70h/71h sequences, formal, mutation check and synthesis | [motorola_mc146818](motorola_mc146818/) |
| 1981* (43201/43202/43203 data sheets dated February 1981; 43204/43205 preliminary data sheet March 1983) | Intel iAPX 432 family (43201, 43202, 43203, 43204, 43205) | Specifications written, 43204 and 43205 in RTL with their pads and working together in simulation, but without an independent oracle and the 43205 without three functions, no RTL for the processors: object-based, capability-addressed 32-bit GDP, Interface Processor, fault-tolerant BIU and MCU; Release 3.2 GDP selected pending source audit | [intel_iapx432](intel_iapx432/) |
| 1981* (with the TI-99/4A) | TI TMS9918A | Video display processor: four modes, 32 sprites, 16 KiB VRAM port; used by the Sega SG-1000 | [ti_tms9918a](ti_tms9918a/) |
| 1982 | Intel 80286 | Work in progress: 24-bit CPU core with real and protected mode, physical-capture and PCE-286 oracle replays and IBM AT BIOS runs; see its README for what remains open | [intel_80286](intel_80286/) |
| 1982 | Motorola MC68010 | Work in progress: virtual-memory 68k CPU extending the MC68000 core with `VBR`, `SFC`/`DFC`, `MOVEC`, `MOVES`, `RTD`, unprivileged `MOVE from CCR`, privileged `MOVE from SR`, `BKPT`, Format `$0` exception stack frames, and `RTE` Format Error (vector 14); 14/14 directed Verilator checks, lint and Yosys hierarchy check pass | [motorola_68010](motorola_68010/) |
| By 1982* (catalog evidence; launch year unconfirmed) | MOS Technology 6532 RIOT | 128-byte RAM, two eight-bit ports, interval timer and PA7 edge interrupts | [mos_6532](mos_6532/) |
| 1982* (fitted to the 1982 Commodore 64; chip launch unconfirmed) | Commodore 906114-01 PLA (82S100) | C64 address decoder: RAM/ROM/I/O/color-RAM/cartridge selects for CPU and VIC cycles; all 65,536 input words checked against unchanged VICE memory tables, formal, nine mutants, synthesis; boots the original C64 ROMs cycle-exact against VICE | [commodore_906114](commodore_906114/) |
| 1983 | Apple IIe MMU (341-0266) | Firmware-validated memory mapper: main/aux/bank-switched RAM selection, soft switches, ROM decode and multiplexed DRAM address | [apple_iie_mmu](apple_iie_mmu/) |
| 1983 | Apple IIe IOU (341-0267) | Firmware-validated video machine: read/write video switches, display scanner and interleaved display-address fold, video-mode soft switches, keyboard strobe/auto-repeat, annunciator/speaker/cassette outputs | [apple_iie_iou](apple_iie_iou/) |
| 1983 | Apple IIe timing PAL (PAL16R8) | Apple-programmed timing generator: Ï†0/Ï†1 CPU clocks, asymmetric Q3 strobe, PRAS'/PCAS' DRAM strobes with CAS gating, LDPS' video load and the 7 MHz dot clock | [apple_iie_pal](apple_iie_pal/) |
| 1983 | Ricoh RP2A03 / RP2A07 | NES CPU: native NMOS 6502 with decimal disabled, APU (pulse, triangle, noise, DMC, frame sequencer), OAM/DMC DMA, controller I/O; NTSC and PAL; independent CPU vectors, nestest and blargg test ROMs | [ricoh_2a03](ricoh_2a03/) |
| 1983 | Ricoh RP2C02 / RP2C07 | NES PPU: dot-level background pipeline, sprite evaluation with the overflow bug, sprite-0 hit, scroll registers, vblank/NMI races; NTSC and PAL; reference-renderer frame compare and blargg PPU test ROMs | [ricoh_2c02](ricoh_2c02/) |
| By February 1983* (data sheet; 1982 launch unconfirmed) | Intel 80287 | 80286 numeric processor extension (M1, architectural): the shared x87 controller as VARIANT 1 with FSETPM protected-mode pointers, FSTSW AX, ERROR# reporting and no-op FENI/FDISI; 246,934 checks including the host-x87 arithmetic oracle and Intel ARRSUM software; native PEREQ/PEACK# interface planned | [intel_80287](intel_80287/) |
| By 1983* (keyboard-controller ROM dated 1983; launch unconfirmed) | Intel 8042 (UPI-42) | Universal Peripheral Interface microcontroller (MCS-48 family): 2K ROM, 128-byte RAM, timer, ports and host data/status buffers; core matches an independent manual-derived model on directed, random and IBM PC AT keyboard-controller firmware runs; formal proof and synthesis; the IBM 1503033 ROM is only partly public | [intel_8042](intel_mcs48/intel_8042/) |
| By 1983* (dated manufacturer description; launch unconfirmed) | MOS Technology 6560 / 6561 VIC | VIC-20 video/sound; complete digital chip (registers, PAL/NTSC raster/interlace, fetch/pixels, light pen, sound) matches MAME per clock and boots original VIC-20 firmware; analog outputs/POT conversion and physical validation pending | [mos_6560](mos_6560/) |
| By 1983* (dated manufacturer description; launch unconfirmed) | MOS Technology 6567 / 6569 VIC-II | C64 video controller; dot-level digital chip for 6569, 6567R8, 6567R56A, 8565 and 8562 matches MAME per fetch, bus cycle and pixel; original C64 software and physical validation pending | [mos_6567](mos_6567/) |
| By 1983* (dated manufacturer description; launch unconfirmed) | MOS Technology 6581 / 8580 SID | C64 sound; digital core (oscillators, noise, envelopes, sync/ring, OSC3/ENV3/POT, bus latch) matches reSIDfp per clock for both models; analog DAC/filter stage and original software pending | [mos_6581](mos_6581/) |
| 1983 | Apple IIe MMU (341-0266) | Full-custom memory mapper: main/aux/bank-switched RAM selection, soft switches, ROM decode and multiplexed DRAM address | [apple_iie_mmu](apple_iie_mmu/) |
| 1983 | Apple IIe IOU (341-0267) | Full-custom video machine: display scanner and interleaved display-address fold, video-mode soft switches, keyboard strobe/auto-repeat, annunciator/speaker/cassette outputs | [apple_iie_iou](apple_iie_iou/) |
| 1983 | Apple IIe timing PAL (PAL16R8) | Apple-programmed timing generator: φ0/φ1 CPU clocks, asymmetric Q3 strobe, PRAS'/PCAS' DRAM strobes with CAS gating, LDPS' video load and the 7 MHz dot clock | [apple_iie_pal](apple_iie_pal/) |
| 1985 (October) | Intel 80386DX | Work in progress: 32-bit CPU core with real, protected (including task switching), paged and V86 operation, debug breakpoints and single step, and LOADALL. The 32-bit bus unit supports BS16# and NA#, and an 80387 is driven through the native protocol (PEREQ, BUSY#, ERROR#, #MF); a prefetch queue pipelines code reads across transactions. 1,758,690 of 1,758,699 physical-386EX real-mode captures replay (9 waived, 0 open). DOS, JEMM386, DPMI, Lua (80387), #MF and debug (ring 0, ring 3, V86) software runs in lockstep against a Bochs trace: 537.7M instructions over 17 scenarios, 0 mismatches | [intel_80386dx](intel_80386/intel_80386dx/) |
| By 1986* (bibliographic evidence; launch unconfirmed) | MOS Technology 8520 CIA | Amiga peripheral controller: 6526 core with binary 24-bit TOD event counter and 8520 timer/interrupt timing; matches MAME except nine classified residuals; Amiga software pending | [mos_8520](mos_8520/) |
| 1984 (announced 10 September 1984) | IBM Enhanced Graphics Adapter (EGA) | ISA display card and its five LSI devices (CRTC, sequencer, two graphics controllers, attribute controller), 256 KB planes, BIOS ROM 6277356 at C0000h; matches an independent technical-reference model on directed, random, all 23 BIOS mode-table entries and BIOS font-load/mode-set replays (modes 3, 3*, 7) pixel for pixel; formal, mutation, synthesis | [ibm_ega](ibm_ega/) |
| 1984 | Philips SAA1099 | 6-voice stereo Programmable Sound Generator (C/MS / Game Blaster / SB 1.0): 6 tone channels, 2 LFSR noise generators, 2 hardware envelope generators; 1,200-sample stereo lockstep vs independent oracle, formal bmc/prove/cover, Yosys synthesis | [philips_saa1099](philips_saa1099/) |
| 1984 | WDC W65C816S | 16-bit 6502 extension: run-time 8/16-bit registers, relocatable direct page, 24-bit banks, block moves, emulation mode; every bus cycle matches SingleStepTests (5.08 million records) | [wdc_65c816](wdc_65c816/) |
| 1984 | Motorola MC68020 | Work in progress: first full 32-bit 68k CPU extending the MC68010 core with a 32-bit address bus, `SR.M`/`MSP`/`ISP`/`USP`, `CACR`/`CAAR`/`MSP`/`ISP` in `MOVEC`, scaled indexing (`*1`/`*2`/`*4`/`*8`), `Bcc.L`/`BRA.L`/`BSR.L`, `EXTB.L`, `LINK.L`, and 32/64-bit `MULU.L`/`MULS.L`/`DIVU.L`/`DIVS.L`; 12/12 directed Verilator checks, lint and Yosys hierarchy check pass | [motorola_68020](motorola_68020/) |
| 1985* (advanced information; final datasheet December 1987) | AMD Am29331 | 16-bit microprogram sequencer: 64 high-level instructions, 33-deep stack with modulo-64 pointer, interrupts with automatic return push, FC/C̄IN traps, breakpoint comparator and master/slave ERROR checking; all 64 opcodes against AMD Tables 1/2, Figure 3/4–7 flows, formal BMC/PDR/cover | [amd_am29331](amd_am29xxx/members/am29331/) |
| 1985* (advanced information) | AMD Am29323 | 32 × 32 multiplier with 67-bit accumulator: PASS/ACCUMULATE/SHIFT-AND-ACCUMULATE, dual input registers, format adjust and rounding, mixed TC/unsigned modes, byte parity and master/slave checking; FA-slice geometry from the format figures, formal BMC/PDR/cover | [amd_am29323](amd_am29xxx/members/am29323/) |
| 1985* (advanced information; full datasheet in the 1988 data book) | AMD Am29325 | 32-bit ECL floating-point processor: eight operations (R±S, R×S, 2−S, INT↔FP, IEEE↔DEC) over IEEE and DEC formats, four rounding modes with the DEC ties-to-larger-magnitude rule, six status flags with flush-to-zero and saturation bounds, projective/affine infinity modes, three I/O datapath modes with falling-edge holding registers; oracle check-table of the manual's worked examples plus independent float verification, 16,389-vector lockstep, formal BMC depth 20/cover | [amd_am29325](amd_am29xxx/members/am29325/) |
| 1985* (advanced information; final datasheet Amendment 10, 1988) | AMD Am29334 | 64 × 18 dual-access four-port register file: per-byte write enables, on-chip read/write address multiplexer with read-during-write transparency, transparent output latches, three-state ports; asynchronous latch-based model, formal BMC/PDR/cover | [amd_am29334](amd_am29xxx/members/am29334/) |
| 1985 (introduced 1 November 1985) | Xilinx XC2064 | First FPGA (Logic Cell Array), complete chip: configuration controller in all five modes with length-count start-up and daisy chain, 160 x 71 configuration memory, 64 CLBs, 58 IOBs and the programmable interconnect (switch matrices, PIPs, Long Lines, direct connections, GCLK/ACLK buffers) configured from it; XACT TEST1 loads bit-exactly, decodes and routes in agreement with its XACT design, ten XACT bitstreams resolve all 442 interconnect sinks as an independent reference does, and placed-and-routed designs run correctly from the pins | [xc2064](xilinx_xc2000/xc2064/) |
| 1985 | Yamaha YM3812 (OPL2) | 9-channel / 18-operator 2-op FM synthesizer and companion YM3014B floating-point DAC profile: 4 waveforms, dual timers (80/320 µs), AM/VIB LFOs, CSM, 5-voice rhythm percussion with 23-bit LFSR noise; 2,200-sample lockstep vs independent manual oracle, AdLib timer detection, formal bmc/prove/cover, Yosys synthesis | [yamaha_ym3812](yamaha_ym3812/) |
| 1985 (May 1985, MicroVAX II / KA630-AA) | DEC MicroVAX 78032 (DC333) | First single-chip 32-bit VAX microprocessor (MicroVAX subset): all 21 VAX addressing modes, 8-byte prefetch queue, 512-byte 2-level P0/P1/S0 MMU with 8-entry TB, 16-entry protection table, SCB exceptions/interrupts/SWI, SCB 0xC8 emulation trap, and dec_78132 FPU integration; 218/218 SIMH /usr/bin/vax differential + software + wait-state tests, 6/6 SBY formal proofs/covers, Yosys synthesis | [microvax_78032](dec_vax/microvax_78032/) |
| 1985 (May 1985, MicroVAX II / KA630-AA) | DEC MicroVAX 78132 (DC337) | Companion VAX floating-point accelerator for MicroVAX 78032: middle-endian F_floating, D_floating, and G_floating arithmetic, round-half-away-from-zero, conversions, EMODF/D/G, and signed 32-bit integer MULL/DIVL/EMUL/EDIV; 429/429 bit-exact SIMH /usr/bin/vax differential vectors, 4/4 SBY formal proofs/covers, Yosys synthesis | [microvax_78132](dec_vax/microvax_78132/) |
| 1985* (per ATI's 1988 README; earliest dated ATI file April 1986) | ATI Graphics Solution (CW16800-A, CW16800-B Plus, 18700 GS-SC) | ATI's first product line: ISA display card emulating MDA, Hercules, CGA and Plantronics ColorPlus, with ATI 640x200x16 (colour and 640x400 mono emulation) and 132-column text; one RTL with a VARIANT parameter for the three chips; register map recovered from ATI's GSDEMO1.C and MS.COM; 6845 CRTC, 64 KB VRAM; whole frames match an independent model in every mode of every variant, ATI's GSDEMO1 and MultiSwitch run on an 8086 and checked pixel for pixel; formal, mutation, synthesis | [ati/graphics_solution](ati/graphics_solution/) |
| 1987 (Wikipedia; VCF thread says March 1987; ATI manual copyright 1987, edition of January 1988) | ATI EGA Wonder | ISA EGA card (Chips & Technologies EGA set + ATI gate array) that also emulates CGA, MDA and Hercules, with 132-column text and 800x560/752x410/640x480 modes on MultiSync monitors. full card in RTL (ATI gate array with SoftSense trap FIFO and NMI, IBM EGA model, ATI BIOS v4.03); standard-mode frames pixel-checked and 64 ROM/software checks pass on it; extended clocks and monitor conversion not yet modelled | [ati/ega_wonder](ati/ega_wonder/) |
| 1988 (manual July 1988; BIOS V3-1.02 dated 11 November 1988) | ATI VGA Wonder | ISA Super VGA card on the ATI 18800. 18800 card in RTL around the IBM VGA core, with 512 KB, 256-colour, 800x600, 1024x768 interlaced, CGA/Hercules graphics and bus mouse; frames pixel-checked with the ATI BIOS; ATI DOS utilities run; no Windows software or real-card comparison | [ati/vga_wonder](ati/vga_wonder/) |
| 1990 (DOS Days, citing InfoWorld June 1990) | ATI VGA Wonder+ | ISA Super VGA card on the ATI 28800 with up to 1 MB. 28800-5 card in RTL, frames pixel-checked with ATI BIOSes up to 1024x768x256; ATI DOS utilities run; no Windows software or real-card comparison | [ati/vga_wonder_plus](ati/vga_wonder_plus/) |
| 1988* (advance information) | AMD Am29338 | 32-bit byte queue: 128-byte parity ring FIFO, 1–4 bytes queued and 1–16 dequeued per cycle, BSW byte reorder, LSB-aligned output window, RXMIT retransmit, POS cascade quadrants and count statuses; lockstep oracle and formal BMC/PDR/cover | [amd_am29338](amd_am29xxx/members/am29338/) |
| 1987 (Publication # 08546 Rev B, June 1987) | AMD Am29337 | 16-bit cascadable bounds checker: two limit registers (active-HIGH ENL/ENU loads), signed/unsigned comparators, carry-relaxed CO_L/CO_U cascade semantics (Table 1), OOB = ¬(CO_L·CO_U) with the sixteen Table 2 region rows including the impossible combination; render-verified tables-as-contract oracle with a two-slice 32-bit cascade check against true comparisons, 31,032-comparison lockstep, formal BMC/induction/cover | [amd_am29337](amd_am29xxx/members/am29337/) |
| 1986* (advanced information) | AMD Am29520/29521 | multilevel pipeline registers: four 8-bit registers as a dual 2-level pipeline or single 4-level push-only stack, two-bit instruction (I=0 4-level push A1←D←A2←B1←B2, I=1 B-first-level load, I=2 A-first-level load, I=3 hold) with the '9520 move-vs-'9521 overwrite difference, S1/S0-multiplexed 8-bit three-state output; HSP9520/9521-Table-1-as-contract oracle, 3,037-vector lockstep per variant, formal BMC/induction/cover on both | [amd_am29520](amd_am29xxx/members/am29520/) |
| 1986* (advanced information; final CMOS datasheet January 1988) | AMD Am29509 | 12 x 12-bit multiplier/accumulator: 24-bit product zero-filled or sign-extended to the 27-bit accumulator (XTP+MSP+LSP), registered TC/RND/ACC/SUB-ADD control (CLKX|CLKY OR-gate clock), LOAD/ADD/SUBTRACT/PRELOAD functions, per-section dual-function LEx/OEx preload/output-enable pins on the bidirectional P ports; oracle check-table with exact integer verification, 4,132-vector lockstep, formal BMC/induction/cover | [amd_am29509](amd_am29xxx/members/am29509/) |
| 1986 (PRELIMINARY, 1986 Am29500 Family Handbook, Order # 03563C) | AMD Am29510 | 16 x 16-bit multiplier/accumulator: registered TC/RND/ACC/SUB-ADD, 35-bit accumulator (XTP+MSP+LSP) with LOAD/ADD/SUBTRACT/PRELOAD, accumulator − product subtract direction; exact-integer oracle, lockstep, formal BMC/induction/cover | [amd_am29510](amd_am29xxx/members/am29510/) |
| 1986 (Array Processing and DSP Handbook, Order # 07593A) | AMD Am29524 | dual 7-deep / single 14-deep 8-bit pipeline register with 16:1 output multiplexer (incl. Zero) and three-state OE#; shared parameterized core with Am29525, lockstep and formal BMC/induction/cover | [amd_am29524](amd_am29xxx/members/am29524/) |
| 1986 (Array Processing and DSP Handbook, Order # 07593A) | AMD Am29525 | dual 8-deep / single 16-deep 8-bit pipeline register exposing all 16 registers on the 16:1 output multiplexer; Am29524 core variant | [amd_am29525](amd_am29xxx/members/am29525/) |
| 1985 (Bipolar Microprocessor Logic and Interface Data Book, Order # 05404) | AMD Am29526 | 2,048 x 8 sine generator, MS byte of Q15 −sin(Aπ/2048) with E1#/E2/E3 three-state gating; independent math oracle over all addresses, datasheet header-swap erratum ledger | [amd_am29526](amd_am29xxx/members/am29526/) |
| 1985 (Bipolar Microprocessor Logic and Interface Data Book, Order # 05404) | AMD Am29527 | 2,048 x 8 sine generator, LS byte of Q15 −sin(Aπ/2048); Am29526 core variant | [amd_am29527](amd_am29xxx/members/am29527/) |
| 1985 (Bipolar Microprocessor Logic and Interface Data Book, Order # 05404) | AMD Am29528 | 2,048 x 8 cosine generator, MS byte of Q15 −cos(Aπ/2048); Am29526 core variant | [amd_am29528](amd_am29xxx/members/am29528/) |
| 1985 (Bipolar Microprocessor Logic and Interface Data Book, Order # 05404) | AMD Am29529 | 2,048 x 8 cosine generator, LS byte of Q15 −cos(Aπ/2048); Am29526 core variant | [amd_am29529](amd_am29xxx/members/am29529/) |
| 1985* (Bipolar Microprocessor Logic and Interface Data Book, Order # 03567C; exact introduction date unestablished) | AMD Am29540 | programmable FFT address sequencer (2–65,536 points): radix-2/4, DIT/DIF, in-place/non-in-place, Bergland real-valued-input, coefficient and shading addresses, IT/FFT COMP and KNZ flags; Python oracle, closed-loop FFT lockstep, formal BMC/induction/cover | [amd_am29540](amd_am29xxx/members/am29540/) |
| 1987 (Am29332 Instruction Manual © 1987; datasheet Amendment 10, 1988) | AMD Am29332 | 32-bit non-cascadable ALU: 124-instruction set over byte-aligned and variable-field operands, 64-in/32-out funnel shifter, priority encoder, mask generator, modified-Booth multiply and nonrestoring divide steps over the Q register, two-cycle BCD arithmetic with nibble carries, interruptible 32-bit status register, byte parity and master/slave checking; all 124 opcodes against the manual's worked traces, independent arithmetic oracle, formal BMC/induction/cover | [amd_am29332](amd_am29xxx/members/am29332/) |
| 1986* (preliminary, September 1986) | AMD Am29434 | ECL 64 × 18 four-port dual-access register file; same documented function as the Am29334, shares its RTL and suite | [amd_am29434](amd_am29xxx/members/am29434/) |
| 1986 (silicon; 1987 Sun-4 launch) | Fujitsu MB86900 | First SPARC V7 32-bit RISC integer unit: 7 register windows (120 regs), big-endian ASI transaction bus, delay-slot/annul control, `MULSCC` step, tagged add/sub, traps/interrupts; 16-scenario differential oracle suite (273 retired steps), Verilator 5.020 lint clean | [mb86900](sun_sparc/mb86900/) |
| 1987 (announced 2 April 1987) | IBM PS/2 Display Adapter (ISA VGA) | ISA VGA card: VGA gate-array function (CRTC, sequencer, graphics and attribute controllers), 256 KB in four maps, 256 x 18-bit video DAC, 46E8h/POS 102h enable, BIOS ROM 10/27/86 at C0000h; matches an independent technical-reference model on directed, random and all 28 BIOS mode-table entries (22 against IBM's timing figures), and on the ROM's own POST and INT 10h mode 3/12h/13h executed in Unicorn, pixel for pixel; formal, mutation, synthesis | [ibm_vga](ibm_vga/) |
| 1987 | AdLib Music Synthesizer Card | 8-bit ISA OPL2 sound card integrating `yamaha_ym3812`, 10-bit ISA I/O decode (`388h`–`389h`, `!AEN`), `OSC` 14.31818 MHz ÷ 4 divider, `RESET DRV` bridge, and YM3014B DAC outputs; ISA isolation, DOS AdLib detection, 2,200-sample lockstep vs oracle, formal bmc/prove/cover, Yosys synthesis | [adlib_msc](adlib_msc/) |
| 1987 | Motorola MC68030 | Work in progress: enhanced 32-bit 68k CPU extending the MC68020 core with on-chip PMMU registers (`TC`, `SRP`, `CRP`, `TT0`, `TT1`, `MMUSR`), privileged `PMOVE` and `PFLUSHA`, and data-cache `CACR` control bits; 11/11 directed Verilator checks, lint and Yosys hierarchy check pass | [motorola_68030](motorola_68030/) |
| 1994 | Motorola MC68060 | Work in progress: 32-bit 68k CPU extending the MC68040 core with `PCR`/`BUSCR` `MOVEC` registers, removed `CAAR`/`MSP`/`ISP`/`MMUSR`, privileged `PLPAR`/`PLPAW`, and `LPSTOP`; 10/10 directed Verilator checks, lint and Yosys hierarchy check pass | [motorola_68060](motorola_68060/) |
| 1987 | Intel 80387DX | IEEE 754 numeric processor extension (M1, architectural): the shared x87 controller as VARIANT 2 (SNaN/QNaN, unsupported formats, FUCOM, FPREM1, stack fault, 32-bit images) matches the host x87 bit-exactly on 4,140,084 differential cases; FSIN/FCOS/FSINCOS and full-range transcendentals within 8 ULP on 180,024 cases; 386 coprocessor bus planned | [intel_80387dx](intel_80387/intel_80387dx/) |
| 1987 (DTJ No. 7, August 1988) | DEC CVAX 78034 (`DC341` / `DC580`) | 32-bit CMOS VAX microprocessor (KA655 / MicroVAX 3900): 1 KB 2-way physical write-through I/D cache (`CADR`/`MSER`), 28-entry TB, 12-byte prefetch queue, native `CMPC3`/`CMPC5`/`LOCC`/`SKPC`/`SCANC`/`SPANC` strings, coupled `dec_78134` CFPA, `SID=0x0A00_0006`; 220/220 SIMH VAX V3.8-1 diff PASS, 8/8 SBY formal PASS, Yosys 131,765 cells | [dec_78034](dec_cvax/dec_78034/) |
| 1987 (DTJ No. 7, August 1988) | DEC CFPA 78134 (`DC513` / `DC581`) | CMOS VAX floating-point accelerator paired with CVAX 78034: F/D/G floating-point and integer multiply/divide with 4-cycle radix-16 multiply and 32-cycle radix-4 divide; 429/429 SIMH VAX V3.8-1 exact matches (`max_mul_cyc=6`, `max_div_cyc=35`), 4/4 SBY formal PASS, Yosys 28,711 cells | [dec_78134](dec_cvax/dec_78134/) |
| 1987 | DEC CVAX Clock (`DC509` / `78135-GA`) | 4-phase CMOS-1 clock generator and synchronizer for CVAX CPU, CFPA, support chips, and MOS/TTL board clocks with reset stretch and `err`/`rdy` synchronizers; Verilator `-Wall` 0 warnings, SBY `prove`+`cover` (6/6) PASS, 1,182/1,182 exact Python oracle cycles, Yosys 42 cells (14 FFs) | [dec_dc509](dec_cvax/dec_dc509/) |
| 1987 | DEC SSC (`DC511` / `DC551`, `78322-GA` / `78332-GA`) | CVAX System Support Chip: 1 KB-aligned relocatable `SSCBR`, `SSCCR`, `CDAL_BTO`, 4-bit LED, dual 32-bit interval timers, `AD0`/`AD1` comparators, 1 KB byte-enabled NVRAM, console UART/`TODR`; Verilator `-Wall` 0 warnings, SBY BMC+cover (10/10) PASS, 41/41 SIMH KA655 checks + directed PASS, Yosys 24,523 cells (8,583 FFs) | [dec_ssc](dec_cvax/dec_ssc/) |
| 1987 | DEC CMCTL (`DC357` / `DC557`, `78588-GA`) | CVAX DRAM Memory Controller: `CMCNF0..15` sizing (`NUM_BANKS` param), `CMERR` W1C, `CMCSR` diagnostic check-bit override, 39-bit (32+7) Hamming SEC-DED ECC with SBE correction/CRD IRQ and DBE partial-byte RMW abort; Verilator `-Wall` 0 warnings, SBY exhaustive ECC prove+cover (4/4) & BMC+cover (6/6) PASS, 56/56 SIMH(16m/64m)+ECC oracle + 3,900 SBE / 500 DBE stress PASS, Yosys 1,342 cells (211 FFs) | [dec_cmctl](dec_cvax/dec_cmctl/) |
| 1987 | DEC CQBIC (`DC527` / `78711-GA`) | CVAX Q22-Bus Interface Chip: `SCR`/`DSER`/`QBEAR`/`DEAR`/`QBMBR`/`IPCR`, `QBMBR` map-window RAM aliasing, Q22 I/O & memory forwarding with `QNXM`, 3-state scatter-gather DMA FSM (`LMEAE`/valid bit checks), `BR7`–`BR4` priority encoder; Verilator `-Wall` 0 warnings, SBY BMC+cover (7/7) PASS, 15/15 SIMH KA655 checks + Q22/DMA/IRQ directed PASS, Yosys 1,297 cells (178 FFs) | [dec_cqbic](dec_cvax/dec_cqbic/) |
| 1988 | Intel 80386SX | Work in progress: the shared 386 core behind the 16-bit bus unit and 24-bit address; DOS, protected-mode, 80387 and debug software run at the pins in lockstep against a Bochs trace, with the native 387 protocol and cross-transaction pipelining | [intel_80386sx](intel_80386/intel_80386sx/) |
| By November 1988* (data sheet 240225-002) | Intel 80387SX | Implemented: the 80387 architecture behind the 16-bit 386SX coprocessor bus; lockstep-verified through the 386SX pins (80.6M instructions, 0 mismatches) | [intel_80387sx](intel_80387/intel_80387sx/) |
| By August 1988* (handbook 240017-002) | Intel 82230 / 82231 | AT-compatible two-chip support set: 82230 (82284/82288 clock/ready/bus decode, dual cascaded `intel_8259`, RTC/CMOS `70h/71h` with NMI mask, 80287 `IRQ13`/`F0h` latch) and 82231 (`intel_8253_8254` `IS_8254=1`, dual cascaded `intel_8237`, DMA page regs `80h–8Fh`, Port `61h` speaker gate & refresh toggle); lint, formal bmc/cover, integration sim, Yosys synthesis (0 `$dlatch`) | [intel_at_chipset](intel_at_chipset/) |
| 1988* (advance information, 1988 Data Book) | AMD Am29C325 | CMOS 32-bit floating-point processor: pin- and function-compatible low-power CMOS counterpart of the Am29325; shares `am29325` RTL and verification suite | [amd_am29c325](amd_am29xxx/members/am29c325/) |
| 1987 (Publication # 09418 Rev B, November 1987) | AMD Am29C327 | CMOS double-precision floating-point processor: IEEE SP/DP (gradual underflow/TRP/SU/SAT), DEC F/D/G, IBM SP/DP, 32/64-bit integer, 8×65-bit RF, 3-input `(P*Q)+T` ALU, 8 bus modes with dual-edge RT/ST, 1/2-stage pipelined MAC, FSEL, master/slave checking; 50k ALU diff + 17,314 half-cycle lockstep, formal BMC/induction/cover, Yosys synthesis | [amd_am29c327](amd_am29xxx/members/am29c327/) |
| 1988 (Publication # 09288 Rev C, January 1988) | AMD Am29C332 | CMOS 32-bit non-cascadable ALU: pin- and function-compatible low-power CMOS counterpart of the Am29332; shares `am29332` RTL and verification suite | [amd_am29c332](amd_am29xxx/members/am29c332/) |
| 1987 (Publication # 08786 Rev B, December 1987) | AMD Am29C334 | CMOS 64 × 18 four-port dual-access register file: Non-Pipelined (`PIPE=1`) Am29334 mode plus Pipelined (`PIPE=0`) CLKA/CLKB edge-clocked mode with per-byte forwarding comparators over LVT RAM; 38,719-case lockstep, formal BMC/induction/cover, Yosys synthesis | [amd_am29c334](amd_am29xxx/members/am29c334/) |
| 1987* (*Am29000 User's Manual* © 1987; Data Sheet Rev. C Amendment 0, November 1989) | AMD Am29000 | 32-bit three-bus Streamlined Instruction Processor (29K RISC): four-stage pipeline, 192×32 banked GPR file, 64-entry 2-way MMU/TLB, 512-byte BTC, simple/pipelined/burst channels, `BREQ_n`/`BGRT_n`/`BINV_n`/`LOCK_n`, coprocessor port, programmable timer, interrupts/traps/`WARN_n`, `CNTL` debug/test & `MSERR_n`; four-stage oracle/nanochess/1997 G11 boot ROM simulation, formal BMC/induction/cover, Yosys synthesis | [amd_am29000](amd_am29xxx/members/am29000/) |
| 1992* (February 1992 data sheet) | Cyrix Cx486SLC | 486 instruction set and 1 KB write-through cache on 386SX-compatible pins; boots Linux 1.2.13 | [cyrix_cx486slc](cyrix_cx486/cyrix_cx486slc/) |
| 1992* (May 1992 data sheet) | Cyrix Cx486DLC | 486 instruction set and 1 KB write-through cache on 386DX-compatible pins; boots Linux 1.2.13 | [cyrix_cx486dlc](cyrix_cx486/cyrix_cx486dlc/) |
| 1993* (Pub. # 09075 Rev. E, Feb 1993) | AMD Am29005 | Cost-reduced 32-bit three-bus 29K RISC processor: Am29000 core without MMU/TLB or BTC (`mpgm_o` forced `00`); 4-stage oracle + 1997 G11 boot ROM simulation PASS, SBY bmc/prove/cover PASS, Yosys synthesis clean | [amd_am29005](amd_am29xxx/members/am29005/) |
| 1991* (29K Programming Guide; Pub. # 18150 Rev. A, Aug 1993) | AMD Am29030 | Two-bus 32-bit 29K RISC processor: 8 KB 2-way synchronous-SRAM instruction cache, 8/16/32-bit dynamic bus sizing, IEEE 1149.1 JTAG (`IDCODE=0x00029030`); 3-stage oracle + cache benchmark + G11 boot ROM PASS, SBY PASS, Yosys synthesis clean | [amd_am29030](amd_am29xxx/members/am29030/) |
| 1991* (29K Programming Guide; Pub. # 18150 Rev. A, Aug 1993) | AMD Am29035 | Two-bus 32-bit 29K RISC processor: 4 KB direct-mapped instruction cache (`CFG.PRL=0x60`), 8/16/32-bit bus sizing, IEEE 1149.1 JTAG (`IDCODE=0x00029035`); 3-stage oracle + cache benchmark + G11 boot ROM PASS, SBY PASS, Yosys synthesis clean | [amd_am29035](amd_am29xxx/members/am29035/) |
| 1993* (Microprocessor Report, August 1993) | Cyrix Cx486DX | 486 reference core with x87 and 8 KB cache plus Cyrix configuration ports; write-back and SMM not modelled | [cyrix_cx486dx](cyrix_cx486/cyrix_cx486dx/) |
| 1995* (Pub. # 18459 Rev. B, Jun 1995) | AMD Am29040 | Two-bus 32-bit 29K RISC processor: 8 KB 2-way I-cache, 4 KB 2-way write-through D-cache, single-cycle 32×32 hardware multiplier (`MULTIPLY`/`MULTIPLU`/`MULTM`/`MULTMU`), IEEE 1149.1 JTAG (`IDCODE=0x00029040`); oracle + cache/mul + G11 boot ROM PASS, SBY PASS, Yosys synthesis clean | [amd_am29040](amd_am29xxx/members/am29040/) |
| 1991* (*Am29050 User's Manual* © 1991; Pub. # 15039 Rev. B, Dec 1994) | AMD Am29050 | Superscalar-ready 32-bit 29K RISC processor with on-chip IEEE-754 SP/DP FPU (4×64-bit accumulators, `FMAC`/`FDIV`/`SQRT`), 1 KB BTC, RMU0/1, Monitor Mode (`RSN`/`SPC0..2`), instruction breakpoints (`IBA0..1`/`IBC0..1`) and CC accumulator; 957/957 FPU unit + 4-stage CPU/FPU/G11 boot ROM PASS, SBY PASS, Yosys synthesis clean | [amd_am29050](amd_am29xxx/members/am29050/) |
| 1992* (Pub. # 16361 Rev. C) | AMD Am29200 | 32-bit 29K RISC microcontroller: ROM/DRAM/PIA chip-selects, 2-channel DMA, 16-bit PIO, Centronics parallel port, serial port, video serializer/deserializer, interrupt controller, IEEE 1149.1 JTAG (`IDCODE=0x00029200`); oracle + peripheral/JTAG + G11 boot ROM PASS, SBY PASS, Yosys synthesis clean | [amd_am29200](amd_am29xxx/members/am29200/) |
| 1995* (Pub. # 19716 Rev. A, Mar 1995) | AMD Am29202 | 32-bit 29K RISC microcontroller: IEEE Std 1284-1994 parallel port (Compatibility/Nibble/Byte/ECP), 12-bit PIO, 2-port PIA, 2-channel DMA, ROM/DRAM/Serial/Video, JTAG (`IDCODE=0x00029202`); oracle + IEEE-1284/JTAG + G11 boot ROM PASS, SBY PASS, Yosys synthesis clean | [amd_am29202](amd_am29xxx/members/am29202/) |
| 1995 (*Microprocessor Report*, Jul 10, 1995) | Cyrix 5x86 | 486-socket processor with a six-stage pipeline, branch prediction and a 16 KB write-back cache; boots Linux 1.2.13 | [cyrix_cx5x86](cyrix_cx5x86/cyrix_cx5x86/) |
| 1992* (Pub. # 16361 Rev. C) | AMD Am29205 | 16-bit external-bus 29K RISC microcontroller: 8-bit PIO, 2 PIA chip-selects, ROM/DRAM/2-ch DMA/Parallel/Serial/Video, JTAG (`IDCODE=0x00029205`); oracle + peripheral/JTAG + G11 boot ROM PASS, SBY PASS, Yosys synthesis clean | [amd_am29205](amd_am29xxx/members/am29205/) |
| 1994* (Pub. # 20068 Rev. A, May 1997) | AMD Am29240 | High-integration 29K RISC microcontroller: 4 KB I-cache, write-through D-cache, 32×32 HW multiplier, MMU/TLB, 4-channel DMA, Video interface, ROM/DRAM/PIA/PIO/Parallel/Serial, JTAG (`IDCODE=0x00029240`); oracle + cache/mul/peripheral + G11 boot ROM PASS, SBY PASS, Yosys synthesis clean | [amd_am29240](amd_am29xxx/members/am29240/) |
| 1994* (Pub. # 20068 Rev. A, May 1997) | AMD Am29243 | 29K RISC microcontroller without Video interface: 4 KB I-cache, D-cache, 32×32 HW multiplier, MMU/TLB, 4-channel DMA, JTAG (`IDCODE=0x00029243`); oracle + cache/mul/peripheral + G11 boot ROM PASS, SBY PASS, Yosys synthesis clean | [amd_am29243](amd_am29xxx/members/am29243/) |
| 1994* (Pub. # 20068 Rev. A, May 1997) | AMD Am29245 | Cost-reduced 29K RISC microcontroller: 4 KB I-cache, MMU/TLB, 2-channel DMA, Video interface (no D-cache, no HW multiplier), JTAG (`IDCODE=0x00029245`); oracle + peripheral/JTAG + G11 boot ROM PASS, SBY PASS, Yosys synthesis clean | [amd_am29245](amd_am29xxx/members/am29245/) |
| 1986* (preliminary, September 1986) | AMD Am29434 | ECL 64 × 18 four-port dual-access register file; same documented function as the Am29334, shares its RTL and suite | [amd_am29434](amd_am29xxx/members/am29434/) |
| 1987 (announced 2 April 1987) | IBM PS/2 Display Adapter (ISA VGA) | ISA VGA card: VGA gate-array function (CRTC, sequencer, graphics and attribute controllers), 256 KB in four maps, 256 x 18-bit video DAC, 46E8h/POS 102h enable, BIOS ROM 10/27/86 at C0000h; matches an independent technical-reference model on directed, random and all 28 BIOS mode-table entries (22 against IBM's timing figures), and on the ROM's own POST and INT 10h mode 3/12h/13h executed in Unicorn, pixel for pixel; formal, mutation, synthesis | [ibm_vga](ibm_vga/) |
| 1989 | Roland LAPC-I | 8-bit ISA MIDI & LA audio card combining `roland_mpu401` (Intelligent & UART modes, `330h`/`331h`, IRQ) and `roland_la32` (32-partial LA synth, MT-32/CM-32L SysEx + LCD buffer, 4-mode digital reverb, external PCM ROM port); Verilator lint/sim, formal bmc/prove/cover, Yosys synthesis | [roland_lapc_i](roland_lapc_i/) |
| 1989–1992 | Creative Sound Blaster Family (1.0+C/MS, 2.0, Pro 2, 16) | Parameterized ISA sound card family combining sb_dsp (v1.05/2.01/3.02/4.05, 8/16-bit DMA, IRQ), sb_mixer (CT1345/CT1745), yamaha_ym3812/yamaha_ymf262, and dual philips_saa1099; all 4 profiles verified with Verilator lint/sim, formal bmc/prove/cover, Yosys synthesis | [sound_blaster](sound_blaster/) |
| 1990 | Ricoh 5A22 (S-CPU) | SNES CPU: 65C816 core with 6/8/12-clock memory cycles, DRAM refresh, 8-channel DMA/HDMA, H/V IRQ/NMI, multiplier/divider, auto-joypad; Peter Lemon CPU, bank and HDMA test ROMs | [ricoh_5a22](ricoh_5a22/) |
| 1990 | Motorola MC68040 | Work in progress: fourth-generation 32-bit 68k CPU extending the MC68030 core with `MOVEC` MMU registers (`TC`, `ITT0/1`, `DTT0/1`, `MMUSR`, `URP`, `SRP`, removing `CAAR`), privileged `CINV*`/`CPUSH*` and `PFLUSH*`, and `MOVE16` 16-byte block transfers; 10/10 directed Verilator checks, lint and Yosys hierarchy check pass | [motorola_68040](motorola_68040/) |
| 1990 | Ricoh 5C77 (S-PPU1) | SNES picture unit 1: VRAM/OAM, modes 0–7, offset-per-tile, Mode 7 and multiplier, sprites with overflow flags, high resolution, interlace, mosaic; matched against test-ROM screenshots | [ricoh_5c77](ricoh_5c77/) |
| 1990 | Ricoh 5C78 (S-PPU2) | SNES picture unit 2: NTSC/PAL timing, CGRAM, windows, priority, colour math, brightness, H/V latches; matched against test-ROM screenshots | [ricoh_5c78](ricoh_5c78/) |
| 1990 | Sony SPC700 | SNES sound CPU core: 6502-like ISA with YA pair, MUL/DIV, bit operations and TCALL; every bus cycle matches SingleStepTests | [sony_spc700](sony_spc700/) |
| 1990 | Sony S-SMP | SNES sound CPU chip: SPC700 core, IPL boot ROM interface, four CPU ports, three timers, DSP register window; Peter Lemon SPC700 test ROMs | [sony_s_smp](sony_s_smp/) |
| 1990 | Sony S-DSP | SNES sound generator: eight BRR voices, gaussian interpolation, ADSR/GAIN, noise, pitch modulation, FIR echo on a 32-phase schedule; registers, samples and echo RAM match blargg's SPC_DSP phase by phase | [sony_s_dsp](sony_s_dsp/) |
| 1991 | Yamaha YMF262 (OPL3) | Stereo 18-channel / 36-operator FM synthesizer and YAC512 DAC profile: 6 four-operator channel pairs (all 4 algorithms), 8 waveforms, CHA/CHB stereo panning, OPL2 backward compatibility; 1,500-sample lockstep vs independent oracle, formal bmc/prove/cover, Yosys synthesis | [yamaha_ymf262](yamaha_ymf262/) |
| 1992 (unveiled 10 November 1992) | Texas Instruments TMS390S10 (microSPARC / Tsunami) | SPARC V8 32-bit RISC IU + integrated Tsunami SRMMU (`PSR.impl=4`, `PSR.ver=1`, `NWINDOWS=7`, `MCR[31:24]=0x41`): iterative 32-cycle `UMUL`/`SMUL` and 64-cycle `UDIV`/`SDIV` with V8 clamping/`TT_DIV_ZERO`, 3-level 16 MB/256 KB/4 KB SRMMU walk, Table H-6 permissions, `R`/`M` writeback, `SFSR` clear-on-read + `OW`, `MCR.NF`, `ASI 0x03/0x04/0x20/0x36/0x37`; 25/25 oracle diff PASS (6,314 steps incl. Clang SPARC V8 C workload vs host GCC), 4/4 formal BMC+cover PASS, Yosys 0.33 synth clean; FPU/cache arrays/DRAM/SBus out of scope | [tms390s10](sun_sparc/tms390s10/) |
| 1992 (SPARCstation 10 launch 19 May 1992) | Texas Instruments TMS390Z50 (SuperSPARC / Viking) | SPARC V8 32-bit RISC IU + integrated 36-bit Viking SRMMU (`PSR.impl=4`, `PSR.ver=0`, `NWINDOWS=8`, `MCR[31:24]=0x01`, 65,536 contexts): iterative 32-cycle `UMUL`/`SMUL` and 64-cycle `UDIV`/`SDIV`, `MCR.BM` Boot Mode (`0xF_F000_0000`), `ASI 0x20–0x2F` 36-bit bypass, 3-level 36-bit PTW/probe, Table H-6 permissions, `R`/`M` writeback, `SFSR` clear-on-read + `OW`, `MCR.NF`, `ASI 0x36/0x37/0x38` (`LDDA`/`STDA`, clear-on-read status)/`0x39`/`0x49–0x4C`; 29/29 oracle diff PASS (8,561 steps incl. 8-window Clang SPARC V8 C workload vs host GCC), 4/4 formal BMC+cover PASS, Yosys 0.33 synth clean (4,647 cells); 3-wide superscalar timing/FPU/cache arrays/MXCC/MBus out of scope | [tms390z50](sun_sparc/tms390z50/) |
| 1992 | Intel 420TX chipset (82378IB SIO) | First Intel PCI chipset, for the 486; so far the PCI-ISA bridge with ISA masters, data buffers and scatter/gather DMA, checked against its data book, and the 82424TX's processor bus, registers, memory decode, DRAM and L2 cache controllers, PCI master and target, posting and bursts, reconstructed without its data sheet, and the 82423TX data path unit under an assumed control protocol, not yet wired to the 82424TX; formal and synthesis PASS | [intel_420tx](intel_420tx/) |
| 1993 (Pinnacle, Hot Chips IV / 1993 launch) | Ross hyperSPARC (RT620 / RT625 CMTU) | SPARC V8 32-bit RISC IU + RT625/RT626 CMTU 36-bit SRMMU (`PSR.impl=1`, `PSR.ver=0xF`, `NWINDOWS=8`, `MCR[31:24]=0x17`): iterative 32/64-cycle `UMUL`/`SMUL`/`UDIV`/`SDIV`, `%iccr` (`%asr31`) with `FLUSH` trap `TT_UNIMP_FLUSH=0x25` when `FTD==0`, 65,536 contexts, `MCR.BM` bit 14 Boot Mode to `0xF_F000_0000`, `AFSR`/`AFAR` (`0x500`/`0x600` + diag `0x1500`/`0x1600`), `ASI 0x03/0x04/0x20/0x31`; 29/29 oracle diff PASS (8,547 steps incl. Clang SPARC V8 C workload vs host GCC), 4/4 formal BMC+cover PASS, Yosys 0.33 synth clean (4,351 cells); FPU/2-way timing/cache arrays/MBus coherency out of scope | [rt620_rt625](sun_sparc/rt620_rt625/) |
| 1997* (data sheets June 1997) | AMD AMD-640 chipset (AMD-640 + AMD-645) | Socket 7 core logic: DRAM/L2/PCI north bridge and PCI-ISA/IDE/USB/ACPI south bridge; Socket 7 and PCI pins, boots the Bochs legacy BIOS on the P5 core to "No bootable device"; not cycle accurate; 86Box differential, formal and Yosys checks PASS | [amd_640](amd_640/) |

## Date provenance notes

A year marked with an asterisk (`*`) is the earliest located dated documentation or announcement, not a claim of an exact commercial launch date; availability may have preceded or followed that document, and the uncertainty is retained rather than guessed. The notes below record the sources behind each index date and are grouped by company and chip series.

### AMD — AMD-640 chipset

The year rests on AMD documents: BIOS design note 21338A (March 1997) and the preliminary data sheets 21090C and 21095B (June 1997). No launch announcement or first-shipment date was located. See [amd_640](amd_640/README.md).

### Intel — 420TX chipset

A [December 1992 Microprocessor Report article](https://www.cecs.uci.edu/~papers/mpr/MPR/ARTICLES/061602.pdf) covers the unveiling at Comdex; the earliest Intel document located is the March 1993 data book. See [intel_420tx](intel_420tx/README.md).

### Texas Instruments: SN76489AN and TMS9918A

Both years come from secondary sources; no TI launch announcement was located. The SN76489 is dated 1979 (some sources say 1980) by the [SN76489 history](https://en.wikipedia.org/wiki/Texas_Instruments_SN76489). The TMS9918A is dated with the June 1981 [TI-99/4A](https://en.wikipedia.org/wiki/TI-99/4A), its first known use; the original TMS9918 dates to 1979 ([TMS9918 history](https://en.wikipedia.org/wiki/TMS9918)). See [SN76489AN](ti_sn76489/README.md) and [TMS9918A](ti_tms9918a/README.md).

### AMD â€” Am9300
### MOS — 6522, 6530, 6532 and reconstruction series

The 6522 entry uses a **by 1977** bound from the [November 1977 MOS preliminary datasheet](https://www.6502.org/documents/datasheets/mos/mos_6522_preliminary_nov_1977.pdf), not an exact shipment date. See the [VIA history and unresolved timing discrepancies](mos_6522/README.md).

The 6530 entry uses **by 1976** from the manufacturer's [August 1976 KIM-1 User Manual](https://bitsavers.org/components/mosTechnology/kim-1/6500-15B_KIM-1_Users_Manual_197608.pdf). Its October 1975 firmware revision does not establish an exact chip launch date; see the [RRIOT history and mask-specific reconstruction](mos_6530/README.md).

The 6532 year is an availability bound from the [1982 MOS Data Catalog](https://bitsavers.trailing-edge.com/components/mosTechnology/_dataBooks/1982_MOS_Technology_Data_Catalog.pdf), not a claim that it launched in 1982. The archived datasheet is assigned 1976 by a secondary catalog, but the date is not established on the scan; see the [chip history](mos_6532/README.md). The requested sequential chip reconstructions followed by Atari 2600, Commodore 64, NES and Super Nintendo are tracked in the [MOS series ledger](../plans/mos_historical_series.md).

The 6560/6561, 6567/6569 and 6581 entries are bounded by later printings of Commodore manuals that are explicitly dated 1983 (the VIC-20 Programmer's Reference Guide sixth printing and the C64 Programmer's Reference Guide eighth printing); no earlier dated primary document was located, and the 6569 and 8580 revisions are not dated by them. See each chip README.

### ATI — Graphics Solution

The Graphics Solution year comes from ATI's own diskette README (2 August 1988), which refers to "the introduction of the GRAPHICS SOLUTION in 1985"; secondary histories often give 1986, and the earliest dated ATI file that programs the card is `GSDEMO1.C` (14 April 1986). No dated 1985 announcement was located; see the [Graphics Solution README](ati/graphics_solution/README.md).

### IBM — Enhanced Graphics Adapter

The EGA year is the date of IBM announcement letter ENUS184-114 (10 September 1984); InfoWorld reported the product on 8 October 1984. The modeled technical reference is dated August 2, 1984 and its BIOS ROM 9/13/84. The month of first shipment is not established; see the [EGA README](ibm_ega/README.md).

The PS/2 Display Adapter year is the date of IBM announcement letter ENUS187-054 (2 April 1987, the PS/2 announcement), located through a secondary citation; its BIOS ROM is dated 10/27/86. The month of first shipment is not established; see the [VGA README](ibm_vga/README.md).

### AMD — Am9300

The AMD Am9300 entry uses **1970*** for commercial availability, separating it from first working silicon in **1969**. First-person and AMD-sourced accounts differ on the exact first-shipment milestone; see the [chip history and source discussion](amd_am9300/README.md). The ongoing [historical AMD series ledger](../plans/amd_historical_series.md) records the remaining requested designs and their actual completion state.

### AMD — Am9511 and Am9512

The Am9511 and Am9512 introduction years follow AMD's May 1981 *Am9511A/Am9512
Floating Point Processor Manual*, which dates the Am9511 to 1977 and the Am9512
to 1979. No exact launch month is asserted. *Electronics* described the Am9512
in July 1979; see the [Am9512 overview](amd_am9512/README.md).

### AMD — Am29300 and the Am29xxx series card

The Am29331 entry uses **1985*** for the advanced-information datasheet in the
[1985 Am29300 Family Handbook](https://bitsavers.trailing-edge.com/components/amd/bitslice/1985_AM29300_Family_Handbook.pdf),
with the final production datasheet dated December 1987 (Issue 05729E/0) in the
[1988 Am29C300/29300 Data Book](https://bitsavers.trailing-edge.com/components/amd/bitslice/1988_AMD_32-Bit_Microprogrammable_Products_Am29C300_29300_Data_Book.pdf).
No exact first-shipment month is asserted; the Am29331A speed grade is a later
ordering option. The Am29000 entry uses **1987*** from the copyright of the
*Am29000 Streamlined Instruction Processor User's Manual* (© 1987 Advanced Micro
Devices), paired with Publication # 09075 Rev. C Amendment 0 (November 1989) in
the 1990 *AMD 29K Family Data Book* as the primary datasheet contract; no exact
first-shipment month is asserted.

| Year | Chip | Summary | Link |
| --- | --- | --- | --- |
| 1987* (*Am29000 User's Manual* © 1987; Data Sheet Rev. C, Nov 1989) | AMD Am29000 | 32-bit three-bus 29K RISC processor: 4-stage pipeline, 192 GPRs, 64-entry TLB, 512B BTC, channel protocols, timer/traps/interrupts/`WARN_n`; 4-stage oracle + `nanochess/Am29000` + 1997 G11 boot ROM simulation PASS, SBY formal PASS, Yosys synthesis clean | [amd_am29000](amd_am29xxx/members/am29000/) |
| 1989 (Publication # 09114 Rev. C Amendment /0, October 1989) | AMD Am29027 | Floating-point accelerator for the 29K buses: 57 arithmetic/logic instructions over IEEE SP/DP, DEC D/G and IBM H/D plus 32/64-bit integers, input sign-change blocks and output sign block, on-chip constants, flow-through and 4-stage pipelined timing, save state, master/slave compare; exact-rational ALU differential 250k+ randomized-sign cases clean (600k+ total), 2740-case bus lockstep TEST PASSED | [amd_am29027](amd_am29xxx/members/am29027/) |
| 1989 (Intel data sheet) | Intel i486 DX | Five-stage Intel pipeline with x87, protected-mode paging, and Linux and Windows 3.1 boot regressions | [intel_80486dx](intel_80486dx/) |
| 1991 (Intel annual report) | Intel i486SX | 486 integer core and 8 KiB write-through cache with software x87 emulation | [intel_80486sx](intel_i486/intel_80486sx/) |
| 1993 (Intel 243326-001 p. 4, note 4) | Intel Pentium P5 | Original 60/66 MHz family, scalar real-mode subset with BIOS reset regression | [intel_pentium](intel_pentium/p5/) |
| 1993 (AMD annual filing) | AMD Am486DX | Original single-clock 486 with an 8 KiB write-through cache and integrated x87 | [amd_am486dx](amd_am486/amd_am486dx/) |
| 1993* (Pub. # 09075 Rev. E, Feb 1993) | AMD Am29005 | Cost-reduced 32-bit three-bus 29K RISC processor: Am29000 core without MMU/TLB or BTC (`mpgm_o` forced `00`); 4-stage oracle + 1997 G11 boot ROM simulation PASS, SBY bmc/prove/cover PASS, Yosys synthesis clean | [amd_am29005](amd_am29xxx/members/am29005/) |
| 1991* (29K Programming Guide; Pub. # 18150 Rev. A, Aug 1993) | AMD Am29030 | Two-bus 32-bit 29K RISC processor: 8 KB 2-way synchronous-SRAM instruction cache, 8/16/32-bit dynamic bus sizing, IEEE 1149.1 JTAG (`IDCODE=0x00029030`); 3-stage oracle + cache benchmark + G11 boot ROM PASS, SBY PASS, Yosys synthesis clean | [amd_am29030](amd_am29xxx/members/am29030/) |
| 1991* (29K Programming Guide; Pub. # 18150 Rev. A, Aug 1993) | AMD Am29035 | Two-bus 32-bit 29K RISC processor: 4 KB direct-mapped instruction cache (`CFG.PRL=0x60`), 8/16/32-bit bus sizing, IEEE 1149.1 JTAG (`IDCODE=0x00029035`); 3-stage oracle + cache benchmark + G11 boot ROM PASS, SBY PASS, Yosys synthesis clean | [amd_am29035](amd_am29xxx/members/am29035/) |
| 1995* (Pub. # 18459 Rev. B, Jun 1995) | AMD Am29040 | Two-bus 32-bit 29K RISC processor: 8 KB 2-way I-cache, 4 KB 2-way write-through D-cache, single-cycle 32×32 hardware multiplier (`MULTIPLY`/`MULTIPLU`/`MULTM`/`MULTMU`), IEEE 1149.1 JTAG (`IDCODE=0x00029040`); oracle + cache/mul + G11 boot ROM PASS, SBY PASS, Yosys synthesis clean | [amd_am29040](amd_am29xxx/members/am29040/) |
| 1991* (*Am29050 User's Manual* © 1991; Pub. # 15039 Rev. B, Dec 1994) | AMD Am29050 | Superscalar-ready 32-bit 29K RISC processor with on-chip IEEE-754 SP/DP FPU (4×64-bit accumulators, `FMAC`/`FDIV`/`SQRT`), 1 KB BTC, RMU0/1, Monitor Mode (`RSN`/`SPC0..2`), instruction breakpoints (`IBA0..1`/`IBC0..1`) and CC accumulator; 957/957 FPU unit + 4-stage CPU/FPU/G11 boot ROM PASS, SBY PASS, Yosys synthesis clean | [amd_am29050](amd_am29xxx/members/am29050/) |
| 1992* (Pub. # 16361 Rev. C) | AMD Am29200 | 32-bit 29K RISC microcontroller: ROM/DRAM/PIA chip-selects, 2-channel DMA, 16-bit PIO, Centronics parallel port, serial port, video serializer/deserializer, interrupt controller, IEEE 1149.1 JTAG (`IDCODE=0x00029200`); oracle + peripheral/JTAG + G11 boot ROM PASS, SBY PASS, Yosys synthesis clean | [amd_am29200](amd_am29xxx/members/am29200/) |
| 1995* (Pub. # 19716 Rev. A, Mar 1995) | AMD Am29202 | 32-bit 29K RISC microcontroller: IEEE Std 1284-1994 parallel port (Compatibility/Nibble/Byte/ECP), 12-bit PIO, 2-port PIA, 2-channel DMA, ROM/DRAM/Serial/Video, JTAG (`IDCODE=0x00029202`); oracle + IEEE-1284/JTAG + G11 boot ROM PASS, SBY PASS, Yosys synthesis clean | [amd_am29202](amd_am29xxx/members/am29202/) |
| 1992* (Pub. # 16361 Rev. C) | AMD Am29205 | 16-bit external-bus 29K RISC microcontroller: 8-bit PIO, 2 PIA chip-selects, ROM/DRAM/2-ch DMA/Parallel/Serial/Video, JTAG (`IDCODE=0x00029205`); oracle + peripheral/JTAG + G11 boot ROM PASS, SBY PASS, Yosys synthesis clean | [amd_am29205](amd_am29xxx/members/am29205/) |
| 1994* (Pub. # 20068 Rev. A, May 1997) | AMD Am29240 | High-integration 29K RISC microcontroller: 4 KB I-cache, write-through D-cache, 32×32 HW multiplier, MMU/TLB, 4-channel DMA, Video interface, ROM/DRAM/PIA/PIO/Parallel/Serial, JTAG (`IDCODE=0x00029240`); oracle + cache/mul/peripheral + G11 boot ROM PASS, SBY PASS, Yosys synthesis clean | [amd_am29240](amd_am29xxx/members/am29240/) |
| 1994* (Pub. # 20068 Rev. A, May 1997) | AMD Am29243 | 29K RISC microcontroller without Video interface: 4 KB I-cache, D-cache, 32×32 HW multiplier, MMU/TLB, 4-channel DMA, JTAG (`IDCODE=0x00029243`); oracle + cache/mul/peripheral + G11 boot ROM PASS, SBY PASS, Yosys synthesis clean | [amd_am29243](amd_am29xxx/members/am29243/) |
| 1994* (Pub. # 20068 Rev. A, May 1997) | AMD Am29245 | Cost-reduced 29K RISC microcontroller: 4 KB I-cache, MMU/TLB, 2-channel DMA, Video interface (no D-cache, no HW multiplier), JTAG (`IDCODE=0x00029245`); oracle + peripheral/JTAG + G11 boot ROM PASS, SBY PASS, Yosys synthesis clean | [amd_am29245](amd_am29xxx/members/am29245/) |

The remaining 29K RISC, Am29300/Am29C300 and Am295xx devices
are explicit inventory gaps tracked under the [Am29xxx series card](amd_am29xxx/README.md)
(canonical issue [#126](https://github.com/hevangel/ai_hw_engineer/issues/126)).

### Apple â€” IIe MMU and IOU

The Apple IIe MMU, IOU and timing-PAL entries record **1983**, the IIe's introduction month being January 1983 per the [IIe historical summary](https://en.wikipedia.org/wiki/Apple_IIe) and the [Centre for Computing History](https://www.computinghistory.org.uk/det/209/Apple-IIe); the exact introduction day is not asserted. The MMU and IOU (Apple 341-0266 / 341-0267) are Synertek-manufactured full-custom DIP-40 chips and the timing generator is an Apple-programmed PAL16R8. Technical behavior follows the [Apple IIe Technical Reference Manual, 2nd ed.](https://archive.org/details/Apple_IIe_Technical_Reference_Manual) and is cross-checked against the schematic-derived CC0 [frozen-signal reimplementation](https://github.com/frozen-signal/Apple_IIe_MMU_IOU) (MMU/IOU only); see each design's [specification](apple_iie_mmu/spec/spec.md) ([IOU](apple_iie_iou/spec/spec.md), [PAL](apple_iie_pal/spec/spec.md)) for the assumption ledgers.

### Intel â€” MCS-4 family (4001, 4002, 4003, 4004)

The Intel 4001 entry records **1971**, the year the MCS-4 family (4004 CPU, 4001 ROM + I/O, 4002 RAM, 4003 shift register) reached the market. The family was developed for the Busicom 141-PF calculator and announced through Intel's advertisement in the November 15, 1971 issue of *Electronic News*, the date the industry treats as the first commercial microprocessor announcement ([EDN](https://www.edn.com/intel-4004-is-announced-november-15-1971/), [Computer History Museum](https://www.computerhistory.org/tdih/november/15/)); the November 1971 [MCS-4 data sheet](https://deramp.com/downloads/mfe_archive/011-Other%20Computers%20and%20Boards/Intel/MCS-4/MCS4_Data_Sheet_Nov71.pdf) is the earliest located Intel document describing the 4001 as the set's mask-programmable program storage. The November 15 date is specifically the advertisement's publication date and some accounts frame earlier mentions differently; the year itself is not in dispute. Technical behavior is sourced from the [MCS-4 Users Manual scan](https://archive.org/details/bitsavers_intelMCS4M_18342130) and the design's [specification](intel_mcs4/intel_4001//spec/spec.md).

The Intel 4002 entry records the same **1971** family year as the rest of the MCS-4 set; see the Intel 4001 note above for the family-announcement sources. No separate month-level launch claim is made.

The Intel 4003 entry records **1971**: it is the I/O expander of the MCS-4 chip set (4004 CPU, 4001 ROM, 4002 RAM, 4003 shift register) announced on November 15, 1971 in Intel's *Electronic News* advertisement, and the November 1971 MCS-4 data catalog already contains the 4003 data sheet, so the part shipped with the family from launch. Secondary retellings differ on how prominently the support chips figured in the original ad, and the exact volume-shipping date is not established; the year is retained rather than a month-level claim. Despite informal summaries calling it a 16-bit part, the [MCS-4 Users Manual (February 1973)](https://archive.org/stream/bitsavers_intelMCS4M_18342130/MCS-4_UsersManual_Feb73_djvu.txt), the [November 1971 data sheet scan](https://deramp.com/downloads/mfe_archive/011-Other%20Computers%20and%20Boards/Intel/MCS-4/MCS4_Data_Sheet_Nov71.pdf) and [IEEE's "The History of the 4004"](https://www.computer.org/csdl/magazine/mi/1996/06/m6010/13rRUytWFdY) uniformly describe a 10-bit serial-in/parallel-out, serial-out static shift register; technical behavior is summarized in the design's [specification](intel_mcs4/intel_4003//spec/spec.md) and [historical overview](intel_mcs4/intel_4003//README.md).

The Intel 4004 entry records **1971**: Intel announced the 4004 on November 15, 1971 in Electronic News as the MCS-4 central processor developed for the Busicom 141-PF calculator, making it the first commercially available microprocessor, per the [Intel 4004 historical summary](https://en.wikipedia.org/wiki/Intel_4004) and the [Intel 4004 anniversary project](https://www.4004.com/). Technical behavior is sourced from the [scanned MCS-4 user manual](http://codeabbey.github.io/heavy-data-1/msc4-manual.pdf), instruction-set transcriptions at the [e4004 project](http://e4004.szyc.org/iset.html) and [pastraiser](https://pastraiser.com/cpu/i4004/i4004_opcodes.html), and cross-checked against the [MAME MCS-40 core](https://github.com/mamedev/mame/blob/master/src/devices/cpu/mcs40/mcs40.cpp), summarized in the design's [specification](intel_mcs4/intel_4004//spec/spec.md).

### Intel â€” MCS-8 (3205, 3404, 8008)

The Intel 3205 entry uses **1973*** as the earliest located dated Intel documentation: the [November 1973 MCS-8 Users Manual](../references/intel_mcs8_users_manual_nov1973.pdf) prints the decoder's truth table (scan page 32) and uses 3205s throughout the SIM8-01 for 8008 state-line decoding and memory chip selects. The same manual's service note that SIM8-01 boards built prior to October 1972 must be modified shows the MCS-8 module was already in field use, so the decoder's availability may have been earlier; the uncertainty is retained rather than guessed. Function follows the combined [Intel 3205/3404 data sheet](../references/intel_3205_3404_datasheet.pdf); see the [design overview](intel_mcs8/intel_3205//README.md).

The Intel 3404 entry uses **1973*** on the same evidence: the MCS-8 manual latches the 8008's time-multiplexed address bytes and the INP flag output in 3404s across the SIM8-01 (scan page 33), and the same pre-October-1972 board-revision note implies earlier availability; the uncertainty is retained rather than guessed. The latch's transparent-while-low, store-on-rising-edge function and its independent 4-bit and 2-bit organization follow the combined [Intel 3205/3404 data sheet](../references/intel_3205_3404_datasheet.pdf); the section bit mapping and the synchronous reset artifact are recorded in the design's assumption ledger, see the [design overview](intel_mcs8/intel_3404//README.md).

The Intel 8008 entry records **1972**, with Intel dating its introduction to April 1972 in its [8008 history](https://www.intel.com/content/www/us/en/history/virtual-vault/articles/the-8008.html). Technical behavior follows the downloaded [MCS-8 Users Manual](intel_mcs8/intel_8008//references/intel_mcs8_users_manual_nov1973.md) and is checked against SCELBAL and the independent SIMH model; see the [design overview](intel_mcs8/intel_8008//README.md).

### Intel â€” 8080

The Intel 8080 entry records **1974**, following Intel's [manufacturer history](https://www.intel.com/content/www/us/en/newsroom/news/50-years-ago-the-influential-intel-8080.html). Announcement and release are distinguished differently in month-level retellings; no exact month is claimed here. The initial design implements documented instructions through a functional transaction bus, with Intel-specific ANA/ANI flags; native pin timing and undocumented aliases remain separate milestones. See the [design overview](intel_8080/README.md).

### Zilog — Z80

The Zilog Z80 entry records **July 1976**, the launch month given by the [Z80 historical summary](https://en.wikipedia.org/wiki/Zilog_Z80), which also dates the first working Mostek samples to 9 March 1976. No primary Zilog announcement fixing a specific day was located, so only the month is claimed. The design targets the NMOS Z8400 family and separates a functional transaction-bus engine from a later native M-cycle engine; the undocumented encodings that the ZEXALL exerciser and the published undocumented-instruction list agree on are part of the compatibility contract, and so are the MEMPTR and Q latch flag leaks, which the SingleStepTests/z80 corpus checks. See the [chip overview](zilog_z80/README.md) and [specification](zilog_z80/spec/spec.md).

### Intel â€” 8086

The Intel 8086 entry records **1978**; Intel dates its introduction to June 8, 1978 in its [manufacturer history](https://timeline.intel.com/1978/the-beginning-of-a-legend%3A-the-8086). This design implements the complete documented instruction set, interrupts and a six-byte prefetch BIU with minimum/maximum-mode digital pins. Independent physical-chip vectors, original DEBUG.COM, formal checks and native bus tests verify the implementation; original EU cycle counts and electrical timing are outside its RTL contract. See the [chip overview](intel_8086_8088/intel_8086//README.md). Its standalone software regression runs unchanged Microsoft DEBUG.COM through the execution unit and both native bus modes.

### Intel — 80386DX and 80386SX

The Intel 80386DX entry records **October 1985**. Secondary sources give the launch day as 16 or 17 October 1985, with pre-production samples first and volume production from 1986 ([Centre for Computing History](https://www.computinghistory.org.uk/det/6192/Intel-introduces-the-80386-microprocessor/), [WikiChip](https://en.wikichip.org/wiki/i386)). No Intel press release fixing the day was located, so only the month is claimed. The 80386SX entry records **1988**: [WikiChip](https://en.wikichip.org/wiki/i386) dates the first 386SX-16 to June 16, 1988, which has not been checked against an Intel source. Both chips share one execution core. Real-address mode is checked against the SingleStepTests/80386 captures, which come from a physical 80386EX. Protected mode, paging, V86 mode and both bus units are checked by running DOS-era software in lockstep against a Bochs trace. See the [family overview](intel_80386/README.md).

### Intel — 80287 and 80387

The Intel 80287 entry records **by February 1983**, the date of its [data sheet](https://bitsavers.org/components/intel/_dataSheets/80287_Data_Sheet_Feb83.pdf). A 1982 introduction alongside the 80286 is commonly cited, but no Intel announcement was located. The 80387DX entry records **1987**: its data sheet, order 231920-002, is dated January 1987 and is reproduced in the [80387 Programmer's Reference Manual](https://ftp.mirrorservice.org/sites/www.bitsavers.org/components/intel/80386/231917-001_80387_Programmers_Reference_Manual_1987.pdf). The 80387SX date follows its data sheet 240225-002 (November 1988), as cited in the family issue. All three run on the shared x87 controller of the [8087](intel_8087/README.md). See the [80287](intel_80287/README.md) and [80387 family](intel_80387/README.md) overviews.

### Motorola — 6800, 6809, 68000

The Motorola 6800 entry records **1974 (March announcement)**: the [M6800 Microcomputer System announcement](https://en.wikipedia.org/wiki/Motorola_6800) is dated March 1974 with full production by year end; secondary sources differ on the exact day within March 1974, so only the month is claimed. Technical behavior follows the [M6800 Programming Reference Manual M68PRM(D), November 1976](https://bitsavers.trailing-edge.com/components/motorola/6800/Motorola_M6800_Programming_Reference_Manual_M68PRM(D)_Nov76.pdf) (bitsavers). See the [chip overview](motorola_6800/README.md).

The Motorola 6809 entry records **1978**; secondary sources agree on the year but differ on the month, so only the year is claimed. Technical behavior follows the Motorola MC6809 data sheet and programming manual, cross-checked against [MAME's m6809 core](https://github.com/mamedev/mame/blob/master/src/devices/cpu/m6809/m6809.h) (vector map) and the hardware-validated [reyco2000/6809_6309_code_tester](https://github.com/reyco2000/6809_6309_code_tester) programs. See the [chip overview](motorola_6809/README.md).

The Motorola 68000 entry records **1979 (September announcement)**; the September 1979 announcement is the commonly cited date and the exact day is not asserted. The design is work in progress: verification harness complete (SingleStepTests 680x0 suite, 1,000,060 single-instruction vectors), RTL skeleton lint/synthesis clean, instruction classes landing incrementally. See the [chip overview](motorola_68000/README.md).

The Motorola MC146818 entry records **By 1981\***: the earliest dated source located is the advance-information sheet in the Motorola *Microprocessors Data Manual* (1981), p. 4-1046; the revised sheet ADI-856-R1 appears in the 1983 *8-Bit Microprocessor and Peripheral Data* book. No announcement or first-shipment date was found. See the [chip overview](motorola_mc146818/README.md).

### Intel — support and peripheral devices (8237, 8251, 8253/8254, 8255, 8259, 8272, 8273, 8275, 8279)

The Intel 8237/8237A entry records **1979*** for the original 8237 family: the [May 1979 Intel 8237/8237-2 datasheet](https://web.cecs.pdx.edu/~mpj/llp/references/Intel-8237-dma.pdf) is dated by the [technical specification index](https://wiki.osdev.org/Technical_Specifications), and the [family history](https://en.wikipedia.org/wiki/Intel_8237) cites an Intel *Preview* announcement in May/June 1979. The exact introduction date of the later 8237A revision is not established; the year is not an A-revision launch claim. The design follows the [Intel 8237A datasheet](https://www.pcjs.org/documents/datasheets/intel/INTEL_8237A_DMA.pdf); implementation scope and uncertainties are documented in the [chip overview](intel_8237/README.md).

The AMD Am26xx entries use **1974*** for the parts documented in the [1974 AMD Data Book](../references/1974_AMD_Data_Book.pdf) (Am2600, Am2602, Am26L02, Am26S02, Am26123, Am2614, Am2615, Am26S10, Am26S11, Am26S12/S12A) and **1977*/1978*/1979*** for the parts whose earliest located dated AMD documentation is the [1977](https://www.bitsavers.org/components/amd/_dataBooks/1977_AMD_Linear_and_Interface_Data_Book.pdf), [1978](https://www.bitsavers.org/components/amd/_dataBooks/1978_AMD_Schottky_and_Low-Power_Schottky_Data_Book_including_Digital_Signal_Processing_Handbook_Second_Edition_197807.pdf) or [1979 Linear and Interface Data Book](../references/1979_AMD_Linear_and_Interface_Data_Book.pdf) (Am26LS31/LS32/LS33 1977; Am26LS29/LS30 1978; Am2616/Am2617/Am26L123 1979). These are earliest-located-documentation bounds, not exact commercial launch claims; availability may have preceded the books, and the uncertainty is retained rather than guessed. The Am26S02 contract is qualified across the 1974 preliminary sheet and the 1978 final printing (function table unchanged, pulse range narrowed from 40 ns to 28 ns). The Am26L123 has no dedicated datasheet page in the located sources; its contract is the 1979 selection guide's "Low-Power version 26123" composed with the Am26123 truth table, recorded in that member's assumption ledger. The monostable members model the documented trigger/clear/retrigger digital contract with a parameterized pulse width standing in for the external RC network; line-interface members model the pin, polarity and boolean contracts at zero delay. See the [family README](amd_am26xx/README.md) and each member's specification.

The Intel 8251/8251A entry uses **1975*** as the earliest located dated Intel documentation, not as a claim of an exact commercial launch date. The device appears as the 8251 Programmable Communication Interface in Intel's [September 1975 8080 Microcomputer Systems User's Manual](https://archive.org/details/bitsavers_intelMCS80ocomputerSystemsUsersManual197509_43049640). Dated Intel references for the later variants are narrower and later: per the [8251 historical summary](https://en.wikipedia.org/wiki/Intel_8251), an industrial-grade `ID8251` appears in the March/April 1979 *Intel Preview* and the 8251A in the May/June 1980 issue, neither of which is necessarily an introduction date. Availability may therefore have preceded or followed those documents, so the uncertainty is retained rather than guessed. Technical behavior is sourced from the [Intel 8251A datasheet reproduction](https://www.alldatasheet.com/datasheet-pdf/pdf/66096/INTEL/8251A.html), cross-checked against the [NJIT EE395 8251A programming notes](https://web.njit.edu/~gilhc/EE395/8251int.htm), and summarized in the design's [specification](intel_8251/spec/spec.md).

The Intel 8253/8254 entry uses **1975*** and **1982*** as the earliest located dated Intel documentation for each device, not as exact commercial launch claims. The 8253 appears in Intel's [September 1975 8080 systems manual](https://archive.org/details/intel8080microco00inte), while Intel's [1982 Systems Data Catalog](https://archive.org/stream/bitsavers_inteldataBCatalog_75793335/1982_Systems_Data_Catalog_djvu.txt) contains preliminary 8254 material. Availability may have preceded those documents, so the uncertainty is retained. Technical behavior is documented in the design's [specification](intel_8253_8254/spec/spec.md). Original IBM Model 30 POST also validates Mode 0 count rewrites; the [failure note](../failure_notes/2026-10-15-pit-mode0-rearm.md) records the required OUT edge and added regression.

The Intel 8255 entry uses **1975*** as the earliest located dated Intel documentation, not as a claim of an exact commercial launch date. Historical summaries place development in the first half of the 1970s, a September 1975 Intel systems manual documents the device, and the [Computer History Museum catalogs an Intel 8255A applications note from 1976](https://www.computerhistory.org/collections/catalog/102671978). The precise introduction date may be earlier; this uncertainty is retained rather than guessed. Technical behavior is sourced from the [Intel datasheet reproduction](https://www.cambridge.org/core/books/ibmpc-in-the-laboratory/8255-programmable-peripheral-interface-data-sheets/1B5F5ABF95580D00D463BA07BF9A892A) and the design's [specification](intel_8255/spec/spec.md).

The Intel 8259/8259A entry records **1976**, the year the 8259 was introduced as part of Intel's MCS-85 family, per the [8259 historical summary](https://en.wikipedia.org/wiki/Intel_8259). The exact commercial launch date within 1976 was not established, so the index records the year rather than a month-level date. The later 8259A added 8086/8088 mode and became a fixture of the IBM PC/AT interrupt architecture. Technical behavior is sourced from the [Intel 8259A datasheet reproduction](https://www.pcjs.org/documents/datasheets/intel/INTEL_8259A_PIC.pdf) and the [Intel "Programming the 8259A" application note](http://www.idc-online.com/technical_references/pdfs/electronic_engineering/Programming_THE_8259A.pdf), summarized in the design's [specification](intel_8259/spec/spec.md).

The Intel 8272/8272A entry uses **1980*** and **1982*** as the earliest located dated Intel documentation, not exact commercial launch claims. A January 1980 Intel 8272 sheet is reproduced in the [CompuPro Disk 1 manual](https://www.bitsavers.org/pdf/compupro/Storage/171_DISK1/171F_Disk_1_Technical_Manual_1982.pdf); the [8272A preliminary sheet](https://www.threedee.com/jcm/terak/docs/Intel%208272A%20Floppy%20Controller.pdf) carries Â©1982. Exact first-shipment dates were not established. See the [design overview](intel_8272/README.md) for its decoded-media scope and sources.

The Intel 8273 entry uses **1977*** for announced availability: Intel's [advertisement in Electronic Design, November 22, 1977](https://device.report/m/8bc5b6376694b97e23c2f7405d8292f666953225fb3eb6506aa146bfc391ae7c) lists the 8273 with fourth-quarter 1977 availability. An exact first-shipment date was not established. The [design overview](intel_8273/README.md) describes the sourced programming model, real serial framing and functional boundaries.

The Intel 8275 entry records **1977*** for public introduction: the contemporary [May 26, 1977 Electronics report](https://www.worldradiohistory.com/Archive-Electronics/70s/77/Electronics-1977-05-26.pdf) describes the new controller and says sample quantities are forthcoming. This does not establish an exact first-shipment date. The design follows Intel's [8275 AFN-00224B datasheet scan](intel_8275/references/intel_8275.pdf); see the [overview](intel_8275/README.md) and [specification](intel_8275/spec/spec.md) for sources and implementation boundaries.

The 8279 entry uses **1977*** because a contemporary [May 26, 1977 *Electronics* report](https://www.worldradiohistory.com/Archive-Electronics/70s/77/Electronics-1977-05-26.pdf) describes the new 8279 keyboard/display interface. This establishes public availability by that date but not an exact first-shipment date. The digital programming model follows the [Intel 8279/8279-5 data sheet](https://datasheets.pl/elementy_czynne/IC/8/8279.pdf) and is detailed in the [design specification](intel_8279/spec/spec.md).

### MOS Technology â€” 6502

The MOS Technology 6502 entry records **1975**, supported by the [IEEE historical exhibit](https://history.ieee.org/programs/ieee-global-museum/microchips-that-shook-the-world/). The exact commercial introduction date is not asserted; the index records the year rather than a month-level date. Instruction behavior is grounded in MOS Technology's [January 1976 programming manual](https://www.bitsavers.org/components/mosTechnology/6500-50A_MCS6500pgmManJan76.pdf), and cycle timing must be checked against its [hardware manual](https://archive.6502.org/books/mcs6500_family_hardware_manual.pdf); see the [chip overview](mos_6502_family/mos_6502//README.md).

### Texas Instruments â€” 74181

The 74181 entry uses **1970** as the introduction year. Historical references differ on the exact month, so the index intentionally records the year rather than a month-level date. The year is supported by the [74181 historical summary](https://en.wikipedia.org/wiki/74181) and [Ken Shirriff's historical analysis](https://www.righto.com/2017/03/inside-vintage-74181-alu-chip.html). Technical device information is available from [Texas Instruments' SN54S181 product page](https://www.ti.com/product/SN54S181) and the design's [specification](ttl_74xx/spec/spec.md).

Source material is summarized and rephrased for licensing compliance.


The Intel 8042 entry records **By 1983\***: no Intel document located so far dates the UPI-42's introduction. The April 1980 [UPI-41A User's Manual](https://mark-ogden.uk/files/intel/publications/9800504-02B%20UPI-41A%20Users%20Manual%20Apr%2080.pdf) covers only the 1K 8041A/8741A, and MAME dates the IBM PC AT keyboard-controller ROM 1503033 that runs on an 8042 to 1983 ([at_keybc.cpp](https://github.com/mamedev/mame/blob/master/src/devices/machine/at_keybc.cpp)). The AT itself was announced in 1984. Technical behavior is sourced in the design's [specification](intel_mcs48/intel_8042/spec/spec.md).
## Design documentation

Each chip folder contains its own historical overview, specification, implementation plans, RTL, verification environment, formal properties, scripts, and reports. Start with the chip folder's `README.md` for historical context and links to its Markdown documentation.

## System integration updates

The [1983 IBM XT platform](../system/ibm_pc_xt_5160/README.md) uses the Intel
8086 core's additional ESC/WAIT observation outputs and the Intel 8087's
execution-gated numeric datapaths. The chip introduction years and respective
architectural verification boundaries above remain unchanged.

### Apple â€” revision-0 support packages

The grouped support-package entry records **1977 board use**, established by
the [Apple II Reference Manual](https://apple2history.org/dl/Apple_II_Redbook.pdf),
rather than asserting a common first-introduced year for the individual TTL,
RAM, ROM and analog parts. Individual variant dates remain unestablished;
see the [package overview](apple_ii_chips/README.md).

Apple IIe board integration now exercises the unchanged original ROM, BASIC and
80-column firmware. Primary-manual corrections to Cxxx ROM selection and
read-side video switches are documented in the [platform](../system/apple_iie/)
and [post-mortem](../failure_notes/2026-10-19-apple-iie-rom-switches.md).

## Numbered 74-series digital functions

All functions are grouped in [ttl_74xx](ttl_74xx/README.md). Unknown* records an unestablished first-introduced year; manufacturer sources and normalized interface contracts are linked per part. The extended inventory includes numbers above 74299 and wide-bus parts. See the
[coverage report](ttl_74xx/report/extended_report.md) for pending digital functions
and analog exclusions. Pending entries are not completed designs.

| First introduced | Chip | Function | Design/specification |
|---|---|---|---|
| Unknown* | 74x00 | quad 2-input NAND gate | [ttl_74x00](ttl_74xx/spec/chips/ttl_74x00.md) |
| Unknown* | 74x01 | quad 2-input NAND gate; different pinout for 74H01 | [ttl_74x01](ttl_74xx/spec/chips/ttl_74x01.md) |
| Unknown* | 74x02 | quad 2-input NOR gate | [ttl_74x02](ttl_74xx/spec/chips/ttl_74x02.md) |
| Unknown* | 74x03 | quad 2-input NAND gate | [ttl_74x03](ttl_74xx/spec/chips/ttl_74x03.md) |
| Unknown* | 74x04 | hex inverter gate | [ttl_74x04](ttl_74xx/spec/chips/ttl_74x04.md) |
| Unknown* | 74x05 | hex inverter gate | [ttl_74x05](ttl_74xx/spec/chips/ttl_74x05.md) |
| Unknown* | 74x06 | hex inverter gate | [ttl_74x06](ttl_74xx/spec/chips/ttl_74x06.md) |
| Unknown* | 74x07 | hex buffer gate | [ttl_74x07](ttl_74xx/spec/chips/ttl_74x07.md) |
| Unknown* | 74x08 | quad 2-input AND gate | [ttl_74x08](ttl_74xx/spec/chips/ttl_74x08.md) |
| Unknown* | 74x09 | quad 2-input AND gate | [ttl_74x09](ttl_74xx/spec/chips/ttl_74x09.md) |
| Unknown* | 74x10 | triple 3-input NAND gate | [ttl_74x10](ttl_74xx/spec/chips/ttl_74x10.md) |
| Unknown* | 74x11 | triple 3-input AND gate | [ttl_74x11](ttl_74xx/spec/chips/ttl_74x11.md) |
| Unknown* | 74x12 | triple 3-input NAND gate | [ttl_74x12](ttl_74xx/spec/chips/ttl_74x12.md) |
| Unknown* | 74x13 | dual 4-input NAND gate | [ttl_74x13](ttl_74xx/spec/chips/ttl_74x13.md) |
| Unknown* | 74x14 | hex inverter gate | [ttl_74x14](ttl_74xx/spec/chips/ttl_74x14.md) |
| Unknown* | 74x15 | triple 3-input AND gate | [ttl_74x15](ttl_74xx/spec/chips/ttl_74x15.md) |
| Unknown* | 74x16 | hex inverter gate | [ttl_74x16](ttl_74xx/spec/chips/ttl_74x16.md) |
| Unknown* | 74x17 | hex buffer gate | [ttl_74x17](ttl_74xx/spec/chips/ttl_74x17.md) |
| Unknown* | 74x18 | dual 4-input NAND gate | [ttl_74x18](ttl_74xx/spec/chips/ttl_74x18.md) |
| Unknown* | 74x19 | hex inverter gate | [ttl_74x19](ttl_74xx/spec/chips/ttl_74x19.md) |
| Unknown* | 74x20 | dual 4-input NAND gate | [ttl_74x20](ttl_74xx/spec/chips/ttl_74x20.md) |
| Unknown* | 74x21 | dual 4-input AND gate | [ttl_74x21](ttl_74xx/spec/chips/ttl_74x21.md) |
| Unknown* | 74x22 | dual 4-input NAND gate | [ttl_74x22](ttl_74xx/spec/chips/ttl_74x22.md) |
| Unknown* | 74x23 | dual 4-input NOR gate with strobe, one gate expandable with 74x60 | [ttl_74x23](ttl_74xx/spec/chips/ttl_74x23.md) |
| Unknown* | 74x24 | quad 2-input NAND gate | [ttl_74x24](ttl_74xx/spec/chips/ttl_74x24.md) |
| Unknown* | 74x25 | dual 4-input NOR gate with strobe | [ttl_74x25](ttl_74xx/spec/chips/ttl_74x25.md) |
| Unknown* | 74x26 | quad 2-input NAND gate | [ttl_74x26](ttl_74xx/spec/chips/ttl_74x26.md) |
| Unknown* | 74x27 | triple 3-input NOR gate | [ttl_74x27](ttl_74xx/spec/chips/ttl_74x27.md) |
| Unknown* | 74x28 | quad 2-input NOR gate | [ttl_74x28](ttl_74xx/spec/chips/ttl_74x28.md) |
| Unknown* | 74x29 | dual 4-input NOR gate | [ttl_74x29](ttl_74xx/spec/chips/ttl_74x29.md) |
| Unknown* | 74x30 | single 8-input NAND gate | [ttl_74x30](ttl_74xx/spec/chips/ttl_74x30.md) |
| Unknown* | 74x32 | quad 2-input OR gate | [ttl_74x32](ttl_74xx/spec/chips/ttl_74x32.md) |
| Unknown* | 74x33 | quad 2-input NOR gate | [ttl_74x33](ttl_74xx/spec/chips/ttl_74x33.md) |
| Unknown* | 74x34 | hex buffer gate | [ttl_74x34](ttl_74xx/spec/chips/ttl_74x34.md) |
| Unknown* | 74x35 | hex buffer gate | [ttl_74x35](ttl_74xx/spec/chips/ttl_74x35.md) |
| Unknown* | 74x36 | quad 2-input NOR gate (different pinout than 7402) | [ttl_74x36](ttl_74xx/spec/chips/ttl_74x36.md) |
| Unknown* | 74x37 | quad 2-input NAND gate | [ttl_74x37](ttl_74xx/spec/chips/ttl_74x37.md) |
| Unknown* | 74x38 | quad 2-input NAND gate | [ttl_74x38](ttl_74xx/spec/chips/ttl_74x38.md) |
| Unknown* | 74x39 | quad 2-input NAND gate (different pinout than 7438) | [ttl_74x39](ttl_74xx/spec/chips/ttl_74x39.md) |
| Unknown* | 74x40 | dual 4-input NAND gate | [ttl_74x40](ttl_74xx/spec/chips/ttl_74x40.md) |
| Unknown* | 74x41 | BCD to decimal decoder / Nixie tube driver | [ttl_74x41](ttl_74xx/spec/chips/ttl_74x41.md) |
| Unknown* | 74x42 | BCD to decimal decoder | [ttl_74x42](ttl_74xx/spec/chips/ttl_74x42.md) |
| Unknown* | 74x43 | excess-3 to decimal decoder | [ttl_74x43](ttl_74xx/spec/chips/ttl_74x43.md) |
| Unknown* | 74x44 | Gray code to decimal decoder | [ttl_74x44](ttl_74xx/spec/chips/ttl_74x44.md) |
| Unknown* | 74x45 | BCD to decimal decoder/driver | [ttl_74x45](ttl_74xx/spec/chips/ttl_74x45.md) |
| Unknown* | 74x46 | BCD to 7-segment display decoder/driver | [ttl_74x46](ttl_74xx/spec/chips/ttl_74x46.md) |
| Unknown* | 74x47 | BCD to 7-segment decoder/driver | [ttl_74x47](ttl_74xx/spec/chips/ttl_74x47.md) |
| Unknown* | 74x48 | BCD to 7-segment decoder/driver | [ttl_74x48](ttl_74xx/spec/chips/ttl_74x48.md) |
| Unknown* | 74x49 | BCD to 7-segment decoder/driver | [ttl_74x49](ttl_74xx/spec/chips/ttl_74x49.md) |
| Unknown* | 74x50 | dual 2-2-input AND-OR-Invert gate, one gate expandable | [ttl_74x50](ttl_74xx/spec/chips/ttl_74x50.md) |
| Unknown* | 7451 | dual 2-2-input AND-OR-Invert (AOI) gate | [ttl_7451](ttl_74xx/spec/chips/ttl_7451.md) |
| Unknown* | 74L51 | 3-3-input AND-OR-Invert gate and 2-2-input AND-OR-Invert gate | [ttl_74l51](ttl_74xx/spec/chips/ttl_74l51.md) |
| Unknown* | 74x52 | 3-2-2-2-input AND-OR gate, expandable with 74x61 | [ttl_74x52](ttl_74xx/spec/chips/ttl_74x52.md) |
| Unknown* | 7453 | 2-2-2-2-input AND-OR-Invert gate, expandable | [ttl_7453](ttl_74xx/spec/chips/ttl_7453.md) |
| Unknown* | 74H53 | 3-2-2-2-input AND-OR-Invert gate, expandable | [ttl_74h53](ttl_74xx/spec/chips/ttl_74h53.md) |
| Unknown* | 7454 | 2-2-2-2-input AND-OR-Invert gate | [ttl_7454](ttl_74xx/spec/chips/ttl_7454.md) |
| Unknown* | 74H54 | 3-2-2-2-input AND-OR-Invert gate | [ttl_74h54](ttl_74xx/spec/chips/ttl_74h54.md) |
| Unknown* | 74L54 | 3-3-2-2-input AND-OR-Invert gate | [ttl_74l54](ttl_74xx/spec/chips/ttl_74l54.md) |
| Unknown* | 74x55 | 4-4-input AND-OR-Invert gate, 74H55 is expandable | [ttl_74x55](ttl_74xx/spec/chips/ttl_74x55.md) |
| Unknown* | 74x56 | 50:1 frequency divider | [ttl_74x56](ttl_74xx/spec/chips/ttl_74x56.md) |
| Unknown* | 74x57 | 60:1 frequency divider | [ttl_74x57](ttl_74xx/spec/chips/ttl_74x57.md) |
| Unknown* | 74x58 | 3-3-input AND-OR gate and 2-2-input AND-OR gate | [ttl_74x58](ttl_74xx/spec/chips/ttl_74x58.md) |
| Unknown* | 74x59 | dual 3-2-input AND-OR-Invert gate | [ttl_74x59](ttl_74xx/spec/chips/ttl_74x59.md) |
| Unknown* | 74x60 | dual 4-input expander for 74x23, 74x50, 74x53, 74x55 | [ttl_74x60](ttl_74xx/spec/chips/ttl_74x60.md) |
| Unknown* | 74x61 | triple 3-input expander for 74x52 | [ttl_74x61](ttl_74xx/spec/chips/ttl_74x61.md) |
| Unknown* | 74x62 | 3-3-2-2-input AND-OR expander for 74x50, 74x53, 74x55 | [ttl_74x62](ttl_74xx/spec/chips/ttl_74x62.md) |
| Unknown* | 74x63 | hex current sensing interface gates | [ttl_74x63](ttl_74xx/spec/chips/ttl_74x63.md) |
| Unknown* | 74x64 | 4-3-2-2-input AND-OR-Invert gate | [ttl_74x64](ttl_74xx/spec/chips/ttl_74x64.md) |
| Unknown* | 74x65 | 4-3-2-2 input AND-OR-Invert gate | [ttl_74x65](ttl_74xx/spec/chips/ttl_74x65.md) |
| Unknown* | 74x67 | AND gated J-K master-slave flip-flop, asynchronous preset and clear (improved 74L72) | [ttl_74x67](ttl_74xx/spec/chips/ttl_74x67.md) |
| Unknown* | 74L68 | dual J-K flip-flop, asynchronous clear (improved 74L73) | [ttl_74l68](ttl_74xx/spec/chips/ttl_74l68.md) |
| Unknown* | 74LS68 | dual 4-bit decade counters | [ttl_74ls68](ttl_74xx/spec/chips/ttl_74ls68.md) |
| Unknown* | 74L69 | dual J-K flip-flop, asynchronous preset, shared clock and clear | [ttl_74l69](ttl_74xx/spec/chips/ttl_74l69.md) |
| Unknown* | 74LS69 | dual 4-bit binary counters | [ttl_74ls69](ttl_74xx/spec/chips/ttl_74ls69.md) |
| Unknown* | 74x70 | AND-gated positive-edge-triggered J-K flip-flop, asynchronous preset and clear | [ttl_74x70](ttl_74xx/spec/chips/ttl_74x70.md) |
| Unknown* | 74H71 | AND-OR-gated J-K master-slave flip-flop, preset | [ttl_74h71](ttl_74xx/spec/chips/ttl_74h71.md) |
| Unknown* | 74L71 | AND-gated R-S master-slave flip-flop, preset and clear | [ttl_74l71](ttl_74xx/spec/chips/ttl_74l71.md) |
| Unknown* | 74x72 | AND gated J-K master-slave flip-flop, asynchronous preset and clear | [ttl_74x72](ttl_74xx/spec/chips/ttl_74x72.md) |
| Unknown* | 74x73 | dual J-K flip-flop, asynchronous clear | [ttl_74x73](ttl_74xx/spec/chips/ttl_74x73.md) |
| Unknown* | 74x74 | dual D positive-edge-triggered flip-flop, asynchronous clear & preset, Q & /Q outputs | [ttl_74x74](ttl_74xx/spec/chips/ttl_74x74.md) |
| Unknown* | 74x75 | 4-bit bistable latch, complementary outputs | [ttl_74x75](ttl_74xx/spec/chips/ttl_74x75.md) |
| Unknown* | 74x76 | dual J-K flip-flop, asynchronous preset and clear | [ttl_74x76](ttl_74xx/spec/chips/ttl_74x76.md) |
| Unknown* | 74x77 | 4-bit bistable latch | [ttl_74x77](ttl_74xx/spec/chips/ttl_74x77.md) |
| Unknown* | 74H78 | dual positive-pulse-triggered J-K flip-flop, preset, shared clock and clear | [ttl_74h78](ttl_74xx/spec/chips/ttl_74h78.md) |
| Unknown* | 74L78 | dual positive-pulse-triggered J-K flip-flop, preset, shared clock and clear | [ttl_74l78](ttl_74xx/spec/chips/ttl_74l78.md) |
| Unknown* | 74LS78 | dual negative-edge-triggered J-K flip-flop, preset, shared clock and clear | [ttl_74ls78](ttl_74xx/spec/chips/ttl_74ls78.md) |
| Unknown* | 74x79 | dual D positive-edge-triggered flip-flop, asynchronous preset and clear | [ttl_74x79](ttl_74xx/spec/chips/ttl_74x79.md) |
| Unknown* | 74x80 | gated full adder | [ttl_74x80](ttl_74xx/spec/chips/ttl_74x80.md) |
| Unknown* | 74x81 | 16-bit RAM | [ttl_74x81](ttl_74xx/spec/chips/ttl_74x81.md) |
| Unknown* | 74x82 | 2-bit binary full adder | [ttl_74x82](ttl_74xx/spec/chips/ttl_74x82.md) |
| Unknown* | 74x83 | 4-bit binary full adder | [ttl_74x83](ttl_74xx/spec/chips/ttl_74x83.md) |
| Unknown* | 74x84 | 16-bit RAM | [ttl_74x84](ttl_74xx/spec/chips/ttl_74x84.md) |
| Unknown* | 74x85 | 4-bit magnitude comparator | [ttl_74x85](ttl_74xx/spec/chips/ttl_74x85.md) |
| Unknown* | 74x86 | quad 2-input XOR gate | [ttl_74x86](ttl_74xx/spec/chips/ttl_74x86.md) |
| Unknown* | 74x87 | 4-bit true/complement/zero/one element | [ttl_74x87](ttl_74xx/spec/chips/ttl_74x87.md) |
| Unknown* | 74x88 | 256-bit ROM (32x8) | [ttl_74x88](ttl_74xx/spec/chips/ttl_74x88.md) |
| Unknown* | 74x89 | 64-bit RAM (16x4), 4 data inputs, 4 inverted data outputs | [ttl_74x89](ttl_74xx/spec/chips/ttl_74x89.md) |
| Unknown* | 74x90 | decade counter (separate divide-by-2 and divide-by-5 sections) | [ttl_74x90](ttl_74xx/spec/chips/ttl_74x90.md) |
| Unknown* | 74x91 | 8-bit shift register, serial in, serial out, gated input | [ttl_74x91](ttl_74xx/spec/chips/ttl_74x91.md) |
| Unknown* | 74x92 | divide-by-12 counter (separate divide-by-2 and divide-by-6 sections) | [ttl_74x92](ttl_74xx/spec/chips/ttl_74x92.md) |
| Unknown* | 74x93 | 4-bit binary counter (separate divide-by-2 and divide-by-8 sections); different pinout for 74L93 | [ttl_74x93](ttl_74xx/spec/chips/ttl_74x93.md) |
| Unknown* | 74x94 | 4-bit shift register, dual asynchronous presets | [ttl_74x94](ttl_74xx/spec/chips/ttl_74x94.md) |
| Unknown* | 74x95 | 4-bit shift register, parallel in, parallel out, serial input; different pinout for 74L95 | [ttl_74x95](ttl_74xx/spec/chips/ttl_74x95.md) |
| Unknown* | 74x96 | 5-bit parallel-in/parallel-out shift register, asynchronous preset | [ttl_74x96](ttl_74xx/spec/chips/ttl_74x96.md) |
| Unknown* | 74x97 | synchronous 6-bit binary rate multiplier | [ttl_74x97](ttl_74xx/spec/chips/ttl_74x97.md) |
| Unknown* | 74x98 | 4-bit data selector/storage register | [ttl_74x98](ttl_74xx/spec/chips/ttl_74x98.md) |
| Unknown* | 74x99 | 4-bit bidirectional universal shift register | [ttl_74x99](ttl_74xx/spec/chips/ttl_74x99.md) |
| Unknown* | 74x100 | dual 4-bit bistable latch | [ttl_74x100](ttl_74xx/spec/chips/ttl_74x100.md) |
| Unknown* | 74x101 | AND-OR-gated J-K negative-edge-triggered flip-flop, preset | [ttl_74x101](ttl_74xx/spec/chips/ttl_74x101.md) |
| Unknown* | 74x102 | AND-gated J-K negative-edge-triggered flip-flop, preset and clear | [ttl_74x102](ttl_74xx/spec/chips/ttl_74x102.md) |
| Unknown* | 74x103 | dual J-K negative-edge-triggered flip-flop, clear | [ttl_74x103](ttl_74xx/spec/chips/ttl_74x103.md) |
| Unknown* | 74x104 | J-K master-slave flip-flop | [ttl_74x104](ttl_74xx/spec/chips/ttl_74x104.md) |
| Unknown* | 74x105 | J-K master-slave flip-flop, J2 and K2 inverted | [ttl_74x105](ttl_74xx/spec/chips/ttl_74x105.md) |
| Unknown* | 74x106 | dual J-K negative-edge-triggered flip-flop, preset and clear | [ttl_74x106](ttl_74xx/spec/chips/ttl_74x106.md) |
| Unknown* | 74x107 | dual J-K flip-flop, clear | [ttl_74x107](ttl_74xx/spec/chips/ttl_74x107.md) |
| Unknown* | 74x108 | dual J-K negative-edge-triggered flip-flop, preset, shared clock and clear | [ttl_74x108](ttl_74xx/spec/chips/ttl_74x108.md) |
| Unknown* | 74x109 | dual J-NotK positive-edge-triggered flip-flop, clear and preset | [ttl_74x109](ttl_74xx/spec/chips/ttl_74x109.md) |
| Unknown* | 74x110 | AND-gated J-K master-slave flip-flop, data lockout | [ttl_74x110](ttl_74xx/spec/chips/ttl_74x110.md) |
| Unknown* | 74x111 | dual J-K master-slave flip-flop, data lockout, reset, set | [ttl_74x111](ttl_74xx/spec/chips/ttl_74x111.md) |
| Unknown* | 74x112 | dual J-K negative-edge-triggered flip-flop, clear & preset, Q & /Q outputs | [ttl_74x112](ttl_74xx/spec/chips/ttl_74x112.md) |
| Unknown* | 74x113 | dual J-K negative-edge-triggered flip-flop, preset | [ttl_74x113](ttl_74xx/spec/chips/ttl_74x113.md) |
| Unknown* | 74x114 | dual J-K negative-edge-triggered flip-flop, preset, shared clock and clear | [ttl_74x114](ttl_74xx/spec/chips/ttl_74x114.md) |
| Unknown* | 74x115 | dual J-K master-slave flip-flop, data lockout, reset | [ttl_74x115](ttl_74xx/spec/chips/ttl_74x115.md) |
| Unknown* | 74116 | dual 4-bit latch, clear | [ttl_74116](ttl_74xx/spec/chips/ttl_74116.md) |
| Unknown* | 74H116 | AND-gated J-K flip flop | [ttl_74h116](ttl_74xx/spec/chips/ttl_74h116.md) |
| Unknown* | 74x117 | AND-gated J-K flip flop, one J and K input inverted | [ttl_74x117](ttl_74xx/spec/chips/ttl_74x117.md) |
| Unknown* | 74x118 | hex set/reset latch, shared reset | [ttl_74x118](ttl_74xx/spec/chips/ttl_74x118.md) |
| Unknown* | 74119 | hex set/reset latch | [ttl_74119](ttl_74xx/spec/chips/ttl_74119.md) |
| Unknown* | 74H119 | dual J-K flip-flop, shared clock and clear | [ttl_74h119](ttl_74xx/spec/chips/ttl_74h119.md) |
| Unknown* | 74120 | dual pulse synchronizer/drivers | [ttl_74120](ttl_74xx/spec/chips/ttl_74120.md) |
| Unknown* | 74H120 | dual J-K flip-flop, separate clock inputs | [ttl_74h120](ttl_74xx/spec/chips/ttl_74h120.md) |
| Unknown* | 74x125 | quad bus buffer, negative enable | [ttl_74x125](ttl_74xx/spec/chips/ttl_74x125.md) |
| Unknown* | 74x126 | quad bus buffer, positive enable | [ttl_74x126](ttl_74xx/spec/chips/ttl_74x126.md) |
| Unknown* | 74x128 | quad 2-input NOR gate | [ttl_74x128](ttl_74xx/spec/chips/ttl_74x128.md) |
| Unknown* | 74131 | quad 2-input AND gate | [ttl_74131](ttl_74xx/spec/chips/ttl_74131.md) |
| Unknown* | 74x132 | quad 2-input NAND gate | [ttl_74x132](ttl_74xx/spec/chips/ttl_74x132.md) |
| Unknown* | 74x133 | single 13-input NAND gate | [ttl_74x133](ttl_74xx/spec/chips/ttl_74x133.md) |
| Unknown* | 74x134 | single 12-input NAND gate | [ttl_74x134](ttl_74xx/spec/chips/ttl_74x134.md) |
| Unknown* | 74x135 | quad XOR/XNOR gate, two inputs to select logic type | [ttl_74x135](ttl_74xx/spec/chips/ttl_74x135.md) |
| Unknown* | 74x136 | quad 2-input XOR gate | [ttl_74x136](ttl_74xx/spec/chips/ttl_74x136.md) |
| Unknown* | 74x137 | 3-to-8 line decoder/demultiplexer, address latch, inverting outputs | [ttl_74x137](ttl_74xx/spec/chips/ttl_74x137.md) |
| Unknown* | 74x138 | 3-to-8 line decoder/demultiplexer, inverting outputs | [ttl_74x138](ttl_74xx/spec/chips/ttl_74x138.md) |
| Unknown* | 74x139 | dual 2-to-4 line decoder/demultiplexer, inverting outputs | [ttl_74x139](ttl_74xx/spec/chips/ttl_74x139.md) |
| Unknown* | 74x140 | dual 4-input NAND gate | [ttl_74x140](ttl_74xx/spec/chips/ttl_74x140.md) |
| Unknown* | 74x141 | BCD to decimal decoder/driver for cold-cathode indicator / Nixie tube | [ttl_74x141](ttl_74xx/spec/chips/ttl_74x141.md) |
| Unknown* | 74x142 | decade counter/latch/decoder/driver for Nixie tubes | [ttl_74x142](ttl_74xx/spec/chips/ttl_74x142.md) |
| Unknown* | 74x143 | decade counter/latch/decoder/7-segment driver | [ttl_74x143](ttl_74xx/spec/chips/ttl_74x143.md) |
| Unknown* | 74x144 | decade counter/latch/decoder/7-segment driver | [ttl_74x144](ttl_74xx/spec/chips/ttl_74x144.md) |
| Unknown* | 74x145 | BCD to decimal decoder/driver | [ttl_74x145](ttl_74xx/spec/chips/ttl_74x145.md) |
| Unknown* | 74x146 | 3-to-8 line decoder | [ttl_74x146](ttl_74xx/spec/chips/ttl_74x146.md) |
| Unknown* | 74x147 | 10-line to 4-line priority encoder | [ttl_74x147](ttl_74xx/spec/chips/ttl_74x147.md) |
| Unknown* | 74x148 | 8-line to 3-line priority encoder | [ttl_74x148](ttl_74xx/spec/chips/ttl_74x148.md) |
| Unknown* | 74x149 | 8-line to 8-line priority encoder | [ttl_74x149](ttl_74xx/spec/chips/ttl_74x149.md) |
| Unknown* | 74x150 | 16-line to 1-line data selector/multiplexer | [ttl_74x150](ttl_74xx/spec/chips/ttl_74x150.md) |
| Unknown* | 74x151 | 8-line to 1-line data selector/multiplexer | [ttl_74x151](ttl_74xx/spec/chips/ttl_74x151.md) |
| Unknown* | 74x152 | 8-line to 1-line data selector/multiplexer, inverting output | [ttl_74x152](ttl_74xx/spec/chips/ttl_74x152.md) |
| Unknown* | 74x153 | dual 4-line to 1-line data selector/multiplexer, non-inverting outputs | [ttl_74x153](ttl_74xx/spec/chips/ttl_74x153.md) |
| Unknown* | 74x154 | 4-to-16 line decoder/demultiplexer, inverting outputs | [ttl_74x154](ttl_74xx/spec/chips/ttl_74x154.md) |
| Unknown* | 74x155 | dual 2-to-4 line decoder/demultiplexer, inverting outputs | [ttl_74x155](ttl_74xx/spec/chips/ttl_74x155.md) |
| Unknown* | 74x156 | dual 2-to-4 line decoder/demultiplexer, inverting outputs | [ttl_74x156](ttl_74xx/spec/chips/ttl_74x156.md) |
| Unknown* | 74x157 | quad 2-line to 1-line data selector/multiplexer, non-inverting outputs | [ttl_74x157](ttl_74xx/spec/chips/ttl_74x157.md) |
| Unknown* | 74x158 | quad 2-line to 1-line data selector/multiplexer, inverting outputs | [ttl_74x158](ttl_74xx/spec/chips/ttl_74x158.md) |
| Unknown* | 74x159 | 4-to-16 line decoder/demultiplexer | [ttl_74x159](ttl_74xx/spec/chips/ttl_74x159.md) |
| Unknown* | 74x160 | synchronous presettable 4-bit decade counter, asynchronous clear | [ttl_74x160](ttl_74xx/spec/chips/ttl_74x160.md) |
| Unknown* | 74x161 | synchronous presettable 4-bit binary counter, asynchronous clear | [ttl_74x161](ttl_74xx/spec/chips/ttl_74x161.md) |
| Unknown* | 74x162 | synchronous presettable 4-bit decade counter, synchronous clear | [ttl_74x162](ttl_74xx/spec/chips/ttl_74x162.md) |
| Unknown* | 74x163 | synchronous presettable 4-bit binary counter, synchronous clear | [ttl_74x163](ttl_74xx/spec/chips/ttl_74x163.md) |
| Unknown* | 74x164 | 8-bit serial-in parallel-out (SIPO) shift register, asynchronous clear, not output latch | [ttl_74x164](ttl_74xx/spec/chips/ttl_74x164.md) |
| Unknown* | 74x165 | 8-bit parallel-in serial-out (PISO) shift register, parallel load, complementary outputs | [ttl_74x165](ttl_74xx/spec/chips/ttl_74x165.md) |
| Unknown* | 74x166 | parallel-load 8-bit shift register | [ttl_74x166](ttl_74xx/spec/chips/ttl_74x166.md) |
| Unknown* | 74x167 | synchronous decade rate multiplier | [ttl_74x167](ttl_74xx/spec/chips/ttl_74x167.md) |
| Unknown* | 74x168 | synchronous presettable 4-bit up/down decade counter | [ttl_74x168](ttl_74xx/spec/chips/ttl_74x168.md) |
| Unknown* | 74x169 | synchronous presettable 4-bit up/down binary counter | [ttl_74x169](ttl_74xx/spec/chips/ttl_74x169.md) |
| Unknown* | 74x170 | 16-bit register file (4x4) | [ttl_74x170](ttl_74xx/spec/chips/ttl_74x170.md) |
| Unknown* | 74x171 | quad D flip-flops, shared clock and clear | [ttl_74x171](ttl_74xx/spec/chips/ttl_74x171.md) |
| Unknown* | 74x172 | 16-bit multiple port register file (8x2) | [ttl_74x172](ttl_74xx/spec/chips/ttl_74x172.md) |
| Unknown* | 74x173 | quad D flip-flop, shared clock and asynchronous clear and enable, Q & /Q outputs | [ttl_74x173](ttl_74xx/spec/chips/ttl_74x173.md) |
| Unknown* | 74x174 | hex D flip-flop, shared clock and asynchronous clear, Q outputs | [ttl_74x174](ttl_74xx/spec/chips/ttl_74x174.md) |
| Unknown* | 74x175 | quad D edge-triggered flip-flop, shared clock and asynchronous clear, Q & /Q outputs | [ttl_74x175](ttl_74xx/spec/chips/ttl_74x175.md) |
| Unknown* | 74x176 | presettable decade (bi-quinary) counter/latch | [ttl_74x176](ttl_74xx/spec/chips/ttl_74x176.md) |
| Unknown* | 74x177 | presettable binary counter/latch | [ttl_74x177](ttl_74xx/spec/chips/ttl_74x177.md) |
| Unknown* | 74x178 | 4-bit parallel-access shift register | [ttl_74x178](ttl_74xx/spec/chips/ttl_74x178.md) |
| Unknown* | 74x179 | 4-bit parallel-access shift register, asynchronous clear input, complementary Q output | [ttl_74x179](ttl_74xx/spec/chips/ttl_74x179.md) |
| Unknown* | 74x180 | 9-bit odd/even parity bit generator and checker | [ttl_74x180](ttl_74xx/spec/chips/ttl_74x180.md) |
| Unknown* | 74x182 | lookahead carry generator | [ttl_74x182](ttl_74xx/spec/chips/ttl_74x182.md) |
| Unknown* | 74x183 | dual carry-save full adder | [ttl_74x183](ttl_74xx/spec/chips/ttl_74x183.md) |
| Unknown* | 74x184 | BCD to binary converter | [ttl_74x184](ttl_74xx/spec/chips/ttl_74x184.md) |
| Unknown* | 74x185 | 6-bit binary to BCD converter | [ttl_74x185](ttl_74xx/spec/chips/ttl_74x185.md) |
| Unknown* | 74x186 | 512-bit ROM (64x8) | [ttl_74x186](ttl_74xx/spec/chips/ttl_74x186.md) |
| Unknown* | 74x187 | 1024-bit ROM (256x4) | [ttl_74x187](ttl_74xx/spec/chips/ttl_74x187.md) |
| Unknown* | 74x188 | 256-bit PROM (32x8) | [ttl_74x188](ttl_74xx/spec/chips/ttl_74x188.md) |
| Unknown* | 74x189 | 64-bit RAM (16x4), 4 data inputs, 4 inverted data outputs | [ttl_74x189](ttl_74xx/spec/chips/ttl_74x189.md) |
| Unknown* | 74x190 | synchronous presettable up/down 4-bit decade counter | [ttl_74x190](ttl_74xx/spec/chips/ttl_74x190.md) |
| Unknown* | 74x191 | synchronous presettable up/down 4-bit binary counter | [ttl_74x191](ttl_74xx/spec/chips/ttl_74x191.md) |
| Unknown* | 74x192 | synchronous presettable up/down 4-bit decade counter, clear | [ttl_74x192](ttl_74xx/spec/chips/ttl_74x192.md) |
| Unknown* | 74x193 | synchronous presettable up/down 4-bit binary counter, clear | [ttl_74x193](ttl_74xx/spec/chips/ttl_74x193.md) |
| Unknown* | 74x194 | 4-bit bidirectional universal shift register | [ttl_74x194](ttl_74xx/spec/chips/ttl_74x194.md) |
| Unknown* | 74x195 | 4-bit parallel-access shift register | [ttl_74x195](ttl_74xx/spec/chips/ttl_74x195.md) |
| Unknown* | 74x196 | presettable 4-bit decade counter/latch | [ttl_74x196](ttl_74xx/spec/chips/ttl_74x196.md) |
| Unknown* | 74x197 | presettable 4-bit binary counter/latch | [ttl_74x197](ttl_74xx/spec/chips/ttl_74x197.md) |
| Unknown* | 74x198 | 8-bit bidirectional universal shift register | [ttl_74x198](ttl_74xx/spec/chips/ttl_74x198.md) |
| Unknown* | 74x199 | 8-bit universal shift register, J-NotK serial inputs | [ttl_74x199](ttl_74xx/spec/chips/ttl_74x199.md) |
| Unknown* | 74x200 | 256-bit RAM (256x1) | [ttl_74x200](ttl_74xx/spec/chips/ttl_74x200.md) |
| Unknown* | 74x201 | 256-bit RAM (256x1) | [ttl_74x201](ttl_74xx/spec/chips/ttl_74x201.md) |
| Unknown* | 74x202 | 256-bit RAM (256x1) with power down | [ttl_74x202](ttl_74xx/spec/chips/ttl_74x202.md) |
| Unknown* | 74x206 | 256-bit RAM (256x1) | [ttl_74x206](ttl_74xx/spec/chips/ttl_74x206.md) |
| Unknown* | 74x207 | 1024-bit RAM (256x4) | [ttl_74x207](ttl_74xx/spec/chips/ttl_74x207.md) |
| Unknown* | 74x208 | 1024-bit RAM (256x4), separate data in- and outputs | [ttl_74x208](ttl_74xx/spec/chips/ttl_74x208.md) |
| Unknown* | 74x209 | 1024-bit RAM (1024x1) | [ttl_74x209](ttl_74xx/spec/chips/ttl_74x209.md) |
| Unknown* | 74x210 | octal buffer, inverting | [ttl_74x210](ttl_74xx/spec/chips/ttl_74x210.md) |
| Unknown* | 74x211 | 144-bit RAM (16x9) with output latch | [ttl_74x211](ttl_74xx/spec/chips/ttl_74x211.md) |
| Unknown* | 74x212 | 144-bit RAM (16x9) | [ttl_74x212](ttl_74xx/spec/chips/ttl_74x212.md) |
| Unknown* | 74x213 | 192-bit RAM (16x12) | [ttl_74x213](ttl_74xx/spec/chips/ttl_74x213.md) |
| Unknown* | 74x214 | 1024-bit RAM (1024x1) | [ttl_74x214](ttl_74xx/spec/chips/ttl_74x214.md) |
| Unknown* | 74x215 | 1024-bit RAM (1024x1) with power-down mode | [ttl_74x215](ttl_74xx/spec/chips/ttl_74x215.md) |
| Unknown* | 74x216 | 256-bit RAM (64x4), common I/O | [ttl_74x216](ttl_74xx/spec/chips/ttl_74x216.md) |
| Unknown* | 74x217 | 256-bit RAM (64x4) | [ttl_74x217](ttl_74xx/spec/chips/ttl_74x217.md) |
| Unknown* | 74x218 | 256-bit RAM (32x8) | [ttl_74x218](ttl_74xx/spec/chips/ttl_74x218.md) |
| Unknown* | 74x219 | 64-bit RAM (16x4), non-inverting outputs | [ttl_74x219](ttl_74xx/spec/chips/ttl_74x219.md) |
| Unknown* | 74x222 | 64-bit FIFO memory (16x4), synchronous, input/output ready enable | [ttl_74x222](ttl_74xx/spec/chips/ttl_74x222.md) |
| Unknown* | 74x224 | 64-bit FIFO memory (16x4), synchronous | [ttl_74x224](ttl_74xx/spec/chips/ttl_74x224.md) |
| Unknown* | 74x225 | 80-bit FIFO memory (16x5), asynchronous | [ttl_74x225](ttl_74xx/spec/chips/ttl_74x225.md) |
| Unknown* | 74x226 | 4-bit parallel latched bus transceiver | [ttl_74x226](ttl_74xx/spec/chips/ttl_74x226.md) |
| Unknown* | 74x227 | 64-bit FIFO memory (16x4), synchronous, input/output ready enable | [ttl_74x227](ttl_74xx/spec/chips/ttl_74x227.md) |
| Unknown* | 74x228 | 64-bit FIFO memory (16x4), synchronous | [ttl_74x228](ttl_74xx/spec/chips/ttl_74x228.md) |
| Unknown* | 74x229 | 80-bit FIFO memory (16x5), asynchronous | [ttl_74x229](ttl_74xx/spec/chips/ttl_74x229.md) |
| Unknown* | 74x230 | dual 4-bit buffer/driver, one inverted, one non-inverted; negative enable | [ttl_74x230](ttl_74xx/spec/chips/ttl_74x230.md) |
| Unknown* | 74x231 | dual 4-bit buffer/driver, both inverted; one positive and one negative enable | [ttl_74x231](ttl_74xx/spec/chips/ttl_74x231.md) |
| Unknown* | 74x232 | 64-bit FIFO memory (16x4), asynchronous | [ttl_74x232](ttl_74xx/spec/chips/ttl_74x232.md) |
| Unknown* | 74x233 | 80-bit FIFO memory (16x5), asynchronous | [ttl_74x233](ttl_74xx/spec/chips/ttl_74x233.md) |
| Unknown* | 74x234 | 256-bit FIFO memory (64x4), asynchronous | [ttl_74x234](ttl_74xx/spec/chips/ttl_74x234.md) |
| Unknown* | 74x235 | 320-bit FIFO memory (64x5), asynchronous | [ttl_74x235](ttl_74xx/spec/chips/ttl_74x235.md) |
| Unknown* | 74x236 | 256-bit FIFO memory (64x4), asynchronous | [ttl_74x236](ttl_74xx/spec/chips/ttl_74x236.md) |
| Unknown* | 74x237 | 3-to-8 line decoder/demultiplexer, address latch, active high outputs | [ttl_74x237](ttl_74xx/spec/chips/ttl_74x237.md) |
| Unknown* | 74x238 | 3-to-8 line decoder/demultiplexer, active high outputs | [ttl_74x238](ttl_74xx/spec/chips/ttl_74x238.md) |
| Unknown* | 74x239 | dual 2-to-4 line decoder/demultiplexer, active high outputs | [ttl_74x239](ttl_74xx/spec/chips/ttl_74x239.md) |
| Unknown* | 74x240 | octal buffer, inverting outputs | [ttl_74x240](ttl_74xx/spec/chips/ttl_74x240.md) |
| Unknown* | 74x241 | octal buffer, non-inverting outputs | [ttl_74x241](ttl_74xx/spec/chips/ttl_74x241.md) |
| Unknown* | 74x242 | quad bus transceiver, inverting outputs | [ttl_74x242](ttl_74xx/spec/chips/ttl_74x242.md) |
| Unknown* | 74x243 | quad bus transceiver, non-inverting outputs | [ttl_74x243](ttl_74xx/spec/chips/ttl_74x243.md) |
| Unknown* | 74x244 | octal buffer, non-inverting outputs | [ttl_74x244](ttl_74xx/spec/chips/ttl_74x244.md) |
| Unknown* | 74x245 | octal bus transceiver, non-inverting outputs | [ttl_74x245](ttl_74xx/spec/chips/ttl_74x245.md) |
| Unknown* | 74x246 | BCD to 7-segment decoder/driver | [ttl_74x246](ttl_74xx/spec/chips/ttl_74x246.md) |
| Unknown* | 74x247 | BCD to 7-segment decoder/driver | [ttl_74x247](ttl_74xx/spec/chips/ttl_74x247.md) |
| Unknown* | 74x248 | BCD to 7-segment decoder/driver | [ttl_74x248](ttl_74xx/spec/chips/ttl_74x248.md) |
| Unknown* | 74x249 | BCD to 7-segment decoder/driver | [ttl_74x249](ttl_74xx/spec/chips/ttl_74x249.md) |
| Unknown* | 74x250 | 1 of 16 data selector/multiplexer | [ttl_74x250](ttl_74xx/spec/chips/ttl_74x250.md) |
| Unknown* | 74x251 | 8-line to 1-line data selector/multiplexer, complementary outputs | [ttl_74x251](ttl_74xx/spec/chips/ttl_74x251.md) |
| Unknown* | 74x253 | dual 4-line to 1-line data selector/multiplexer | [ttl_74x253](ttl_74xx/spec/chips/ttl_74x253.md) |
| Unknown* | 74x255 | dual 2-to-4 line decoder/demultiplexer, inverting outputs | [ttl_74x255](ttl_74xx/spec/chips/ttl_74x255.md) |
| Unknown* | 74x256 | dual 4-bit addressable latch | [ttl_74x256](ttl_74xx/spec/chips/ttl_74x256.md) |
| Unknown* | 74x257 | quad 2-line to 1-line data selector/multiplexer, non-inverting outputs | [ttl_74x257](ttl_74xx/spec/chips/ttl_74x257.md) |
| Unknown* | 74x258 | quad 2-line to 1-line data selector/multiplexer, inverting outputs | [ttl_74x258](ttl_74xx/spec/chips/ttl_74x258.md) |
| Unknown* | 74x259 | 8-bit bit addressable input latch with clr | [ttl_74x259](ttl_74xx/spec/chips/ttl_74x259.md) |
| Unknown* | 74x260 | dual 5-input NOR gate | [ttl_74x260](ttl_74xx/spec/chips/ttl_74x260.md) |
| Unknown* | 74x261 | 2-bit by 4-bit parallel binary multiplier | [ttl_74x261](ttl_74xx/spec/chips/ttl_74x261.md) |
| Unknown* | 74x262 | 5760-bit read-only character memory (128 by 45-bit bitmaps) | [ttl_74x262](ttl_74xx/spec/chips/ttl_74x262.md) |
| Unknown* | 74x264 | look ahead carry generator | [ttl_74x264](ttl_74xx/spec/chips/ttl_74x264.md) |
| Unknown* | 74x265 | quad complementary output elements | [ttl_74x265](ttl_74xx/spec/chips/ttl_74x265.md) |
| Unknown* | 74x266 | quad 2-input XNOR gate | [ttl_74x266](ttl_74xx/spec/chips/ttl_74x266.md) |
| Unknown* | 74x268 | hex D-type latches, shared enable and output control | [ttl_74x268](ttl_74xx/spec/chips/ttl_74x268.md) |
| Unknown* | 74x269 | 8-bit bidirectional binary counter | [ttl_74x269](ttl_74xx/spec/chips/ttl_74x269.md) |
| Unknown* | 74x270 | 2048-bit ROM (512x4) | [ttl_74x270](ttl_74xx/spec/chips/ttl_74x270.md) |
| Unknown* | 74x271 | 2048-bit ROM (256x8) | [ttl_74x271](ttl_74xx/spec/chips/ttl_74x271.md) |
| Unknown* | 74x273 | 8-bit register, asynchronous clear | [ttl_74x273](ttl_74xx/spec/chips/ttl_74x273.md) |
| Unknown* | 74x274 | 4-bit by 4-bit binary multiplier | [ttl_74x274](ttl_74xx/spec/chips/ttl_74x274.md) |
| Unknown* | 74x275 | 7-bit slice Wallace tree | [ttl_74x275](ttl_74xx/spec/chips/ttl_74x275.md) |
| Unknown* | 74x276 | quad J-NotK edge-triggered flip-flops, separate clocks, shared preset and clear | [ttl_74x276](ttl_74xx/spec/chips/ttl_74x276.md) |
| Unknown* | 74x278 | 4-bit cascadeable priority registers, latched data inputs | [ttl_74x278](ttl_74xx/spec/chips/ttl_74x278.md) |
| Unknown* | 74x279 | quad set-reset latch | [ttl_74x279](ttl_74xx/spec/chips/ttl_74x279.md) |
| Unknown* | 74x280 | 9-bit odd/even parity bit generator/checker | [ttl_74x280](ttl_74xx/spec/chips/ttl_74x280.md) |
| Unknown* | 74x281 | 4-bit parallel binary accumulator | [ttl_74x281](ttl_74xx/spec/chips/ttl_74x281.md) |
| Unknown* | 74x282 | look-ahead carry generator, selectable carry inputs | [ttl_74x282](ttl_74xx/spec/chips/ttl_74x282.md) |
| Unknown* | 74x283 | 4-bit binary full adder (has carry in function) | [ttl_74x283](ttl_74xx/spec/chips/ttl_74x283.md) |
| Unknown* | 74x284 | 4-bit by 4-bit parallel binary multiplier (high order 4 bits of product) | [ttl_74x284](ttl_74xx/spec/chips/ttl_74x284.md) |
| Unknown* | 74x285 | 4-bit by 4-bit parallel binary multiplier (low order 4 bits of product) | [ttl_74x285](ttl_74xx/spec/chips/ttl_74x285.md) |
| Unknown* | 74x286 | 9-bit parity generator/checker, bus driver parity I/O port | [ttl_74x286](ttl_74xx/spec/chips/ttl_74x286.md) |
| Unknown* | 74x287 | 1024-bit PROM (256x4) | [ttl_74x287](ttl_74xx/spec/chips/ttl_74x287.md) |
| Unknown* | 74x288 | 256-bit PROM (32x8) | [ttl_74x288](ttl_74xx/spec/chips/ttl_74x288.md) |
| Unknown* | 74x289 | 64-bit RAM (16x4), 4 data inputs, 4 inverted data outputs | [ttl_74x289](ttl_74xx/spec/chips/ttl_74x289.md) |
| Unknown* | 74x290 | decade counter (separate divide-by-2 and divide-by-5 sections) | [ttl_74x290](ttl_74xx/spec/chips/ttl_74x290.md) |
| Unknown* | 74x292 | programmable frequency divider/digital timer | [ttl_74x292](ttl_74xx/spec/chips/ttl_74x292.md) |
| Unknown* | 74x293 | 4-bit binary counter (separate divide-by-2 and divide-by-8 sections) | [ttl_74x293](ttl_74xx/spec/chips/ttl_74x293.md) |
| Unknown* | 74x294 | programmable frequency divider/digital timer | [ttl_74x294](ttl_74xx/spec/chips/ttl_74x294.md) |
| Unknown* | 74x295 | 4-bit bidirectional shift register | [ttl_74x295](ttl_74xx/spec/chips/ttl_74x295.md) |
| Unknown* | 74x297 | digital phase-locked loop filter | [ttl_74x297](ttl_74xx/spec/chips/ttl_74x297.md) |
| Unknown* | 74x298 | quad 2-input multiplexer, storage | [ttl_74x298](ttl_74xx/spec/chips/ttl_74x298.md) |
| Unknown* | 74x299 | 8-bit bidirectional universal shift/storage register | [ttl_74x299](ttl_74xx/spec/chips/ttl_74x299.md) |

## Extended numbered 74-series catalog

All entries are in the shared [ttl_74xx](ttl_74xx/) folder. These additional
entries preserve unknown first-introduced years explicitly; each specification
links its manufacturer source and implementation status.

| Year | Chip | Function | Design / status |
|---|---|---|---|
| Unknown | 74x300 | 256-bit RAM (256x1) | [implemented](ttl_74xx/spec/chips/ttl_74x300.md) |
| Unknown | 74x301 | 256-bit RAM (256x1) | [implemented](ttl_74xx/spec/chips/ttl_74x301.md) |
| Unknown | 74x302 | 256-bit RAM (256x1) | [implemented](ttl_74xx/spec/chips/ttl_74x302.md) |
| Unknown | 74x303 | octal divide-by-2 clock driver, 2 outputs inverted | [implemented](ttl_74xx/spec/chips/ttl_74x303.md) |
| Unknown | 74x304 | octal divide-by-2 clock driver | [implemented](ttl_74xx/spec/chips/ttl_74x304.md) |
| Unknown | 74x305 | octal divide-by-2 clock driver, 4 outputs inverted | [implemented](ttl_74xx/spec/chips/ttl_74x305.md) |
| Unknown | 74x306 | 8-bit LV-TTL to GTL+ bus transceiver | [implemented](ttl_74xx/spec/chips/ttl_74x306.md) |
| Unknown | 74x309 | 1024-bit RAM (1024x1) | [implemented](ttl_74xx/spec/chips/ttl_74x309.md) |
| Unknown | 74x310 | octal buffer, inverting | [implemented](ttl_74xx/spec/chips/ttl_74x310.md) |
| Unknown | 74x311 | 144-bit RAM (16x9) with output latch | [implemented](ttl_74xx/spec/chips/ttl_74x311.md) |
| Unknown | 74x312 | 144-bit RAM (16x9) | [implemented](ttl_74xx/spec/chips/ttl_74x312.md) |
| Unknown | 74x313 | 192-bit RAM (16x12) | [implemented](ttl_74xx/spec/chips/ttl_74x313.md) |
| Unknown | 74x314 | 1024-bit RAM (1024x1) | [implemented](ttl_74xx/spec/chips/ttl_74x314.md) |
| Unknown | 74x315 | 1024-bit RAM (1024x1) with power-down mode | [implemented](ttl_74xx/spec/chips/ttl_74x315.md) |
| Unknown | 74x316 | 256-bit RAM (64x4), common I/O | [implemented](ttl_74xx/spec/chips/ttl_74x316.md) |
| Unknown | 74x317 | 256-bit RAM (64x4) | [implemented](ttl_74xx/spec/chips/ttl_74x317.md) |
| Unknown | 74x318 | 256-bit RAM (32x8) | [implemented](ttl_74xx/spec/chips/ttl_74x318.md) |
| Unknown | 74x319 | 64-bit RAM (16x4) | [implemented](ttl_74xx/spec/chips/ttl_74x319.md) |
| Unknown | 74x320 | crystal-controlled oscillator | [excluded](ttl_74xx/spec/chips/ttl_74x320.md) |
| Unknown | 74x321 | crystal-controlled oscillators, F/2 and F/4 count-down outputs | [excluded](ttl_74xx/spec/chips/ttl_74x321.md) |
| Unknown | 74x322 | 8-bit shift register, sign extend | [implemented](ttl_74xx/spec/chips/ttl_74x322.md) |
| Unknown | 74x323 | 8-bit bidirectional universal shift/storage register, synchronous clear | [implemented](ttl_74xx/spec/chips/ttl_74x323.md) |
| Unknown | 74x324 | voltage-controlled oscillator (or crystal controlled), enable input, complementary outputs | [excluded](ttl_74xx/spec/chips/ttl_74x324.md) |
| Unknown | 74x325 | dual voltage-controlled oscillator (or crystal controlled), complementary outputs | [excluded](ttl_74xx/spec/chips/ttl_74x325.md) |
| Unknown | 74x326 | dual voltage-controlled oscillator (or crystal controlled), enable input, complementary outputs | [excluded](ttl_74xx/spec/chips/ttl_74x326.md) |
| Unknown | 74x327 | dual voltage-controlled oscillator (or crystal controlled) | [excluded](ttl_74xx/spec/chips/ttl_74x327.md) |
| Unknown | 74x330 | PLA (12 inputs, 50 terms, 6 outputs) | [implemented](ttl_74xx/spec/chips/ttl_74x330.md) |
| Unknown | 74x331 | PLA (12 inputs, 50 terms, 6 outputs) | [implemented](ttl_74xx/spec/chips/ttl_74x331.md) |
| Unknown | 74x333 | PLA (12 inputs, 32 terms, 6 outputs, 4 state registers) | [implemented](ttl_74xx/spec/chips/ttl_74x333.md) |
| Unknown | 74x334 | PLA (12 inputs, 32 terms, 6 outputs) | [implemented](ttl_74xx/spec/chips/ttl_74x334.md) |
| Unknown | 74x335 | PLA (12 inputs, 32 terms, 6 outputs, 4 state registers) | [implemented](ttl_74xx/spec/chips/ttl_74x335.md) |
| Unknown | 74x336 | PLA (12 inputs, 32 terms, 6 outputs) | [implemented](ttl_74xx/spec/chips/ttl_74x336.md) |
| Unknown | 74x337 | clock driver | [implemented](ttl_74xx/spec/chips/ttl_74x337.md) |
| Unknown | 74x340 | octal buffer, inverting outputs | [implemented](ttl_74xx/spec/chips/ttl_74x340.md) |
| Unknown | 74x341 | octal buffer, non-inverting outputs | [implemented](ttl_74xx/spec/chips/ttl_74x341.md) |
| Unknown | 74x344 | octal buffer, non-inverting outputs | [implemented](ttl_74xx/spec/chips/ttl_74x344.md) |
| Unknown | 74x347 | BCD to 7-segment decoders/drivers, low voltage version of 7447 | [implemented](ttl_74xx/spec/chips/ttl_74x347.md) |
| Unknown | 74x348 | 8 to 3-line priority encoder | [implemented](ttl_74xx/spec/chips/ttl_74x348.md) |
| Unknown | 74x350 | 4-bit shifter | [implemented](ttl_74xx/spec/chips/ttl_74x350.md) |
| Unknown | 74x351 | dual 8-line to 1-line data selectors/multiplexers, 4 common data inputs | [implemented](ttl_74xx/spec/chips/ttl_74x351.md) |
| Unknown | 74x352 | dual 4-line to 1-line data selectors/multiplexers, inverting outputs | [implemented](ttl_74xx/spec/chips/ttl_74x352.md) |
| Unknown | 74x353 | dual 4-line to 1-line data selectors/multiplexers, inverting outputs | [implemented](ttl_74xx/spec/chips/ttl_74x353.md) |
| Unknown | 74x354 | 8-line to 1-line data selector/multiplexer, transparent registers | [implemented](ttl_74xx/spec/chips/ttl_74x354.md) |
| Unknown | 74x355 | 8-line to 1-line data selector/multiplexer, transparent registers | [implemented](ttl_74xx/spec/chips/ttl_74x355.md) |
| Unknown | 74x356 | 8-line to 1-line data selector/multiplexer, edge-triggered registers | [implemented](ttl_74xx/spec/chips/ttl_74x356.md) |
| Unknown | 74x357 | 8-line to 1-line data selector/multiplexer, edge-triggered registers | [implemented](ttl_74xx/spec/chips/ttl_74x357.md) |
| Unknown | 74x361 | bubble memory function timing generator | [pending](ttl_74xx/spec/chips/ttl_74x361.md) |
| Unknown | 74x362 | four-phase clock generator/driver for Texas Instruments TMS9900 | [implemented](ttl_74xx/spec/chips/ttl_74x362.md) |
| Unknown | 74x363 | octal transparent latch | [implemented](ttl_74xx/spec/chips/ttl_74x363.md) |
| Unknown | 74x364 | octal edge-triggered D-type register | [implemented](ttl_74xx/spec/chips/ttl_74x364.md) |
| Unknown | 74x365 | hex buffer, non-inverting outputs | [implemented](ttl_74xx/spec/chips/ttl_74x365.md) |
| Unknown | 74x366 | hex buffer, inverting outputs | [implemented](ttl_74xx/spec/chips/ttl_74x366.md) |
| Unknown | 74x367 | hex buffer, non-inverting outputs | [implemented](ttl_74xx/spec/chips/ttl_74x367.md) |
| Unknown | 74x368 | hex buffer, inverting outputs | [implemented](ttl_74xx/spec/chips/ttl_74x368.md) |
| Unknown | 74x370 | 2048-bit ROM (512x4) | [implemented](ttl_74xx/spec/chips/ttl_74x370.md) |
| Unknown | 74x371 | 2048-bit ROM (256x8) | [implemented](ttl_74xx/spec/chips/ttl_74x371.md) |
| Unknown | 74x373 | octal transparent latch | [implemented](ttl_74xx/spec/chips/ttl_74x373.md) |
| Unknown | 74x374 | octal register | [implemented](ttl_74xx/spec/chips/ttl_74x374.md) |
| Unknown | 74x375 | quad bistable latch | [implemented](ttl_74xx/spec/chips/ttl_74x375.md) |
| Unknown | 74x376 | quad J-NotK flip-flop, shared clock and clear | [implemented](ttl_74xx/spec/chips/ttl_74x376.md) |
| Unknown | 74x377 | 8-bit register, clock enable | [implemented](ttl_74xx/spec/chips/ttl_74x377.md) |
| Unknown | 74x378 | 6-bit register, clock enable | [implemented](ttl_74xx/spec/chips/ttl_74x378.md) |
| Unknown | 74x379 | 4-bit register, clock enable and complementary outputs | [implemented](ttl_74xx/spec/chips/ttl_74x379.md) |
| Unknown | 74x380 | 8-bit multifunction register (combines features of x374, x377, x273, x534 ICs) | [implemented](ttl_74xx/spec/chips/ttl_74x380.md) |
| Unknown | 74x381 | 4-bit arithmetic logic unit/function generator, generate and propagate outputs | [implemented](ttl_74xx/spec/chips/ttl_74x381.md) |
| Unknown | 74x382 | 4-bit arithmetic logic unit/function generator, ripple carry and overflow outputs | [implemented](ttl_74xx/spec/chips/ttl_74x382.md) |
| Unknown | 74x383 | 8-bit register | [implemented](ttl_74xx/spec/chips/ttl_74x383.md) |
| Unknown | 74x384 | 8-bit by 1-bit two's complement multipliers | [implemented](ttl_74xx/spec/chips/ttl_74x384.md) |
| Unknown | 74x385 | quad serial adder/subtractor | [implemented](ttl_74xx/spec/chips/ttl_74x385.md) |
| Unknown | 74x386 | quad 2-input XOR gate | [implemented](ttl_74xx/spec/chips/ttl_74x386.md) |
| Unknown | 74x387 | 1024-bit PROM (256x4) | [implemented](ttl_74xx/spec/chips/ttl_74x387.md) |
| Unknown | 74x388 | 4-bit D-type register | [implemented](ttl_74xx/spec/chips/ttl_74x388.md) |
| Unknown | 74x390 | dual 4-bit decade counter, asynchronous clear | [implemented](ttl_74xx/spec/chips/ttl_74x390.md) |
| Unknown | 74x393 | dual 4-bit binary counter, asynchronous clear | [implemented](ttl_74xx/spec/chips/ttl_74x393.md) |
| Unknown | 74x395 | 4-bit cascadable shift register | [implemented](ttl_74xx/spec/chips/ttl_74x395.md) |
| Unknown | 74x396 | octal storage registers, parallel access | [implemented](ttl_74xx/spec/chips/ttl_74x396.md) |
| Unknown | 74x398 | quad 2-input multiplexers, storage and complementary outputs | [implemented](ttl_74xx/spec/chips/ttl_74x398.md) |
| Unknown | 74x399 | quad 2-input multiplexer, storage | [implemented](ttl_74xx/spec/chips/ttl_74x399.md) |
| Unknown | 74x401 | CRC generator/checker | [implemented](ttl_74xx/spec/chips/ttl_74x401.md) |
| Unknown | 74x402 | serial data polynomial generator/checker | [implemented](ttl_74xx/spec/chips/ttl_74x402.md) |
| Unknown | 74x403 | 64-bit FIFO memory (16x4) | [implemented](ttl_74xx/spec/chips/ttl_74x403.md) |
| Unknown | 74x405 | 3-to-8 line decoder (equivalent to Intel 8205) | [implemented](ttl_74xx/spec/chips/ttl_74x405.md) |
| Unknown | 74406 | 3-to-8 line decoder | [implemented](ttl_74xx/spec/chips/ttl_74406.md) |
| Unknown | 74x407 | data access register | [implemented](ttl_74xx/spec/chips/ttl_74x407.md) |
| Unknown | 74408 | 8-bit parity tree | [implemented](ttl_74xx/spec/chips/ttl_74408.md) |
| Unknown | 74S408 | controller/driver for 16k/64k/256k dRAM | [pending](ttl_74xx/spec/chips/ttl_74s408.md) |
| Unknown | 74x409 | controller/driver for 16k/64k/256k dRAM | [implemented](ttl_74xx/spec/chips/ttl_74x409.md) |
| Unknown | 74x410 | 64-bit RAM (16x4) with output register | [implemented](ttl_74xx/spec/chips/ttl_74x410.md) |
| Unknown | 74x411 | FIFO RAM controller | [implemented](ttl_74xx/spec/chips/ttl_74x411.md) |
| Unknown | 74x412 | multi-mode buffered 8-bit latches (equivalent to Intel 3212/8212) | [implemented](ttl_74xx/spec/chips/ttl_74x412.md) |
| Unknown | 74x413 | 256-bit FIFO memory (64x4) | [implemented](ttl_74xx/spec/chips/ttl_74x413.md) |
| Unknown | 74x414 | interrupt priority controller for Intel 8080 (equivalent to Intel 8214) | [implemented](ttl_74xx/spec/chips/ttl_74x414.md) |
| Unknown | 74416 | modulo 10 counter, preload and clear inputs | [implemented](ttl_74xx/spec/chips/ttl_74416.md) |
| Unknown | 74S416 | 4-bit bidirectional bus transceiver, non-inverting (equivalent to Intel 8216) | [implemented](ttl_74xx/spec/chips/ttl_74s416.md) |
| Unknown | 74x417 | modulo 2 and modulo 5 counters, shared preload and clear inputs | [implemented](ttl_74xx/spec/chips/ttl_74x417.md) |
| Unknown | 74418 | modulo 16 counter, preload and clear inputs | [implemented](ttl_74xx/spec/chips/ttl_74418.md) |
| Unknown | 74419 | dual modulo 4 counters, shared preload and clear inputs | [implemented](ttl_74xx/spec/chips/ttl_74419.md) |
| Unknown | 74S419 | FIFO RAM controller | [implemented](ttl_74xx/spec/chips/ttl_74s419.md) |
| Unknown | 74x420 | 32-bit check bit / syndrome bit generator | [implemented](ttl_74xx/spec/chips/ttl_74x420.md) |
| Unknown | 74x422 | retriggerable monostable multivibrators, two inputs | [excluded](ttl_74xx/spec/chips/ttl_74x422.md) |
| Unknown | 74x423 | dual retriggerable monostable multivibrator | [excluded](ttl_74xx/spec/chips/ttl_74x423.md) |
| Unknown | 74424 | dual voltage-controlled oscillator | [excluded](ttl_74xx/spec/chips/ttl_74424.md) |
| Unknown | 74LS424 | two-phase clock generator/driver for Intel 8080 (equivalent to Intel 8224) | [implemented](ttl_74xx/spec/chips/ttl_74ls424.md) |
| Unknown | 74x425 | quad bus buffers, active low enables | [implemented](ttl_74xx/spec/chips/ttl_74x425.md) |
| Unknown | 74x426 | quad bus buffers, active high enables | [implemented](ttl_74xx/spec/chips/ttl_74x426.md) |
| Unknown | 74x428 | system controller for Intel 8080A (equivalent to Intel 8228) | [implemented](ttl_74xx/spec/chips/ttl_74x428.md) |
| Unknown | 74x429 | FIFO RAM controller | [implemented](ttl_74xx/spec/chips/ttl_74x429.md) |
| Unknown | 74x430 | cyclic redundancy checker/corrector | [pending](ttl_74xx/spec/chips/ttl_74x430.md) |
| Unknown | 74x432 | 8-bit multi-mode buffered latch | [implemented](ttl_74xx/spec/chips/ttl_74x432.md) |
| Unknown | 74x433 | 256-bit FIFO memory (64x4) | [implemented](ttl_74xx/spec/chips/ttl_74x433.md) |
| Unknown | 74x436 | line driver/memory driver circuits - MOS memory interface, damping output resistor | [implemented](ttl_74xx/spec/chips/ttl_74x436.md) |
| Unknown | 74x437 | line driver/memory driver circuits - MOS memory interface | [implemented](ttl_74xx/spec/chips/ttl_74x437.md) |
| Unknown | 74x438 | system controller for Intel 8080A (equivalent to Intel 8238) | [implemented](ttl_74xx/spec/chips/ttl_74x438.md) |
| Unknown | 74x440 | quad tridirectional bus transceiver, non-inverting outputs | [implemented](ttl_74xx/spec/chips/ttl_74x440.md) |
| Unknown | 74x441 | quad tridirectional bus transceiver, inverting outputs | [implemented](ttl_74xx/spec/chips/ttl_74x441.md) |
| Unknown | 74x442 | quad tridirectional bus transceiver, non-inverting outputs | [implemented](ttl_74xx/spec/chips/ttl_74x442.md) |
| Unknown | 74x443 | quad tridirectional bus transceiver, inverting outputs | [implemented](ttl_74xx/spec/chips/ttl_74x443.md) |
| Unknown | 74x444 | quad tridirectional bus transceiver, inverting and non-inverting outputs | [implemented](ttl_74xx/spec/chips/ttl_74x444.md) |
| Unknown | 74x445 | BCD to decimal decoders/drivers | [implemented](ttl_74xx/spec/chips/ttl_74x445.md) |
| Unknown | 74x446 | quad bus transceivers, direction controls, inverting outputs | [implemented](ttl_74xx/spec/chips/ttl_74x446.md) |
| Unknown | 74x447 | BCD to 7-segment decoders/drivers, low voltage version of 74247 | [implemented](ttl_74xx/spec/chips/ttl_74x447.md) |
| Unknown | 74x448 | quad tridirectional bus transceiver, inverting and non-inverting outputs | [implemented](ttl_74xx/spec/chips/ttl_74x448.md) |
| Unknown | 74x449 | quad bus transceivers, direction controls, non-inverting outputs | [implemented](ttl_74xx/spec/chips/ttl_74x449.md) |
| Unknown | 74450 | counter, latch, 7-segment decoder | [implemented](ttl_74xx/spec/chips/ttl_74450.md) |
| Unknown | 74S450 | 8192-bit PROM (1024x8) with power-down | [implemented](ttl_74xx/spec/chips/ttl_74s450.md) |
| Unknown | 74LS450 | 16-to-1 multiplexer, complementary outputs | [implemented](ttl_74xx/spec/chips/ttl_74ls450.md) |
| Unknown | 74S451 | 8192-bit PROM (1024x8) with power-down | [implemented](ttl_74xx/spec/chips/ttl_74s451.md) |
| Unknown | 74LS451 | dual 8-to-1 multiplexer | [implemented](ttl_74xx/spec/chips/ttl_74ls451.md) |
| Unknown | 74x452 | dual decade counter, synchronous | [implemented](ttl_74xx/spec/chips/ttl_74x452.md) |
| Unknown | 74453 | dual binary counter, synchronous | [implemented](ttl_74xx/spec/chips/ttl_74453.md) |
| Unknown | 74LS453 | quad 4-to-1 multiplexer | [implemented](ttl_74xx/spec/chips/ttl_74ls453.md) |
| Unknown | 74x454 | dual decade up/down counter, synchronous, preset input | [implemented](ttl_74xx/spec/chips/ttl_74x454.md) |
| Unknown | 74455 | dual binary up/down counter, synchronous, preset input | [implemented](ttl_74xx/spec/chips/ttl_74455.md) |
| Unknown | 74456 | 4-bit NBCD full adder | [implemented](ttl_74xx/spec/chips/ttl_74456.md) |
| Unknown | 74x458 | nines complement / zero element | [implemented](ttl_74xx/spec/chips/ttl_74x458.md) |
| Unknown | 74460 | 4-bit bus transfer switch | [implemented](ttl_74xx/spec/chips/ttl_74460.md) |
| Unknown | 74LS460 | 10-bit comparator | [implemented](ttl_74xx/spec/chips/ttl_74ls460.md) |
| Unknown | 74x461 | 8-bit presettable binary counter | [implemented](ttl_74xx/spec/chips/ttl_74x461.md) |
| Unknown | 74x462 | fiber-optic data-link transmitter | [excluded](ttl_74xx/spec/chips/ttl_74x462.md) |
| Unknown | 74x463 | fiber-optic data-link receiver | [excluded](ttl_74xx/spec/chips/ttl_74x463.md) |
| Unknown | 74x465 | octal buffer, non-inverting outputs | [implemented](ttl_74xx/spec/chips/ttl_74x465.md) |
| Unknown | 74x466 | octal buffers, inverting outputs | [implemented](ttl_74xx/spec/chips/ttl_74x466.md) |
| Unknown | 74x467 | octal buffers, non-inverting outputs | [implemented](ttl_74xx/spec/chips/ttl_74x467.md) |
| Unknown | 74x468 | octal buffers, inverting outputs | [implemented](ttl_74xx/spec/chips/ttl_74x468.md) |
| Unknown | 74x469 | 8-bit synchronous up/down counter, parallel load and hold capability | [implemented](ttl_74xx/spec/chips/ttl_74x469.md) |
| Unknown | 74x470 | 2048-bit PROM (256x8) | [implemented](ttl_74xx/spec/chips/ttl_74x470.md) |
| Unknown | 74x471 | 2048-bit PROM (256x8) | [implemented](ttl_74xx/spec/chips/ttl_74x471.md) |
| Unknown | 74x472 | 4096-bit PROM (512x8) | [implemented](ttl_74xx/spec/chips/ttl_74x472.md) |
| Unknown | 74x473 | 4096-bit PROM (512x8) | [implemented](ttl_74xx/spec/chips/ttl_74x473.md) |
| Unknown | 74x474 | 4096-bit PROM (512x8) | [implemented](ttl_74xx/spec/chips/ttl_74x474.md) |
| Unknown | 74x475 | 4096-bit PROM (512x8) | [implemented](ttl_74xx/spec/chips/ttl_74x475.md) |
| Unknown | 74x476 | 4096-bit PROM (1024x4) | [implemented](ttl_74xx/spec/chips/ttl_74x476.md) |
| Unknown | 74x477 | 4096-bit PROM (1024x4) | [implemented](ttl_74xx/spec/chips/ttl_74x477.md) |
| Unknown | 74x478 | 8192-bit PROM (1024x8) | [implemented](ttl_74xx/spec/chips/ttl_74x478.md) |
| Unknown | 74x479 | 8192-bit PROM (1024x8) | [implemented](ttl_74xx/spec/chips/ttl_74x479.md) |
| Unknown | 74x480 | single burst error recovery circuit | [implemented](ttl_74xx/spec/chips/ttl_74x480.md) |
| Unknown | 74x481 | 4-bit slice cascadable processor elements | [implemented](ttl_74xx/spec/chips/ttl_74x481.md) |
| Unknown | 74x482 | 4-bit slice expandable control elements | [implemented](ttl_74xx/spec/chips/ttl_74x482.md) |
| Unknown | 74x484 | BCD-to-binary converter | [implemented](ttl_74xx/spec/chips/ttl_74x484.md) |
| Unknown | 74x485 | binary-to-BCD converter | [implemented](ttl_74xx/spec/chips/ttl_74x485.md) |
| Unknown | 74x488 | IEEE-488 bus interface | [implemented](ttl_74xx/spec/chips/ttl_74x488.md) |
| Unknown | 74x490 | dual decade counter | [implemented](ttl_74xx/spec/chips/ttl_74x490.md) |
| Unknown | 74x491 | 10-bit binary up/down counter, limited preset | [implemented](ttl_74xx/spec/chips/ttl_74x491.md) |
| Unknown | 74x498 | 8-bit bidirectional shift register, parallel inputs | [implemented](ttl_74xx/spec/chips/ttl_74x498.md) |
| Unknown | 74x500 | 6-bit flash analog-to-digital converter (ADC) | [excluded](ttl_74xx/spec/chips/ttl_74x500.md) |
| Unknown | 74x502 | 8-bit successive approximation register | [implemented](ttl_74xx/spec/chips/ttl_74x502.md) |
| Unknown | 74x503 | 8-bit successive approximation register with expansion control | [implemented](ttl_74xx/spec/chips/ttl_74x503.md) |
| Unknown | 74x504 | 12-bit successive approximation register with expansion control | [implemented](ttl_74xx/spec/chips/ttl_74x504.md) |
| Unknown | 74x505 | 8-bit successive approximation ADC | [excluded](ttl_74xx/spec/chips/ttl_74x505.md) |
| Unknown | 74x508 | 8-bit multiplier/divider | [implemented](ttl_74xx/spec/chips/ttl_74x508.md) |
| Unknown | 74x515 | programmable mapping decoder (2-to-4 line decoder with 9 programmable enable inputs) | [implemented](ttl_74xx/spec/chips/ttl_74x515.md) |
| Unknown | 74x516 | 16-bit multiplier/divider | [implemented](ttl_74xx/spec/chips/ttl_74x516.md) |
| Unknown | 74x518 | 8-bit comparator | [implemented](ttl_74xx/spec/chips/ttl_74x518.md) |
| Unknown | 74x519 | 8-bit comparator | [implemented](ttl_74xx/spec/chips/ttl_74x519.md) |
| Unknown | 74x520 | 8-bit comparator, inverting output | [implemented](ttl_74xx/spec/chips/ttl_74x520.md) |
| Unknown | 74x521 | 8-bit comparator, inverting output | [implemented](ttl_74xx/spec/chips/ttl_74x521.md) |
| Unknown | 74x522 | 8-bit comparator, inverting output | [implemented](ttl_74xx/spec/chips/ttl_74x522.md) |
| Unknown | 74x524 | 8-bit registered comparator | [implemented](ttl_74xx/spec/chips/ttl_74x524.md) |
| Unknown | 74x525 | 16-bit programmable counter | [implemented](ttl_74xx/spec/chips/ttl_74x525.md) |
| Unknown | 74x526 | fuse programmable identity comparator, 16-bit | [implemented](ttl_74xx/spec/chips/ttl_74x526.md) |
| Unknown | 74x527 | fuse programmable identity comparator, 8-bit + 4-bit conventional Identity comparator | [implemented](ttl_74xx/spec/chips/ttl_74x527.md) |
| Unknown | 74x528 | fuse programmable Identity comparator, 12-bit | [implemented](ttl_74xx/spec/chips/ttl_74x528.md) |
| Unknown | 74x531 | octal transparent latch | [implemented](ttl_74xx/spec/chips/ttl_74x531.md) |
| Unknown | 74x532 | octal register | [implemented](ttl_74xx/spec/chips/ttl_74x532.md) |
| Unknown | 74x533 | octal D-type transparent latch, inverting outputs | [implemented](ttl_74xx/spec/chips/ttl_74x533.md) |
| Unknown | 74x534 | octal D-type edge-triggered flip-flop, inverting outputs, shared clock and output enable | [implemented](ttl_74xx/spec/chips/ttl_74x534.md) |
| Unknown | 74x535 | octal transparent latch, inverting outputs | [implemented](ttl_74xx/spec/chips/ttl_74x535.md) |
| Unknown | 74x536 | octal register, inverting outputs | [implemented](ttl_74xx/spec/chips/ttl_74x536.md) |
| Unknown | 74x537 | BCD to decimal decoder | [implemented](ttl_74xx/spec/chips/ttl_74x537.md) |
| Unknown | 74x538 | 3-to-8 line decoder/demultiplexer | [implemented](ttl_74xx/spec/chips/ttl_74x538.md) |
| Unknown | 74x539 | dual 2-to-4 line decoder/demultiplexer | [implemented](ttl_74xx/spec/chips/ttl_74x539.md) |
| Unknown | 74x540 | octal buffer, inverting outputs | [implemented](ttl_74xx/spec/chips/ttl_74x540.md) |
| Unknown | 74x541 | octal buffer, non-inverting outputs | [implemented](ttl_74xx/spec/chips/ttl_74x541.md) |
| Unknown | 74x543 | octal registered transceiver, non-inverting | [implemented](ttl_74xx/spec/chips/ttl_74x543.md) |
| Unknown | 74x544 | octal registered transceiver, inverting | [implemented](ttl_74xx/spec/chips/ttl_74x544.md) |
| Unknown | 74x545 | octal bidirectional transceiver, non-inverting | [implemented](ttl_74xx/spec/chips/ttl_74x545.md) |
| Unknown | 74x546 | 8-bit bidirectional registered transceiver, non-inverting | [implemented](ttl_74xx/spec/chips/ttl_74x546.md) |
| Unknown | 74LS547 | 8-bit bidirectional latched transceiver, non-inverting | [implemented](ttl_74xx/spec/chips/ttl_74ls547.md) |
| Unknown | 74LS548 | 8-bit two-stage pipelined register | [implemented](ttl_74xx/spec/chips/ttl_74ls548.md) |
| Unknown | 74x549 | 8-bit two-stage pipelined latch | [implemented](ttl_74xx/spec/chips/ttl_74x549.md) |
| Unknown | 74x550 | octal registered transceiver with status flags, non-inverting | [implemented](ttl_74xx/spec/chips/ttl_74x550.md) |
| Unknown | 74x551 | octal registered transceiver with status flags, inverting | [implemented](ttl_74xx/spec/chips/ttl_74x551.md) |
| Unknown | 74x552 | octal registered transceiver with parity and flags | [implemented](ttl_74xx/spec/chips/ttl_74x552.md) |
| Unknown | 74x556 | 16x16-bit multiplier slice | [implemented](ttl_74xx/spec/chips/ttl_74x556.md) |
| Unknown | 74x557 | 8-bit by 8-bit multiplier | [implemented](ttl_74xx/spec/chips/ttl_74x557.md) |
| Unknown | 74x558 | 8-bit by 8-bit multiplier | [implemented](ttl_74xx/spec/chips/ttl_74x558.md) |
| Unknown | 74x559 | 8-bit expandable two's complement multiplier/divider | [implemented](ttl_74xx/spec/chips/ttl_74x559.md) |
| Unknown | 74x560 | 4-bit decade counter | [implemented](ttl_74xx/spec/chips/ttl_74x560.md) |
| Unknown | 74x561 | synchronous 4-bit binary counter | [implemented](ttl_74xx/spec/chips/ttl_74x561.md) |
| Unknown | 74x563 | octal D-type transparent latch, inverting outputs | [implemented](ttl_74xx/spec/chips/ttl_74x563.md) |
| Unknown | 74x564 | octal D-type edge-triggered flip-flop, inverting outputs, shared clock and output enable | [implemented](ttl_74xx/spec/chips/ttl_74x564.md) |
| Unknown | 74x566 | 8-bit bidirectional registered transceiver, inverting | [implemented](ttl_74xx/spec/chips/ttl_74x566.md) |
| Unknown | 74x567 | 8-bit bidirectional latched transceiver, inverting | [implemented](ttl_74xx/spec/chips/ttl_74x567.md) |
| Unknown | 74x568 | decade up/down counter | [implemented](ttl_74xx/spec/chips/ttl_74x568.md) |
| Unknown | 74x569 | binary up/down counter | [implemented](ttl_74xx/spec/chips/ttl_74x569.md) |
| Unknown | 74x570 | 2048-bit PROM (512x4) | [implemented](ttl_74xx/spec/chips/ttl_74x570.md) |
| Unknown | 74x571 | 2048-bit PROM (512x4) | [implemented](ttl_74xx/spec/chips/ttl_74x571.md) |
| Unknown | 74x572 | 4096-bit PROM (1024x4) | [implemented](ttl_74xx/spec/chips/ttl_74x572.md) |
| Unknown | 74x573 | octal D-type transparent latch | [implemented](ttl_74xx/spec/chips/ttl_74x573.md) |
| Unknown | 74x574 | octal D-type edge-triggered flip-flop | [implemented](ttl_74xx/spec/chips/ttl_74x574.md) |
| Unknown | 74x575 | octal D-type edge-triggered flip-flop, synchronous clear | [implemented](ttl_74xx/spec/chips/ttl_74x575.md) |
| Unknown | 74x576 | octal D-type edge-triggered flip-flop, inverting outputs | [implemented](ttl_74xx/spec/chips/ttl_74x576.md) |
| Unknown | 74x577 | octal D-type edge-triggered flip-flop, synchronous clear, inverting outputs | [implemented](ttl_74xx/spec/chips/ttl_74x577.md) |
| Unknown | 74x579 | 8-bit bidirectional binary counter | [implemented](ttl_74xx/spec/chips/ttl_74x579.md) |
| Unknown | 74x580 | octal D-type transparent latch, inverting outputs | [implemented](ttl_74xx/spec/chips/ttl_74x580.md) |
| Unknown | 74x582 | 4-bit BCD arithmetic logic unit | [implemented](ttl_74xx/spec/chips/ttl_74x582.md) |
| Unknown | 74x583 | 4-bit BCD adder | [implemented](ttl_74xx/spec/chips/ttl_74x583.md) |
| Unknown | 74x588 | octal bidirectional transceiver with IEEE-488 termination resistors | [implemented](ttl_74xx/spec/chips/ttl_74x588.md) |
| Unknown | 74x589 | 8-bit shift register, input latch | [implemented](ttl_74xx/spec/chips/ttl_74x589.md) |
| Unknown | 74x590 | 8-bit binary counter, output registers | [implemented](ttl_74xx/spec/chips/ttl_74x590.md) |
| Unknown | 74x591 | 8-bit binary counter, output registers | [implemented](ttl_74xx/spec/chips/ttl_74x591.md) |
| Unknown | 74x592 | 8-bit binary counter, input registers | [implemented](ttl_74xx/spec/chips/ttl_74x592.md) |
| Unknown | 74x593 | 8-bit binary counter, input registers | [implemented](ttl_74xx/spec/chips/ttl_74x593.md) |
| Unknown | 74x594 | 8-bit shift registers, serial-in, parallel-out, output latches | [implemented](ttl_74xx/spec/chips/ttl_74x594.md) |
| Unknown | 74x595 | 8-bit shift registers, serial-in, parallel-out, output latches, output enable | [implemented](ttl_74xx/spec/chips/ttl_74x595.md) |
| Unknown | 74x596 | 8-bit shift registers, serial-in, parallel-out, output latches, output enable | [implemented](ttl_74xx/spec/chips/ttl_74x596.md) |
| Unknown | 74x597 | 8-bit shift registers, parallel-in, serial-out, input latches | [implemented](ttl_74xx/spec/chips/ttl_74x597.md) |
| Unknown | 74x598 | 8-bit shift register, selectable parallel-in/out input latches | [implemented](ttl_74xx/spec/chips/ttl_74x598.md) |
| Unknown | 74x599 | 8-bit shift registers, serial-in, parallel-out, output latches | [implemented](ttl_74xx/spec/chips/ttl_74x599.md) |
| Unknown | 74x600 | dynamic memory refresh controller, transparent and burst modes, for 4K or 16K dRAM | [implemented](ttl_74xx/spec/chips/ttl_74x600.md) |
| Unknown | 74x601 | dynamic memory refresh controller, transparent and burst modes, for 64K dRAM | [implemented](ttl_74xx/spec/chips/ttl_74x601.md) |
| Unknown | 74x602 | dynamic memory refresh controller, cycle steal and burst modes, for 4K or 16K dRAM | [implemented](ttl_74xx/spec/chips/ttl_74x602.md) |
| Unknown | 74x603 | dynamic memory refresh controller, cycle steal and burst modes, for 64K dRAM | [implemented](ttl_74xx/spec/chips/ttl_74x603.md) |
| Unknown | 74x604 | octal 2-input multiplexer, latch, high-speed | [implemented](ttl_74xx/spec/chips/ttl_74x604.md) |
| Unknown | 74x605 | octal 2-input multiplexer, latch, high-speed | [implemented](ttl_74xx/spec/chips/ttl_74x605.md) |
| Unknown | 74x606 | octal 2-input multiplexer, latch, glitch-free | [implemented](ttl_74xx/spec/chips/ttl_74x606.md) |
| Unknown | 74x607 | octal 2-input multiplexer, latch, glitch-free | [implemented](ttl_74xx/spec/chips/ttl_74x607.md) |
| Unknown | 74x608 | memory cycle controller | [implemented](ttl_74xx/spec/chips/ttl_74x608.md) |
| Unknown | 74x610 | memory mapper, latched | [implemented](ttl_74xx/spec/chips/ttl_74x610.md) |
| Unknown | 74x611 | memory mapper, latched | [implemented](ttl_74xx/spec/chips/ttl_74x611.md) |
| Unknown | 74x612 | memory mapper | [implemented](ttl_74xx/spec/chips/ttl_74x612.md) |
| Unknown | 74x613 | memory mapper | [implemented](ttl_74xx/spec/chips/ttl_74x613.md) |
| Unknown | 74x614 | octal bus transceiver and register, inverting | [implemented](ttl_74xx/spec/chips/ttl_74x614.md) |
| Unknown | 74x615 | octal bus transceiver and register, non-inverting | [implemented](ttl_74xx/spec/chips/ttl_74x615.md) |
| Unknown | 74x616 | 16-bit parallel error detection and correction | [implemented](ttl_74xx/spec/chips/ttl_74x616.md) |
| Unknown | 74x617 | 16-bit parallel error detection and correction | [implemented](ttl_74xx/spec/chips/ttl_74x617.md) |
| Unknown | 74x620 | octal bus transceiver, inverting | [implemented](ttl_74xx/spec/chips/ttl_74x620.md) |
| Unknown | 74x621 | octal bus transceiver, non-inverting | [implemented](ttl_74xx/spec/chips/ttl_74x621.md) |
| Unknown | 74x622 | octal bus transceiver, inverting | [implemented](ttl_74xx/spec/chips/ttl_74x622.md) |
| Unknown | 74x623 | octal bus transceiver, non-inverting | [implemented](ttl_74xx/spec/chips/ttl_74x623.md) |
| Unknown | 74x624 | voltage-controlled oscillator, enable control, range control, two-phase outputs | [excluded](ttl_74xx/spec/chips/ttl_74x624.md) |
| Unknown | 74x625 | dual voltage-controlled oscillator, two-phase outputs | [excluded](ttl_74xx/spec/chips/ttl_74x625.md) |
| Unknown | 74x626 | dual voltage-controlled oscillator, enable control, two-phase outputs | [excluded](ttl_74xx/spec/chips/ttl_74x626.md) |
| Unknown | 74x627 | dual voltage-controlled oscillator | [excluded](ttl_74xx/spec/chips/ttl_74x627.md) |
| Unknown | 74x628 | voltage-controlled oscillator, enable control, range control, external temperature compensation, two-phase outputs | [excluded](ttl_74xx/spec/chips/ttl_74x628.md) |
| Unknown | 74x629 | dual voltage-controlled oscillator, enable control, range control | [excluded](ttl_74xx/spec/chips/ttl_74x629.md) |
| Unknown | 74x630 | 16-bit error detection and correction (EDAC) | [implemented](ttl_74xx/spec/chips/ttl_74x630.md) |
| Unknown | 74x631 | 16-bit error detection and correction | [implemented](ttl_74xx/spec/chips/ttl_74x631.md) |
| Unknown | 74x632 | 32-bit parallel error detection and correction, byte-write | [implemented](ttl_74xx/spec/chips/ttl_74x632.md) |
| Unknown | 74x633 | 32-bit parallel error detection and correction, byte-write | [implemented](ttl_74xx/spec/chips/ttl_74x633.md) |
| Unknown | 74x634 | 32-bit parallel error detection and correction | [implemented](ttl_74xx/spec/chips/ttl_74x634.md) |
| Unknown | 74x635 | 32-bit parallel error detection and correction | [implemented](ttl_74xx/spec/chips/ttl_74x635.md) |
| Unknown | 74x636 | 8-bit parallel error detection and correction | [implemented](ttl_74xx/spec/chips/ttl_74x636.md) |
| Unknown | 74x637 | 8-bit parallel error detection and correction | [implemented](ttl_74xx/spec/chips/ttl_74x637.md) |
| Unknown | 74x638 | octal bus transceiver, inverting outputs | [implemented](ttl_74xx/spec/chips/ttl_74x638.md) |
| Unknown | 74x639 | octal bus transceiver, non-inverting outputs | [implemented](ttl_74xx/spec/chips/ttl_74x639.md) |
| Unknown | 74x640 | octal bus transceiver, inverting outputs | [implemented](ttl_74xx/spec/chips/ttl_74x640.md) |
| Unknown | 74x641 | octal bus transceiver, non-inverting outputs | [implemented](ttl_74xx/spec/chips/ttl_74x641.md) |
| Unknown | 74x642 | octal bus transceiver, inverting outputs | [implemented](ttl_74xx/spec/chips/ttl_74x642.md) |
| Unknown | 74x643 | octal bus transceiver, mix of inverting and non-inverting outputs | [implemented](ttl_74xx/spec/chips/ttl_74x643.md) |
| Unknown | 74x644 | octal bus transceiver, mix of inverting and non-inverting outputs | [implemented](ttl_74xx/spec/chips/ttl_74x644.md) |
| Unknown | 74x645 | octal bus transceiver, non-inverting outputs | [implemented](ttl_74xx/spec/chips/ttl_74x645.md) |
| Unknown | 74x646 | octal bus transceiver/latch/multiplexer, non-inverting outputs | [implemented](ttl_74xx/spec/chips/ttl_74x646.md) |
| Unknown | 74x647 | octal bus transceiver/latch/multiplexer, non-inverting outputs | [implemented](ttl_74xx/spec/chips/ttl_74x647.md) |
| Unknown | 74x648 | octal bus transceiver/latch/multiplexer, inverting outputs | [implemented](ttl_74xx/spec/chips/ttl_74x648.md) |
| Unknown | 74x649 | octal bus transceiver/latch/multiplexer, inverting outputs | [implemented](ttl_74xx/spec/chips/ttl_74x649.md) |
| Unknown | 74x651 | octal bus transceiver/register, inverting outputs | [implemented](ttl_74xx/spec/chips/ttl_74x651.md) |
| Unknown | 74x652 | octal bus transceiver/register, non-inverting outputs | [implemented](ttl_74xx/spec/chips/ttl_74x652.md) |
| Unknown | 74x653 | octal bus transceiver/register, inverting outputs | [implemented](ttl_74xx/spec/chips/ttl_74x653.md) |
| Unknown | 74x654 | octal bus transceiver/register, non-inverting outputs | [implemented](ttl_74xx/spec/chips/ttl_74x654.md) |
| Unknown | 74x655 | octal buffer / line driver with parity, inverting | [implemented](ttl_74xx/spec/chips/ttl_74x655.md) |
| Unknown | 74x656 | octal buffer / line driver with parity, non-inverting | [implemented](ttl_74xx/spec/chips/ttl_74x656.md) |
| Unknown | 74x657 | octal bidirectional transceiver with 8-bit parity generator/checker | [implemented](ttl_74xx/spec/chips/ttl_74x657.md) |
| Unknown | 74x658 | octal bus transceiver, parity, inverting | [implemented](ttl_74xx/spec/chips/ttl_74x658.md) |
| Unknown | 74x659 | octal bus transceiver, parity, non-inverting | [implemented](ttl_74xx/spec/chips/ttl_74x659.md) |
| Unknown | 74x664 | octal bus transceiver, parity, inverting | [implemented](ttl_74xx/spec/chips/ttl_74x664.md) |
| Unknown | 74x665 | octal bus transceiver, parity, non-inverting | [implemented](ttl_74xx/spec/chips/ttl_74x665.md) |
| Unknown | 74x666 | 8-bit D-type transparent read-back latch, non-inverting | [implemented](ttl_74xx/spec/chips/ttl_74x666.md) |
| Unknown | 74x667 | 8-bit D-type transparent read-back latch, inverting | [implemented](ttl_74xx/spec/chips/ttl_74x667.md) |
| Unknown | 74x668 | synchronous 4-bit decade up/down counter | [implemented](ttl_74xx/spec/chips/ttl_74x668.md) |
| Unknown | 74x669 | synchronous 4-bit binary up/down counter | [implemented](ttl_74xx/spec/chips/ttl_74x669.md) |
| Unknown | 74x670 | 16-bit register file (4x4) | [implemented](ttl_74xx/spec/chips/ttl_74x670.md) |
| Unknown | 74x671 | 4-bit bidirectional shift register/latch/multiplexer, direct clear | [implemented](ttl_74xx/spec/chips/ttl_74x671.md) |
| Unknown | 74x672 | 4-bit bidirectional shift register/latch/multiplexer, synchronous clear | [implemented](ttl_74xx/spec/chips/ttl_74x672.md) |
| Unknown | 74x673 | 16-bit serial-in, serial/parallel-out shift register, output storage registers | [implemented](ttl_74xx/spec/chips/ttl_74x673.md) |
| Unknown | 74x674 | 16-bit parallel-in, serial-out shift register | [implemented](ttl_74xx/spec/chips/ttl_74x674.md) |
| Unknown | 74x675 | 16-bit serial-in, serial/parallel-out shift register | [implemented](ttl_74xx/spec/chips/ttl_74x675.md) |
| Unknown | 74x676 | 16-bit serial/parallel-in, serial-out shift register | [implemented](ttl_74xx/spec/chips/ttl_74x676.md) |
| Unknown | 74x677 | 16-bit address comparator, enable | [implemented](ttl_74xx/spec/chips/ttl_74x677.md) |
| Unknown | 74x678 | 16-bit address comparator, latch | [implemented](ttl_74xx/spec/chips/ttl_74x678.md) |
| Unknown | 74x679 | 12-bit address comparator, latch | [implemented](ttl_74xx/spec/chips/ttl_74x679.md) |
| Unknown | 74x680 | 12-bit address comparator, enable | [implemented](ttl_74xx/spec/chips/ttl_74x680.md) |
| Unknown | 74x681 | 4-bit parallel binary accumulator | [implemented](ttl_74xx/spec/chips/ttl_74x681.md) |
| Unknown | 74x682 | 8-bit magnitude comparator, P>Q output | [implemented](ttl_74xx/spec/chips/ttl_74x682.md) |
| Unknown | 74x683 | 8-bit magnitude comparator, P>Q output | [implemented](ttl_74xx/spec/chips/ttl_74x683.md) |
| Unknown | 74x684 | 8-bit magnitude comparator, P>Q output | [implemented](ttl_74xx/spec/chips/ttl_74x684.md) |
| Unknown | 74x685 | 8-bit magnitude comparator, P>Q output | [implemented](ttl_74xx/spec/chips/ttl_74x685.md) |
| Unknown | 74x686 | 8-bit magnitude comparator, P>Q output, enable | [implemented](ttl_74xx/spec/chips/ttl_74x686.md) |
| Unknown | 74x687 | 8-bit magnitude comparator, P>Q output, enable | [implemented](ttl_74xx/spec/chips/ttl_74x687.md) |
| Unknown | 74x688 | 8-bit magnitude comparator, enable | [implemented](ttl_74xx/spec/chips/ttl_74x688.md) |
| Unknown | 74x689 | 8-bit magnitude comparator, enable | [implemented](ttl_74xx/spec/chips/ttl_74x689.md) |
| Unknown | 74x690 | 4-bit decimal counter/latch/multiplexer, asynchronous clear | [implemented](ttl_74xx/spec/chips/ttl_74x690.md) |
| Unknown | 74x691 | 4-bit binary counter/latch/multiplexer, asynchronous clear | [implemented](ttl_74xx/spec/chips/ttl_74x691.md) |
| Unknown | 74x692 | 4-bit decimal counter/latch/multiplexer, synchronous clear | [implemented](ttl_74xx/spec/chips/ttl_74x692.md) |
| Unknown | 74x693 | 4-bit binary counter/latch/multiplexer, synchronous clear | [implemented](ttl_74xx/spec/chips/ttl_74x693.md) |
| Unknown | 74x694 | 4-bit decimal counter/latch/multiplexer, synchronous and asynchronous clears | [pending](ttl_74xx/spec/chips/ttl_74x694.md) |
| Unknown | 74x695 | 4-bit binary counter/latch/multiplexer, synchronous and asynchronous clears | [pending](ttl_74xx/spec/chips/ttl_74x695.md) |
| Unknown | 74x696 | 4-bit decimal counter/register/multiplexer, asynchronous clear | [implemented](ttl_74xx/spec/chips/ttl_74x696.md) |
| Unknown | 74x697 | 4-bit binary counter/register/multiplexer, asynchronous clear | [implemented](ttl_74xx/spec/chips/ttl_74x697.md) |
| Unknown | 74x698 | 4-bit decimal counter/register/multiplexer, synchronous clear | [implemented](ttl_74xx/spec/chips/ttl_74x698.md) |
| Unknown | 74x699 | 4-bit binary counter/register/multiplexer, synchronous clear | [implemented](ttl_74xx/spec/chips/ttl_74x699.md) |
| Unknown | 74x700 | octal dRAM driver, inverting | [implemented](ttl_74xx/spec/chips/ttl_74x700.md) |
| Unknown | 74x701 | 8-bit register/counter/comparator | [pending](ttl_74xx/spec/chips/ttl_74x701.md) |
| Unknown | 74x702 | 8-bit registered read-back transceiver | [pending](ttl_74xx/spec/chips/ttl_74x702.md) |
| Unknown | 74x705 | arithmetic logic unit for digital signal processing applications | [pending](ttl_74xx/spec/chips/ttl_74x705.md) |
| Unknown | 74x707 | 8-bit TTL-ECL shift register | [pending](ttl_74xx/spec/chips/ttl_74x707.md) |
| Unknown | 74x708 | 576-bit FIFO memory (64x9) | [implemented](ttl_74xx/spec/chips/ttl_74x708.md) |
| Unknown | 74x710 | 8-bit single-supply TTL-ECL shift register | [pending](ttl_74xx/spec/chips/ttl_74x710.md) |
| Unknown | 74x711 | quint 2-to-1 multiplexers | [implemented](ttl_74xx/spec/chips/ttl_74x711.md) |
| Unknown | 74x712 | quint 3-to-1 multiplexers | [implemented](ttl_74xx/spec/chips/ttl_74x712.md) |
| Unknown | 74x715 | programmable video sync generator | [pending](ttl_74xx/spec/chips/ttl_74x715.md) |
| Unknown | 74x716 | programmable decade counter | [implemented](ttl_74xx/spec/chips/ttl_74x716.md) |
| Unknown | 74x718 | programmable binary counter | [implemented](ttl_74xx/spec/chips/ttl_74x718.md) |
| Unknown | 74x723 | 576-bit FIFO memory (64x9) | [implemented](ttl_74xx/spec/chips/ttl_74x723.md) |
| Unknown | 74x724 | voltage-controlled multivibrator | [excluded](ttl_74xx/spec/chips/ttl_74x724.md) |
| Unknown | 74x725 | 4608-bit FIFO memory (512x9) | [implemented](ttl_74xx/spec/chips/ttl_74x725.md) |
| Unknown | 74x730 | octal dRAM driver, inverting | [implemented](ttl_74xx/spec/chips/ttl_74x730.md) |
| Unknown | 74x731 | octal dRAM driver, non-inverting | [implemented](ttl_74xx/spec/chips/ttl_74x731.md) |
| Unknown | 74x732 | 4-bit 3-bus multiplexer, inverting | [implemented](ttl_74xx/spec/chips/ttl_74x732.md) |
| Unknown | 74x733 | 4-bit 3-bus multiplexer, non-inverting | [implemented](ttl_74xx/spec/chips/ttl_74x733.md) |
| Unknown | 74x734 | octal dRAM driver, non-inverting | [implemented](ttl_74xx/spec/chips/ttl_74x734.md) |
| Unknown | 74x740 | dual 4-bit line driver, inverting | [implemented](ttl_74xx/spec/chips/ttl_74x740.md) |
| Unknown | 74x741 | dual 4-bit line driver, non-inverting, complementary enable inputs | [implemented](ttl_74xx/spec/chips/ttl_74x741.md) |
| Unknown | 74x742 | octal line driver, inverting | [implemented](ttl_74xx/spec/chips/ttl_74x742.md) |
| Unknown | 74x743 | octal line driver, non-inverting | [implemented](ttl_74xx/spec/chips/ttl_74x743.md) |
| Unknown | 74x744 | dual 4-bit line driver, non-inverting | [implemented](ttl_74xx/spec/chips/ttl_74x744.md) |
| Unknown | 74x746 | octal buffer / line driver, inverting | [implemented](ttl_74xx/spec/chips/ttl_74x746.md) |
| Unknown | 74x747 | octal buffer / line driver, non-inverting | [implemented](ttl_74xx/spec/chips/ttl_74x747.md) |
| Unknown | 74x748 | 8 to 3-line priority encoder (glitch-less) | [implemented](ttl_74xx/spec/chips/ttl_74x748.md) |
| Unknown | 74x756 | octal buffer/line driver, inverting outputs | [implemented](ttl_74xx/spec/chips/ttl_74x756.md) |
| Unknown | 74x757 | octal buffer/line driver, non-inverting outputs, complementary enable inputs | [implemented](ttl_74xx/spec/chips/ttl_74x757.md) |
| Unknown | 74x758 | quadruple bus transceivers, inverting outputs | [implemented](ttl_74xx/spec/chips/ttl_74x758.md) |
| Unknown | 74x759 | quadruple bus transceivers, non-inverting outputs | [implemented](ttl_74xx/spec/chips/ttl_74x759.md) |
| Unknown | 74x760 | octal buffer/line driver, non-inverting outputs | [implemented](ttl_74xx/spec/chips/ttl_74x760.md) |
| Unknown | 74x762 | octal buffer/line driver, inverting and non-inverting outputs | [implemented](ttl_74xx/spec/chips/ttl_74x762.md) |
| Unknown | 74x763 | octal buffer/line driver, inverting outputs, complementary enable inputs | [implemented](ttl_74xx/spec/chips/ttl_74x763.md) |
| Unknown | 74x764 | dual-port dRAM controller | [pending](ttl_74xx/spec/chips/ttl_74x764.md) |
| Unknown | 74x765 | dual-port dRAM controller with address latch | [pending](ttl_74xx/spec/chips/ttl_74x765.md) |
| Unknown | 74x776 | 8-bit latched transceiver for FutureBus | [pending](ttl_74xx/spec/chips/ttl_74x776.md) |
| Unknown | 74x777 | triple latched transceiver | [pending](ttl_74xx/spec/chips/ttl_74x777.md) |
| Unknown | 74x779 | 8-bit bidirectional binary counter | [implemented](ttl_74xx/spec/chips/ttl_74x779.md) |
| Unknown | 74x783 | synchronous address multiplexer for display systems | [pending](ttl_74xx/spec/chips/ttl_74x783.md) |
| Unknown | 74x784 | 8-bit serial/parallel multiplier with adder/subtractor | [pending](ttl_74xx/spec/chips/ttl_74x784.md) |
| Unknown | 74x785 | synchronous address multiplexer for display systems with 256-column refresh | [pending](ttl_74xx/spec/chips/ttl_74x785.md) |
| Unknown | 74x786 | 4-input asynchronous bus arbiter | [pending](ttl_74xx/spec/chips/ttl_74x786.md) |
| Unknown | 74x790 | error detection and correction (EDAC) | [pending](ttl_74xx/spec/chips/ttl_74x790.md) |
| Unknown | 74x793 | 8-bit latch, readback | [implemented](ttl_74xx/spec/chips/ttl_74x793.md) |
| Unknown | 74x794 | 8-bit register, readback | [implemented](ttl_74xx/spec/chips/ttl_74x794.md) |
| Unknown | 74x795 | octal buffer, non-inverting, shared enable | [implemented](ttl_74xx/spec/chips/ttl_74x795.md) |
| Unknown | 74x796 | octal buffer, inverting, shared enable | [implemented](ttl_74xx/spec/chips/ttl_74x796.md) |
| Unknown | 74x797 | octal buffer, non-inverting, enable for 4 buffers each | [implemented](ttl_74xx/spec/chips/ttl_74x797.md) |
| Unknown | 74x798 | octal buffer, inverting, enable for 4 buffers each | [implemented](ttl_74xx/spec/chips/ttl_74x798.md) |
| Unknown | 74x800 | triple 4-input AND/NAND drivers | [implemented](ttl_74xx/spec/chips/ttl_74x800.md) |
| Unknown | 74x802 | triple 4-input OR/NOR drivers | [implemented](ttl_74xx/spec/chips/ttl_74x802.md) |
| Unknown | 74x803 | quad D flip flops with matched propagation delays | [implemented](ttl_74xx/spec/chips/ttl_74x803.md) |
| Unknown | 74x804 | hex 2-input NAND drivers | [implemented](ttl_74xx/spec/chips/ttl_74x804.md) |
| Unknown | 74x805 | hex 2-input NOR drivers | [implemented](ttl_74xx/spec/chips/ttl_74x805.md) |
| Unknown | 74x807 | 1-to-10 clock driver | [implemented](ttl_74xx/spec/chips/ttl_74x807.md) |
| Unknown | 74x808 | hex 2-input AND drivers | [implemented](ttl_74xx/spec/chips/ttl_74x808.md) |
| Unknown | 74x810 | quad 2-input XNOR gates | [implemented](ttl_74xx/spec/chips/ttl_74x810.md) |
| Unknown | 74x811 | quad 2-input XNOR gates | [implemented](ttl_74xx/spec/chips/ttl_74x811.md) |
| Unknown | 74x817 | GTL+ to LV-TTL 1-to-6 fanout / LV-TTL to GTL+ 1-to-2 fanout driver | [implemented](ttl_74xx/spec/chips/ttl_74x817.md) |
| Unknown | 74x818 | 8-bit diagnostic register | [implemented](ttl_74xx/spec/chips/ttl_74x818.md) |
| Unknown | 74x819 | 8-bit diagnostic / pipeline register | [pending](ttl_74xx/spec/chips/ttl_74x819.md) |
| Unknown | 74x821 | 10-bit bus interface flip-flop | [implemented](ttl_74xx/spec/chips/ttl_74x821.md) |
| Unknown | 74x822 | 10-bit bus interface flip-flop, inverting inputs | [implemented](ttl_74xx/spec/chips/ttl_74x822.md) |
| Unknown | 74x823 | 9-bit D-type flip-flops, clear and clock enable inputs | [implemented](ttl_74xx/spec/chips/ttl_74x823.md) |
| Unknown | 74x824 | 9-bit D-type flip-flops, clear and clock enable inputs, inverting inputs | [implemented](ttl_74xx/spec/chips/ttl_74x824.md) |
| Unknown | 74x825 | 8-bit D-type flip-flop, clear and clock enable inputs | [implemented](ttl_74xx/spec/chips/ttl_74x825.md) |
| Unknown | 74x826 | 8-bit D-type flip-flop, clear and clock enable inputs, inverting inputs | [implemented](ttl_74xx/spec/chips/ttl_74x826.md) |
| Unknown | 74x827 | 10-bit buffer, non-inverting | [implemented](ttl_74xx/spec/chips/ttl_74x827.md) |
| Unknown | 74x828 | 10-bit buffer, inverting | [implemented](ttl_74xx/spec/chips/ttl_74x828.md) |
| Unknown | 74x832 | hex 2-input OR drivers | [implemented](ttl_74xx/spec/chips/ttl_74x832.md) |
| Unknown | 74x833 | 8-bit to 9-bit bus transceiver with parity register, non-inverting | [implemented](ttl_74xx/spec/chips/ttl_74x833.md) |
| Unknown | 74x834 | 8-bit to 9-bit bus transceiver with parity register, inverting | [implemented](ttl_74xx/spec/chips/ttl_74x834.md) |
| Unknown | 74x835 | 8-bit shift register with 2:1 input multiplexers, one input latched, serial output | [implemented](ttl_74xx/spec/chips/ttl_74x835.md) |
| Unknown | 74x839 | field-programmable logic array 14x32x6 | [pending](ttl_74xx/spec/chips/ttl_74x839.md) |
| Unknown | 74x840 | field-programmable logic array 14x32x6 | [pending](ttl_74xx/spec/chips/ttl_74x840.md) |
| Unknown | 74x841 | 10-bit D-type flip-flop | [implemented](ttl_74xx/spec/chips/ttl_74x841.md) |
| Unknown | 74x842 | 10-bit D-type flip-flop, inverting inputs | [implemented](ttl_74xx/spec/chips/ttl_74x842.md) |
| Unknown | 74x843 | 9-bit D flip-flops, clear and set inputs | [implemented](ttl_74xx/spec/chips/ttl_74x843.md) |
| Unknown | 74x844 | 9-bit D flip-flops, clear and set inputs, inverting inputs | [implemented](ttl_74xx/spec/chips/ttl_74x844.md) |
| Unknown | 74x845 | 8-bit D flip-flops, clear and set inputs | [implemented](ttl_74xx/spec/chips/ttl_74x845.md) |
| Unknown | 74x846 | 8-bit D flip-flops, clear and set inputs, inverting inputs | [implemented](ttl_74xx/spec/chips/ttl_74x846.md) |
| Unknown | 74x848 | 8 to 3-line priority encoder (glitch-less) | [pending](ttl_74xx/spec/chips/ttl_74x848.md) |
| Unknown | 74x850 | 1 of 16 data selector/multiplexer, clocked select | [implemented](ttl_74xx/spec/chips/ttl_74x850.md) |
| Unknown | 74x851 | 1 of 16 data selector/multiplexer | [implemented](ttl_74xx/spec/chips/ttl_74x851.md) |
| Unknown | 74x852 | 8-bit universal transceiver port controller | [pending](ttl_74xx/spec/chips/ttl_74x852.md) |
| Unknown | 74x853 | 8-bit to 9-bit bus transceiver with parity latch, non-inverting | [pending](ttl_74xx/spec/chips/ttl_74x853.md) |
| Unknown | 74x854 | 8-bit to 9-bit bus transceiver with parity latch, inverting | [pending](ttl_74xx/spec/chips/ttl_74x854.md) |
| Unknown | 74x856 | 8-bit universal transceiver port controller | [pending](ttl_74xx/spec/chips/ttl_74x856.md) |
| Unknown | 74x857 | hex 2-line to 1-line multiplexer | [implemented](ttl_74xx/spec/chips/ttl_74x857.md) |
| Unknown | 74x861 | 10-bit bus transceiver, non-inverting | [implemented](ttl_74xx/spec/chips/ttl_74x861.md) |
| Unknown | 74x862 | 10-bit bus transceiver, inverting | [implemented](ttl_74xx/spec/chips/ttl_74x862.md) |
| Unknown | 74x863 | 9-bit bus transceiver, non-inverting | [implemented](ttl_74xx/spec/chips/ttl_74x863.md) |
| Unknown | 74x864 | 9-bit bus transceiver, inverting | [implemented](ttl_74xx/spec/chips/ttl_74x864.md) |
| Unknown | 74x866 | 8-bit magnitude comparator with latches | [implemented](ttl_74xx/spec/chips/ttl_74x866.md) |
| Unknown | 74x867 | synchronous 8-bit up/down counter, asynchronous clear | [implemented](ttl_74xx/spec/chips/ttl_74x867.md) |
| Unknown | 74x869 | synchronous 8-bit up/down counter, synchronous clear | [implemented](ttl_74xx/spec/chips/ttl_74x869.md) |
| Unknown | 74x870 | dual 16x4 register files | [implemented](ttl_74xx/spec/chips/ttl_74x870.md) |
| Unknown | 74x871 | dual 16x4 register files | [implemented](ttl_74xx/spec/chips/ttl_74x871.md) |
| Unknown | 74x873 | dual 4-bit transparent latch with clear | [implemented](ttl_74xx/spec/chips/ttl_74x873.md) |
| Unknown | 74x874 | dual 4-bit edge-triggered D flip-flops with clear | [implemented](ttl_74xx/spec/chips/ttl_74x874.md) |
| Unknown | 74x876 | dual 4-bit edge-triggered D flip-flops with set, inverting outputs | [implemented](ttl_74xx/spec/chips/ttl_74x876.md) |
| Unknown | 74x877 | 8-bit universal transceiver port controller | [pending](ttl_74xx/spec/chips/ttl_74x877.md) |
| Unknown | 74x878 | dual 4-bit D-type flip-flop, synchronous clear, non-inverting outputs | [implemented](ttl_74xx/spec/chips/ttl_74x878.md) |
| Unknown | 74x879 | dual 4-bit D-type flip-flop, synchronous clear, inverting outputs | [implemented](ttl_74xx/spec/chips/ttl_74x879.md) |
| Unknown | 74x880 | dual 4-bit transparent latch with clear, inverting outputs | [implemented](ttl_74xx/spec/chips/ttl_74x880.md) |
| Unknown | 74x881 | 4-bit arithmetic logic unit | [implemented](ttl_74xx/spec/chips/ttl_74x881.md) |
| Unknown | 74x882 | 32-bit lookahead carry generator | [implemented](ttl_74xx/spec/chips/ttl_74x882.md) |
| Unknown | 74x885 | 8-bit magnitude comparator | [implemented](ttl_74xx/spec/chips/ttl_74x885.md) |
| Unknown | 74x887 | 8-bit processor element (non-cascadable version of 74x888) | [pending](ttl_74xx/spec/chips/ttl_74x887.md) |
| Unknown | 74x888 | 8-bit processor slice | [pending](ttl_74xx/spec/chips/ttl_74x888.md) |
| Unknown | 74x889 | 8-bit processor slice | [pending](ttl_74xx/spec/chips/ttl_74x889.md) |
| Unknown | 74x890 | microoperation sequencer | [pending](ttl_74xx/spec/chips/ttl_74x890.md) |
| Unknown | 74x891 | microoperation sequencer | [pending](ttl_74xx/spec/chips/ttl_74x891.md) |
| Unknown | 74x895 | 8-bit memory address generator | [pending](ttl_74xx/spec/chips/ttl_74x895.md) |
| Unknown | 74x897 | 16-bit parallel/serial barrel shifter | [pending](ttl_74xx/spec/chips/ttl_74x897.md) |
| Unknown | 74x899 | 9-bit latchable transceiver with parity generator / checker | [pending](ttl_74xx/spec/chips/ttl_74x899.md) |
| Unknown | 74x900 | quad 2-input NAND gate | [implemented](ttl_74xx/spec/chips/ttl_74x900.md) |
| Unknown | 74x901 | hex inverting TTL buffer | [implemented](ttl_74xx/spec/chips/ttl_74x901.md) |
| Unknown | 74x904 | hex non-inverting PMOS buffer | [implemented](ttl_74xx/spec/chips/ttl_74x904.md) |
| Unknown | 74x905 | 12-bit successive approximation register | [pending](ttl_74xx/spec/chips/ttl_74x905.md) |
| Unknown | 74x906 | hex open drain n-channel buffers | [implemented](ttl_74xx/spec/chips/ttl_74x906.md) |
| Unknown | 74x907 | hex open drain p-channel buffers | [implemented](ttl_74xx/spec/chips/ttl_74x907.md) |
| Unknown | 74x908 | dual 2-input NAND 30 V / 250 mA relay driver | [implemented](ttl_74xx/spec/chips/ttl_74x908.md) |
| Unknown | 74x909 | quad voltage comparator | [excluded](ttl_74xx/spec/chips/ttl_74x909.md) |
| Unknown | 74x910 | 256-bit RAM (64x4) | [implemented](ttl_74xx/spec/chips/ttl_74x910.md) |
| Unknown | 74x911 | 4-digit expandable display controller | [implemented](ttl_74xx/spec/chips/ttl_74x911.md) |
| Unknown | 74x912 | 6-digit BCD display controller and driver | [implemented](ttl_74xx/spec/chips/ttl_74x912.md) |
| Unknown | 74x913 | 6-digit BCD display controller and driver, no decimal point | [implemented](ttl_74xx/spec/chips/ttl_74x913.md) |
| Unknown | 74x914 | hex inverter gate, extended input voltage | [implemented](ttl_74xx/spec/chips/ttl_74x914.md) |
| Unknown | 74x915 | 7-segment to BCD converter | [implemented](ttl_74xx/spec/chips/ttl_74x915.md) |
| Unknown | 74x917 | 6-digit hex display controller and driver | [implemented](ttl_74xx/spec/chips/ttl_74x917.md) |
| Unknown | 74x918 | dual 2-input NAND 30 V / 250 mA relay driver | [implemented](ttl_74xx/spec/chips/ttl_74x918.md) |
| Unknown | 74x920 | 1024-bit RAM (256x4), separate data inputs and outputs | [implemented](ttl_74xx/spec/chips/ttl_74x920.md) |
| Unknown | 74x921 | 1024-bit RAM (256x4) | [implemented](ttl_74xx/spec/chips/ttl_74x921.md) |
| Unknown | 74x922 | 16-key encoder | [implemented](ttl_74xx/spec/chips/ttl_74x922.md) |
| Unknown | 74x923 | 20-key encoder | [implemented](ttl_74xx/spec/chips/ttl_74x923.md) |
| Unknown | 74x925 | 4-digit counter/display driver | [pending](ttl_74xx/spec/chips/ttl_74x925.md) |
| Unknown | 74x926 | 4-digit decade counter/display driver, carry out and latch (up to 9999) | [pending](ttl_74xx/spec/chips/ttl_74x926.md) |
| Unknown | 74x927 | 4-digit timer counter/display driver (up to 9599, intended as time elapsed, i.e. 9:59.9 min) | [pending](ttl_74xx/spec/chips/ttl_74x927.md) |
| Unknown | 74x928 | 4-digit counter/display driver (up to 1999) | [pending](ttl_74xx/spec/chips/ttl_74x928.md) |
| Unknown | 74x929 | 1024-bit RAM (1024x1), single chip select | [implemented](ttl_74xx/spec/chips/ttl_74x929.md) |
| Unknown | 74x930 | 1024-bit RAM (1024x1), three chip selects | [implemented](ttl_74xx/spec/chips/ttl_74x930.md) |
| Unknown | 74x932 | phase comparator | [pending](ttl_74xx/spec/chips/ttl_74x932.md) |
| Unknown | 74x933 | 7-bit address bus comparator | [implemented](ttl_74xx/spec/chips/ttl_74x933.md) |
| Unknown | 74934 | ADC similar to ADC0829, see corresponding NSC datasheet | [excluded](ttl_74xx/spec/chips/ttl_74934.md) |
| Unknown | 74x935 | ADC for 3.5-digit digital voltmeters, multiplexed 7-segment display outputs | [excluded](ttl_74xx/spec/chips/ttl_74x935.md) |
| Unknown | 74x936 | ADC for 3.75-digit digital voltmeters, multiplexed 7-segment display outputs | [excluded](ttl_74xx/spec/chips/ttl_74x936.md) |
| Unknown | 74x937 | ADC for 3.5-digit digital voltmeters, multiplexed BCD outputs | [excluded](ttl_74xx/spec/chips/ttl_74x937.md) |
| Unknown | 74x938 | ADC for 3.75-digit digital voltmeters, multiplexed BCD outputs | [excluded](ttl_74xx/spec/chips/ttl_74x938.md) |
| Unknown | 74x940 | octal bus/line drivers/line receivers | [implemented](ttl_74xx/spec/chips/ttl_74x940.md) |
| Unknown | 74x941 | octal bus/line drivers/line receivers | [implemented](ttl_74xx/spec/chips/ttl_74x941.md) |
| Unknown | 74x942 | 300 baud Bell 103 modem (+/- 5 V supply) | [pending](ttl_74xx/spec/chips/ttl_74x942.md) |
| Unknown | 74x943 | 300 baud Bell 103 modem (single 5 V supply) | [pending](ttl_74xx/spec/chips/ttl_74x943.md) |
| Unknown | 74x945 | 4-digit up/down counter, decoder and LCD driver, output latch | [pending](ttl_74xx/spec/chips/ttl_74x945.md) |
| Unknown | 74x946 | 4.5-digit counter, decoder and LCD driver, leading zero blanking | [pending](ttl_74xx/spec/chips/ttl_74x946.md) |
| Unknown | 74x947 | 4-digit up/down counter, decoder and LCD driver, leading zero blanking | [pending](ttl_74xx/spec/chips/ttl_74x947.md) |
| Unknown | 74x948 | 8-bit ADC with 16-channel analog multiplexer | [excluded](ttl_74xx/spec/chips/ttl_74x948.md) |
| Unknown | 74x949 | 8-bit ADC with 8-channel analog multiplexer | [excluded](ttl_74xx/spec/chips/ttl_74x949.md) |
| Unknown | 74x950 | 8-bit ADC with 8-channel analog multiplexer and sample and hold | [excluded](ttl_74xx/spec/chips/ttl_74x950.md) |
| Unknown | 74x952 | dual rank 8-bit shift register, synchronous clear | [implemented](ttl_74xx/spec/chips/ttl_74x952.md) |
| Unknown | 74x962 | dual rank 8-bit shift register, register exchange mode | [implemented](ttl_74xx/spec/chips/ttl_74x962.md) |
| Unknown | 74x963 | dual rank 8-bit shift register, synchronous clear | [implemented](ttl_74xx/spec/chips/ttl_74x963.md) |
| Unknown | 74x964 | dual rank 8-bit shift register, synchronous and asynchronous clear | [implemented](ttl_74xx/spec/chips/ttl_74x964.md) |
| Unknown | 74x968 | controller/driver for 16k/64k/256k/1M dRAM | [implemented](ttl_74xx/spec/chips/ttl_74x968.md) |
| Unknown | 74x978 | octal flip-flop with serial scanner | [implemented](ttl_74xx/spec/chips/ttl_74x978.md) |
| Unknown | 74x979 | 9-bit registered transceiver with parity generator/checker for FutureBus | [implemented](ttl_74xx/spec/chips/ttl_74x979.md) |
| Unknown | 74x989 | 64-bit RAM (16x4), inverting output | [implemented](ttl_74xx/spec/chips/ttl_74x989.md) |
| Unknown | 74x990 | 8-bit D-type transparent read-back latch, non-inverting | [implemented](ttl_74xx/spec/chips/ttl_74x990.md) |
| Unknown | 74x991 | 8-bit D-type transparent read-back latch, inverting | [implemented](ttl_74xx/spec/chips/ttl_74x991.md) |
| Unknown | 74x992 | 9-bit D-type transparent read-back latch, non-inverting | [implemented](ttl_74xx/spec/chips/ttl_74x992.md) |
| Unknown | 74x993 | 9-bit D-type transparent read-back latch, inverting | [implemented](ttl_74xx/spec/chips/ttl_74x993.md) |
| Unknown | 74x994 | 10-bit D-type transparent read-back latch, non-inverting | [implemented](ttl_74xx/spec/chips/ttl_74x994.md) |
| Unknown | 74x995 | 10-bit D-type transparent read-back latch, inverting | [implemented](ttl_74xx/spec/chips/ttl_74x995.md) |
| Unknown | 74x996 | 8-bit D-type edge-triggered read-back latch | [implemented](ttl_74xx/spec/chips/ttl_74x996.md) |
| Unknown | 74x1000 | quad 2-input NAND gate | [implemented](ttl_74xx/spec/chips/ttl_74x1000.md) |
| Unknown | 74x1002 | quad 2-input NOR gate | [implemented](ttl_74xx/spec/chips/ttl_74x1002.md) |
| Unknown | 74x1003 | quad 2-input NAND gate | [implemented](ttl_74xx/spec/chips/ttl_74x1003.md) |
| Unknown | 74x1004 | hex inverting buffer | [implemented](ttl_74xx/spec/chips/ttl_74x1004.md) |
| Unknown | 74x1005 | hex inverting buffer | [implemented](ttl_74xx/spec/chips/ttl_74x1005.md) |
| Unknown | 74x1008 | quad 2-input AND gate | [implemented](ttl_74xx/spec/chips/ttl_74x1008.md) |
| Unknown | 74x1011 | triple 3-input AND gate | [implemented](ttl_74xx/spec/chips/ttl_74x1011.md) |
| Unknown | 74x1017 | 16x16-bit parallel multiplier | [pending](ttl_74xx/spec/chips/ttl_74x1017.md) |
| Unknown | 74x1018 | 18-bit Schottky diode R-C bus termination array | [excluded](ttl_74xx/spec/chips/ttl_74x1018.md) |
| Unknown | 74x1020 | dual 4-input NAND gate | [implemented](ttl_74xx/spec/chips/ttl_74x1020.md) |
| Unknown | 74x1032 | quad 2-input OR gate | [implemented](ttl_74xx/spec/chips/ttl_74x1032.md) |
| Unknown | 74x1034 | hex non-inverting buffer | [implemented](ttl_74xx/spec/chips/ttl_74x1034.md) |
| Unknown | 74x1035 | hex non-inverting buffer | [implemented](ttl_74xx/spec/chips/ttl_74x1035.md) |
| Unknown | 74x1036 | quad 2-input NOR gate | [implemented](ttl_74xx/spec/chips/ttl_74x1036.md) |
| Unknown | 74x1050 | 12-bit Schottky diode bus termination array, clamp to GND | [excluded](ttl_74xx/spec/chips/ttl_74x1050.md) |
| Unknown | 74x1051 | 12-bit Schottky diode bus termination array, clamp to GND/V | [excluded](ttl_74xx/spec/chips/ttl_74x1051.md) |
| Unknown | 74x1052 | 16-bit Schottky diode bus termination array, clamp to GND | [excluded](ttl_74xx/spec/chips/ttl_74x1052.md) |
| Unknown | 74x1053 | 16-bit Schottky diode bus termination array, clamp to GND/V | [excluded](ttl_74xx/spec/chips/ttl_74x1053.md) |
| Unknown | 74x1056 | 8-bit Schottky diode bus termination array, clamp to GND | [excluded](ttl_74xx/spec/chips/ttl_74x1056.md) |
| Unknown | 74x1071 | 10-bit bus termination array with bus-hold function | [implemented](ttl_74xx/spec/chips/ttl_74x1071.md) |
| Unknown | 74x1073 | 16-bit bus termination array with bus-hold function | [implemented](ttl_74xx/spec/chips/ttl_74x1073.md) |
| Unknown | 74x1074 | dual D negative edge triggered flip-flop, asynchronous preset and clear | [implemented](ttl_74xx/spec/chips/ttl_74x1074.md) |
| Unknown | 74x1181 | 4-bit arithmetic logic unit | [implemented](ttl_74xx/spec/chips/ttl_74x1181.md) |
| Unknown | 74x1240 | octal buffer / line driver, inverting (lower-power version of 74x240) | [implemented](ttl_74xx/spec/chips/ttl_74x1240.md) |
| Unknown | 74x1241 | octal buffer / line driver, non-inverting (lower-power version of 74x241) | [implemented](ttl_74xx/spec/chips/ttl_74x1241.md) |
| Unknown | 74x1242 | quad bus transceiver, inverting (lower-power version of 74x242) | [implemented](ttl_74xx/spec/chips/ttl_74x1242.md) |
| Unknown | 74x1243 | quad bus transceiver, non-inverting (lower-power version of 74x243) | [implemented](ttl_74xx/spec/chips/ttl_74x1243.md) |
| Unknown | 74x1244 | octal buffer / driver, non-inverting (lower-power version of 74x244) | [implemented](ttl_74xx/spec/chips/ttl_74x1244.md) |
| Unknown | 74x1245 | octal bus transceiver (lower-power version of 74x245) | [implemented](ttl_74xx/spec/chips/ttl_74x1245.md) |
| Unknown | 74x1280 | 9-bit parity generator/checker with registered outputs | [implemented](ttl_74xx/spec/chips/ttl_74x1280.md) |
| Unknown | 74x1284 | parallel printer interface transceiver / buffer (IEEE 1284) | [implemented](ttl_74xx/spec/chips/ttl_74x1284.md) |
| Unknown | 74x1394 | 2-bit GTLP transceiver with split LV-TTL port | [implemented](ttl_74xx/spec/chips/ttl_74x1394.md) |
| Unknown | 74x1395 | Dual 1-bit GTLP transceiver with split LV-TTL port | [implemented](ttl_74xx/spec/chips/ttl_74x1395.md) |
| Unknown | 74x1403 | 8-bit bus receiver plus 4-bit bus driver | [implemented](ttl_74xx/spec/chips/ttl_74x1403.md) |
| Unknown | 74x1404 | oscillator driver | [excluded](ttl_74xx/spec/chips/ttl_74x1404.md) |
| Unknown | 74x1604 | dual 8-bit transparent latch with output multiplexer | [implemented](ttl_74xx/spec/chips/ttl_74x1604.md) |
| Unknown | 74x1612 | 18-bit LV-TTL-to-GTLP adjustable-edge-rate universal bus transceiver | [implemented](ttl_74xx/spec/chips/ttl_74x1612.md) |
| Unknown | 74x1620 | octal bus transceiver, inverting | [implemented](ttl_74xx/spec/chips/ttl_74x1620.md) |
| Unknown | 74x1621 | octal bus transceiver, non-inverting | [implemented](ttl_74xx/spec/chips/ttl_74x1621.md) |
| Unknown | 74x1622 | octal bus transceiver, inverting | [implemented](ttl_74xx/spec/chips/ttl_74x1622.md) |
| Unknown | 74x1623 | octal bus transceiver, non-inverting | [implemented](ttl_74xx/spec/chips/ttl_74x1623.md) |
| Unknown | 74x1627 | 18-bit LV-TTL-to-GTLP adjustable-edge-rate bus transceiver with source synchronous clock outputs | [implemented](ttl_74xx/spec/chips/ttl_74x1627.md) |
| Unknown | 74x1631 | quad bus driver with complementary outputs | [pending](ttl_74xx/spec/chips/ttl_74x1631.md) |
| Unknown | 74x1638 | octal bus transceiver, inverting (lower-power version of 74x638) | [implemented](ttl_74xx/spec/chips/ttl_74x1638.md) |
| Unknown | 74x1639 | octal bus transceiver, non-inverting (lower-power version of 74x639) | [implemented](ttl_74xx/spec/chips/ttl_74x1639.md) |
| Unknown | 74x1640 | octal bus transceiver, inverting (lower-power version of 74x640) | [implemented](ttl_74xx/spec/chips/ttl_74x1640.md) |
| Unknown | 74x1641 | octal bus transceiver, non-inverting (lower-power version of 74x641) | [implemented](ttl_74xx/spec/chips/ttl_74x1641.md) |
| Unknown | 74x1642 | octal bus transceiver, inverting (lower-power version of 74x642) | [implemented](ttl_74xx/spec/chips/ttl_74x1642.md) |
| Unknown | 74x1643 | octal bus transceiver, inverting and non-inverting (lower-power version of 74x643) | [implemented](ttl_74xx/spec/chips/ttl_74x1643.md) |
| Unknown | 74x1644 | octal bus transceiver, inverting and non-inverting (lower-power version of 74x644) | [implemented](ttl_74xx/spec/chips/ttl_74x1644.md) |
| Unknown | 74x1650 | dual 9-bit Futurebus universal storage transceiver with split TTL I/O | [pending](ttl_74xx/spec/chips/ttl_74x1650.md) |
| Unknown | 74x1651 | 9-bit and 8-bit Futurebus universal storage transceivers with delayed buffered clock with split TTL I/O | [pending](ttl_74xx/spec/chips/ttl_74x1651.md) |
| Unknown | 74x1653 | 9-bit and 8-bit Futurebus universal storage transceivers with delayed buffered clock with split 3.3V TTL I/O | [pending](ttl_74xx/spec/chips/ttl_74x1653.md) |
| Unknown | 74x1655 | dual 8-bit GTL universal storage transceivers with live insertion | [pending](ttl_74xx/spec/chips/ttl_74x1655.md) |
| Unknown | 74x1760 | 10-bit 4-way latched address multiplexer | [implemented](ttl_74xx/spec/chips/ttl_74x1760.md) |
| Unknown | 74x1761 | dRAM and interrupt vector controller | [pending](ttl_74xx/spec/chips/ttl_74x1761.md) |
| Unknown | 74x1762 | dRAM address controller | [implemented](ttl_74xx/spec/chips/ttl_74x1762.md) |
| Unknown | 74x1763 | single-port dRAM controller | [pending](ttl_74xx/spec/chips/ttl_74x1763.md) |
| Unknown | 74x1764 | dual-port dRAM controller | [pending](ttl_74xx/spec/chips/ttl_74x1764.md) |
| Unknown | 74x1765 | dual-port dRAM controller with address latch | [pending](ttl_74xx/spec/chips/ttl_74x1765.md) |
| Unknown | 74x1766 | burst mode dRAM controller | [pending](ttl_74xx/spec/chips/ttl_74x1766.md) |
| Unknown | 74x1779 | 8-bit bidirectional binary counter | [implemented](ttl_74xx/spec/chips/ttl_74x1779.md) |
| Unknown | 74x1801 | FM, MFM, and DM encoder / decoder, data rates up to 10 MHz | [pending](ttl_74xx/spec/chips/ttl_74x1801.md) |
| Unknown | 74x1802 | SerDes with ECC and CRC, data rates up to 10 MHz | [pending](ttl_74xx/spec/chips/ttl_74x1802.md) |
| Unknown | 74x1803 | quad clock driver | [implemented](ttl_74xx/spec/chips/ttl_74x1803.md) |
| Unknown | 74x1804 | hex 2-input NAND | [implemented](ttl_74xx/spec/chips/ttl_74x1804.md) |
| Unknown | 74x1805 | hex 2-input NOR | [implemented](ttl_74xx/spec/chips/ttl_74x1805.md) |
| Unknown | 74x1808 | hex 2-input AND | [implemented](ttl_74xx/spec/chips/ttl_74x1808.md) |
| Unknown | 74x1811 | FM, MFM, and DM encoder / decoder, data rates up to 20 MHz | [pending](ttl_74xx/spec/chips/ttl_74x1811.md) |
| Unknown | 74x1812 | SerDes with ECC and CRC, data rates up to 30 MHz | [pending](ttl_74xx/spec/chips/ttl_74x1812.md) |
| Unknown | 74x1821 | 10-bit bus interface flip-flops | [implemented](ttl_74xx/spec/chips/ttl_74x1821.md) |
| Unknown | 74x1823 | 9-bit bus interface flip-flops with clear | [implemented](ttl_74xx/spec/chips/ttl_74x1823.md) |
| Unknown | 74x1832 | hex 2-input OR | [implemented](ttl_74xx/spec/chips/ttl_74x1832.md) |
| Unknown | 74x1841 | 10-bit bus interface transparent latches | [implemented](ttl_74xx/spec/chips/ttl_74x1841.md) |
| Unknown | 74x1843 | 9-bit bus interface transparent latches with clear | [implemented](ttl_74xx/spec/chips/ttl_74x1843.md) |
| Unknown | 74x2000 | direction discriminator with microprocessor interface | [pending](ttl_74xx/spec/chips/ttl_74x2000.md) |
| Unknown | 74x2003 | 8-bit level translator | [implemented](ttl_74xx/spec/chips/ttl_74x2003.md) |
| Unknown | 74x2006 | 13-bit GTL to 3.3V TTL level translator | [implemented](ttl_74xx/spec/chips/ttl_74x2006.md) |
| Unknown | 74x2007 | 12-bit GTL to 3.3V TTL level translator | [implemented](ttl_74xx/spec/chips/ttl_74x2007.md) |
| Unknown | 74x2010 | 10-bit level translator | [implemented](ttl_74xx/spec/chips/ttl_74x2010.md) |
| Unknown | 74x2014 | 4-bit GTL to TTL transceiver | [implemented](ttl_74xx/spec/chips/ttl_74x2014.md) |
| Unknown | 74x2031 | 9-bit Futurebus address/data transceiver | [implemented](ttl_74xx/spec/chips/ttl_74x2031.md) |
| Unknown | 74x2032 | 9-bit Futurebus competition transceiver | [implemented](ttl_74xx/spec/chips/ttl_74x2032.md) |
| Unknown | 74x2034 | 8-bit GTLP adjustable-edge-rate registered transceiver with split LV-TTL I/O | [pending](ttl_74xx/spec/chips/ttl_74x2034.md) |
| Unknown | 74x2040 | 8-bit Futurebus transceiver with split TTL I/O | [implemented](ttl_74xx/spec/chips/ttl_74x2040.md) |
| Unknown | 74x2041 | 7-bit Futurebus transceiver with split TTL I/O | [implemented](ttl_74xx/spec/chips/ttl_74x2041.md) |
| Unknown | 74x2107 | 12-bit GTL to 3.3V TTL level translator | [implemented](ttl_74xx/spec/chips/ttl_74x2107.md) |
| Unknown | 74x2125 | quad bus buffer | [implemented](ttl_74xx/spec/chips/ttl_74x2125.md) |
| Unknown | 74x2140 | 8k x 18 cache data RAM | [implemented](ttl_74xx/spec/chips/ttl_74x2140.md) |
| Unknown | 74x2150 | 512 x 8 cache address comparator | [pending](ttl_74xx/spec/chips/ttl_74x2150.md) |
| Unknown | 74x2152 | 2k x 8 cache address comparator | [pending](ttl_74xx/spec/chips/ttl_74x2152.md) |
| Unknown | 74x2154 | 2k x 8 cache address comparator | [pending](ttl_74xx/spec/chips/ttl_74x2154.md) |
| Unknown | 74x2155 | 2k x 8 burst cache address comparator | [pending](ttl_74xx/spec/chips/ttl_74x2155.md) |
| Unknown | 74x2156 | 16k x 4 burst cache address comparator | [pending](ttl_74xx/spec/chips/ttl_74x2156.md) |
| Unknown | 74x2158 | 8k x 9 cache address comparator | [pending](ttl_74xx/spec/chips/ttl_74x2158.md) |
| Unknown | 74x2159 | 8k x 9 cache address comparator | [pending](ttl_74xx/spec/chips/ttl_74x2159.md) |
| Unknown | 74x2160 | 8k x 4 2-way cache address comparator | [pending](ttl_74xx/spec/chips/ttl_74x2160.md) |
| Unknown | 74x2161 | synchronous presettable 4-bit binary counter, asynchronous clear | [implemented](ttl_74xx/spec/chips/ttl_74x2161.md) |
| Unknown | 74x2164 | 16k x 5 cache address comparator | [pending](ttl_74xx/spec/chips/ttl_74x2164.md) |
| Unknown | 74x2166 | 16k x 5 cache address comparator with input latches | [pending](ttl_74xx/spec/chips/ttl_74x2166.md) |
| Unknown | 74x2191 | synchronous presettable 4-bit binary up/down counter, up/down direction pin | [implemented](ttl_74xx/spec/chips/ttl_74x2191.md) |
| Unknown | 74x2193 | synchronous presettable 4-bit binary counter, separate up/down clocks | [implemented](ttl_74xx/spec/chips/ttl_74x2193.md) |
| Unknown | 74x2226 | dual 64-bit FIFO memories (64x1) | [implemented](ttl_74xx/spec/chips/ttl_74x2226.md) |
| Unknown | 74x2227 | dual 64-bit FIFO memories (64x1) | [implemented](ttl_74xx/spec/chips/ttl_74x2227.md) |
| Unknown | 74x2228 | dual 256-bit FIFO memories (256x1) | [implemented](ttl_74xx/spec/chips/ttl_74x2228.md) |
| Unknown | 74x2229 | dual 256-bit FIFO memories (256x1) | [implemented](ttl_74xx/spec/chips/ttl_74x2229.md) |
| Unknown | 74x2232 | 512-bit FIFO memory (64x8) | [implemented](ttl_74xx/spec/chips/ttl_74x2232.md) |
| Unknown | 74x2233 | 576-bit FIFO memory (64x9) | [implemented](ttl_74xx/spec/chips/ttl_74x2233.md) |
| Unknown | 74x2235 | 18432-bit bidirectional FIFO memory (2x1024x9) | [implemented](ttl_74xx/spec/chips/ttl_74x2235.md) |
| Unknown | 74x2236 | 18432-bit bidirectional FIFO memory (2x1024x9) | [implemented](ttl_74xx/spec/chips/ttl_74x2236.md) |
| Unknown | 74x2238 | 576-bit bidirectional FIFO memory (2x32x9) | [implemented](ttl_74xx/spec/chips/ttl_74x2238.md) |
| Unknown | 74x2240 | dual 4-bit bidirectional buffer / line driver, inverting | [implemented](ttl_74xx/spec/chips/ttl_74x2240.md) |
| Unknown | 74x2241 | dual 4-bit bidirectional buffer / line driver, non-inverting | [implemented](ttl_74xx/spec/chips/ttl_74x2241.md) |
| Unknown | 74x2242 | 4-bit bus transceiver, inverting | [implemented](ttl_74xx/spec/chips/ttl_74x2242.md) |
| Unknown | 74x2243 | 4-bit bus transceiver, non-inverting | [implemented](ttl_74xx/spec/chips/ttl_74x2243.md) |
| Unknown | 74x2244 | dual 4-bit buffer / line driver, non-inverting | [implemented](ttl_74xx/spec/chips/ttl_74x2244.md) |
| Unknown | 74x2245 | octal bus transceiver | [implemented](ttl_74xx/spec/chips/ttl_74x2245.md) |
| Unknown | 74x2253 | dual 4-line to 1-line multiplexer | [implemented](ttl_74xx/spec/chips/ttl_74x2253.md) |
| Unknown | 74x2257 | quad 2-line to 1-line multiplexer | [implemented](ttl_74xx/spec/chips/ttl_74x2257.md) |
| Unknown | 74x2273 | octal D-type flip-flop, shared clock and clear | [implemented](ttl_74xx/spec/chips/ttl_74x2273.md) |
| Unknown | 74x2299 | 8-bit universal shift register | [implemented](ttl_74xx/spec/chips/ttl_74x2299.md) |
| Unknown | 74x2323 | dual line receiver | [implemented](ttl_74xx/spec/chips/ttl_74x2323.md) |
| Unknown | 74x2373 | 8-bit transparent latch | [implemented](ttl_74xx/spec/chips/ttl_74x2373.md) |
| Unknown | 74x2374 | octal D-type flip-flop, shared clock | [implemented](ttl_74xx/spec/chips/ttl_74x2374.md) |
| Unknown | 74x2377 | 8-bit register, clock enable | [implemented](ttl_74xx/spec/chips/ttl_74x2377.md) |
| Unknown | 74x2400 | dual 4-bit buffer, inverting | [implemented](ttl_74xx/spec/chips/ttl_74x2400.md) |
| Unknown | 74x2410 | 11-bit MOS memory driver, non-inverting | [implemented](ttl_74xx/spec/chips/ttl_74x2410.md) |
| Unknown | 74x2411 | 11-bit MOS memory driver, inverting | [implemented](ttl_74xx/spec/chips/ttl_74x2411.md) |
| Unknown | 74x2414 | dual 2-to-4 line decoder with supply voltage monitor | [implemented](ttl_74xx/spec/chips/ttl_74x2414.md) |
| Unknown | 74x2420 | 16-bit NuBus address/data transceiver and register | [pending](ttl_74xx/spec/chips/ttl_74x2420.md) |
| Unknown | 74x2423 | 16-bit latched multiplexer/demultiplexer NuBus transceiver, inverting | [pending](ttl_74xx/spec/chips/ttl_74x2423.md) |
| Unknown | 74x2424 | 16-bit latched multiplexer/demultiplexer NuBus transceiver, non-inverting | [pending](ttl_74xx/spec/chips/ttl_74x2424.md) |
| Unknown | 74x2425 | Macintosh Coprocessor Platform NuBus address/data registered transceiver | [pending](ttl_74xx/spec/chips/ttl_74x2425.md) |
| Unknown | 74x2440 | NuBus interface controller | [pending](ttl_74xx/spec/chips/ttl_74x2440.md) |
| Unknown | 74x2441 | NuBus interface controller | [pending](ttl_74xx/spec/chips/ttl_74x2441.md) |
| Unknown | 74x2442 | NuBus block slave address generator | [pending](ttl_74xx/spec/chips/ttl_74x2442.md) |
| Unknown | 74x2509 | 9-output clock driver with PLL | [excluded](ttl_74xx/spec/chips/ttl_74x2509.md) |
| Unknown | 74x2510 | 10-output clock driver with PLL | [excluded](ttl_74xx/spec/chips/ttl_74x2510.md) |
| Unknown | 74x2525 | 8-output clock driver | [implemented](ttl_74xx/spec/chips/ttl_74x2525.md) |
| Unknown | 74x2526 | 8-output clock driver with input multiplexer | [pending](ttl_74xx/spec/chips/ttl_74x2526.md) |
| Unknown | 74x2533 | 8-bit bus interface latch, inverting | [implemented](ttl_74xx/spec/chips/ttl_74x2533.md) |
| Unknown | 74x2534 | 8-bit bus interface register, inverting | [implemented](ttl_74xx/spec/chips/ttl_74x2534.md) |
| Unknown | 74x2540 | 8-bit buffer / line driver, inverting | [implemented](ttl_74xx/spec/chips/ttl_74x2540.md) |
| Unknown | 74x2541 | 8-bit buffer / line driver, non-inverting | [implemented](ttl_74xx/spec/chips/ttl_74x2541.md) |
| Unknown | 74x2543 | 8-bit latched transceiver, non-inverting | [implemented](ttl_74xx/spec/chips/ttl_74x2543.md) |
| Unknown | 74x2544 | 8-bit latched transceiver, inverting | [implemented](ttl_74xx/spec/chips/ttl_74x2544.md) |
| Unknown | 74x2573 | 8-bit transparent latch | [implemented](ttl_74xx/spec/chips/ttl_74x2573.md) |
| Unknown | 74x2574 | octal D-type flip-flop, shared clock | [implemented](ttl_74xx/spec/chips/ttl_74x2574.md) |
| Unknown | 74x2620 | octal bus transceiver / MOS driver, inverting | [implemented](ttl_74xx/spec/chips/ttl_74x2620.md) |
| Unknown | 74x2623 | octal bus transceiver / MOS driver, non-inverting | [implemented](ttl_74xx/spec/chips/ttl_74x2623.md) |
| Unknown | 74x2640 | octal bus transceiver / MOS driver, inverting | [implemented](ttl_74xx/spec/chips/ttl_74x2640.md) |
| Unknown | 74x2643 | octal bus transceiver, mix of inverting and non-inverting outputs | [implemented](ttl_74xx/spec/chips/ttl_74x2643.md) |
| Unknown | 74x2645 | octal bus transceiver / MOS driver, non-inverting | [implemented](ttl_74xx/spec/chips/ttl_74x2645.md) |
| Unknown | 74x2646 | octal registered transceiver, non-inverting | [implemented](ttl_74xx/spec/chips/ttl_74x2646.md) |
| Unknown | 74x2648 | octal registered transceiver, inverting | [implemented](ttl_74xx/spec/chips/ttl_74x2648.md) |
| Unknown | 74x2651 | octal registered transceiver, inverting | [implemented](ttl_74xx/spec/chips/ttl_74x2651.md) |
| Unknown | 74x2652 | octal registered transceiver, non-inverting | [implemented](ttl_74xx/spec/chips/ttl_74x2652.md) |
| Unknown | 74S2708 | 8192-bit PROM (1024x8) | [implemented](ttl_74xx/spec/chips/ttl_74s2708.md) |
| Unknown | 74x2725 | 4608-bit FIFO memory (512x9) | [implemented](ttl_74xx/spec/chips/ttl_74x2725.md) |
| Unknown | 74x2726 | 4608-bit bidirectional FIFO memory (512x9) | [implemented](ttl_74xx/spec/chips/ttl_74x2726.md) |
| Unknown | 74x2821 | 10-bit D-type flip-flop | [implemented](ttl_74xx/spec/chips/ttl_74x2821.md) |
| Unknown | 74x2823 | 9-bit D-type flip-flop with clear | [implemented](ttl_74xx/spec/chips/ttl_74x2823.md) |
| Unknown | 74x2825 | 8-bit D-type flip-flop with clear and clock enable | [implemented](ttl_74xx/spec/chips/ttl_74x2825.md) |
| Unknown | 74x2827 | 10-bit buffer, non-inverting | [implemented](ttl_74xx/spec/chips/ttl_74x2827.md) |
| Unknown | 74x2828 | 10-bit buffer, inverting | [implemented](ttl_74xx/spec/chips/ttl_74x2828.md) |
| Unknown | 74x2833 | 8-bit bus transceiver with parity error flip-flop | [implemented](ttl_74xx/spec/chips/ttl_74x2833.md) |
| Unknown | 74x2841 | 10-bit transparent latch | [implemented](ttl_74xx/spec/chips/ttl_74x2841.md) |
| Unknown | 74x2843 | 9-bit transparent latch with asynchronous reset | [implemented](ttl_74xx/spec/chips/ttl_74x2843.md) |
| Unknown | 74x2845 | 8-bit transparent latch with asynchronous reset and multiple output enable | [implemented](ttl_74xx/spec/chips/ttl_74x2845.md) |
| Unknown | 74x2853 | 8-bit bus transceiver with parity error latch | [implemented](ttl_74xx/spec/chips/ttl_74x2853.md) |
| Unknown | 74x2861 | 10-bit non-inverting bus transceiver | [implemented](ttl_74xx/spec/chips/ttl_74x2861.md) |
| Unknown | 74x2862 | 10-bit inverting bus transceiver | [implemented](ttl_74xx/spec/chips/ttl_74x2862.md) |
| Unknown | 74x2863 | 9-bit non-inverting bus transceiver with dual output enable | [implemented](ttl_74xx/spec/chips/ttl_74x2863.md) |
| Unknown | 74x2864 | 9-bit inverting bus transceiver with dual output enable | [implemented](ttl_74xx/spec/chips/ttl_74x2864.md) |
| Unknown | 74x2952 | octal bus transceiver and register, non-inverting | [implemented](ttl_74xx/spec/chips/ttl_74x2952.md) |
| Unknown | 74x2953 | octal bus transceiver and register, inverting | [implemented](ttl_74xx/spec/chips/ttl_74x2953.md) |
| Unknown | 74x2960 | error detection and correction (EDAC), equivalent to Am2960 | [pending](ttl_74xx/spec/chips/ttl_74x2960.md) |
| Unknown | 74x2961 | 4-bit EDAC bus buffer, inverting, equivalent to Am2961 | [implemented](ttl_74xx/spec/chips/ttl_74x2961.md) |
| Unknown | 74x2962 | 4-bit EDAC bus buffer, non-inverting, equivalent to Am2962 | [implemented](ttl_74xx/spec/chips/ttl_74x2962.md) |
| Unknown | 74x2967 | controller/driver for 16k/64k/256k dRAM | [implemented](ttl_74xx/spec/chips/ttl_74x2967.md) |
| Unknown | 74x2968 | controller/driver for 16k/64k/256k dRAM | [implemented](ttl_74xx/spec/chips/ttl_74x2968.md) |
| Unknown | 74x2969 | memory timing controller for use with EDAC | [pending](ttl_74xx/spec/chips/ttl_74x2969.md) |
| Unknown | 74x2970 | memory timing controller for use without EDAC | [pending](ttl_74xx/spec/chips/ttl_74x2970.md) |
| Unknown | 74x3004 | selectable GTL voltage reference | [excluded](ttl_74xx/spec/chips/ttl_74x3004.md) |
| Unknown | 74x3037 | quad 2-input NAND gate | [implemented](ttl_74xx/spec/chips/ttl_74x3037.md) |
| Unknown | 74x3038 | quad 2-input NAND gate | [implemented](ttl_74xx/spec/chips/ttl_74x3038.md) |
| Unknown | 74x3040 | dual 4-input NAND gate | [implemented](ttl_74xx/spec/chips/ttl_74x3040.md) |
| Unknown | 74x3125 | quad FET bus switch, output enable active low | [implemented](ttl_74xx/spec/chips/ttl_74x3125.md) |
| Unknown | 74x3126 | quad FET bus switch, output enable active high | [implemented](ttl_74xx/spec/chips/ttl_74x3126.md) |
| Unknown | 74x3251 | 8-line to 1-line FET multiplexer / demultiplexer | [implemented](ttl_74xx/spec/chips/ttl_74x3251.md) |
| Unknown | 74x3253 | dual 4-line to 1-line FET multiplexer / demultiplexer | [implemented](ttl_74xx/spec/chips/ttl_74x3253.md) |
| Unknown | 74x3257 | quad 2-line to 1-line FET multiplexer / demultiplexer | [implemented](ttl_74xx/spec/chips/ttl_74x3257.md) |
| Unknown | 74x3283 | 32-bit latchable transceiver with parity checker / generator | [implemented](ttl_74xx/spec/chips/ttl_74x3283.md) |
| Unknown | 74x3284 | 18-bit synchronous datapath multiplexer | [implemented](ttl_74xx/spec/chips/ttl_74x3284.md) |
| Unknown | 74x3305 | dual FET bus switch with extended voltage range | [implemented](ttl_74xx/spec/chips/ttl_74x3305.md) |
| Unknown | 74x3306 | dual FET bus switch | [implemented](ttl_74xx/spec/chips/ttl_74x3306.md) |
| Unknown | 74x3345 | octal FET bus switch, dual output enable | [implemented](ttl_74xx/spec/chips/ttl_74x3345.md) |
| Unknown | 74x3374 | 8-bit metastable-resistant D-type flip-flop | [implemented](ttl_74xx/spec/chips/ttl_74x3374.md) |
| Unknown | 74x3383 | 5-bit 4-port FET bus exchange switch | [implemented](ttl_74xx/spec/chips/ttl_74x3383.md) |
| Unknown | 74x3384 | dual 5-bit FET bus switch | [implemented](ttl_74xx/spec/chips/ttl_74x3384.md) |
| Unknown | 74x3386 | 5-bit 4-port FET bus exchange switch with extended voltage range | [implemented](ttl_74xx/spec/chips/ttl_74x3386.md) |
| Unknown | 74x3390 | octal 2-line to 1-line FET multiplexer / bus switch | [implemented](ttl_74xx/spec/chips/ttl_74x3390.md) |
| Unknown | 74x3573 | octal transparent latch | [implemented](ttl_74xx/spec/chips/ttl_74x3573.md) |
| Unknown | 74x3574 | octal D-type flip flop | [implemented](ttl_74xx/spec/chips/ttl_74x3574.md) |
| Unknown | 74x3584 | dual 5-bit FET bus switch | [implemented](ttl_74xx/spec/chips/ttl_74x3584.md) |
| Unknown | 74x3611 | 2304-bit FIFO memory (64x36) | [implemented](ttl_74xx/spec/chips/ttl_74x3611.md) |
| Unknown | 74x3612 | 4608-bit bidirectional FIFO memory (2x64x36) | [implemented](ttl_74xx/spec/chips/ttl_74x3612.md) |
| Unknown | 74x3613 | 2304-bit FIFO memory (64x36) | [implemented](ttl_74xx/spec/chips/ttl_74x3613.md) |
| Unknown | 74x3614 | 4608-bit bidirectional FIFO memory (2x64x36) | [implemented](ttl_74xx/spec/chips/ttl_74x3614.md) |
| Unknown | 74x3622 | 18432-bit bidirectional FIFO memory (2x256x36) | [implemented](ttl_74xx/spec/chips/ttl_74x3622.md) |
| Unknown | 74x3631 | 18432-bit FIFO memory (512x36) | [implemented](ttl_74xx/spec/chips/ttl_74x3631.md) |
| Unknown | 74x3632 | 36864-bit bidirectional FIFO memory (2x512x36) | [implemented](ttl_74xx/spec/chips/ttl_74x3632.md) |
| Unknown | 74x3638 | 32768-bit bidirectional FIFO memory (2x512x32) | [implemented](ttl_74xx/spec/chips/ttl_74x3638.md) |
| Unknown | 74x3641 | 36864-bit FIFO memory (1024x36) | [implemented](ttl_74xx/spec/chips/ttl_74x3641.md) |
| Unknown | 74x3642 | 73728-bit bidirectional FIFO memory (2x1024x36) | [implemented](ttl_74xx/spec/chips/ttl_74x3642.md) |
| Unknown | 74x3651 | 73728-bit FIFO memory (2048x36) | [implemented](ttl_74xx/spec/chips/ttl_74x3651.md) |
| Unknown | 74x3708 | 8192-bit PROM (1024x8) | [implemented](ttl_74xx/spec/chips/ttl_74x3708.md) |
| Unknown | 74x3807 | 1-to-10 clock driver | [implemented](ttl_74xx/spec/chips/ttl_74x3807.md) |
| Unknown | 74x3827 | 10-bit buffer | [implemented](ttl_74xx/spec/chips/ttl_74x3827.md) |
| Unknown | 74x3861 | 10-bit FET bus switch | [implemented](ttl_74xx/spec/chips/ttl_74x3861.md) |
| Unknown | 74x3862 | 10-bit FET bus switch with dual output enable | [implemented](ttl_74xx/spec/chips/ttl_74x3862.md) |
| Unknown | 74x3893 | quad Futurebus backplane transceiver | [implemented](ttl_74xx/spec/chips/ttl_74x3893.md) |
| Unknown | 74x3907 | Pentium clock synthesizer | [pending](ttl_74xx/spec/chips/ttl_74x3907.md) |
| Unknown | 74x3932 | PLL-based clock driver | [excluded](ttl_74xx/spec/chips/ttl_74x3932.md) |
| Unknown | 74x4002 | dual 4-input NOR gate | [implemented](ttl_74xx/spec/chips/ttl_74x4002.md) |
| Unknown | 74x4015 | dual 4-bit shift registers | [implemented](ttl_74xx/spec/chips/ttl_74x4015.md) |
| Unknown | 74x4016 | quad bilateral switch | [excluded](ttl_74xx/spec/chips/ttl_74x4016.md) |
| Unknown | 74x4017 | 5-stage ÷10 Johnson counter | [implemented](ttl_74xx/spec/chips/ttl_74x4017.md) |
| Unknown | 74x4020 | 14-stage binary counter | [implemented](ttl_74xx/spec/chips/ttl_74x4020.md) |
| Unknown | 74x4022 | 4-stage ÷8 Johnson counter | [implemented](ttl_74xx/spec/chips/ttl_74x4022.md) |
| Unknown | 74x4024 | 7-stage ripple carry binary counter | [implemented](ttl_74xx/spec/chips/ttl_74x4024.md) |
| Unknown | 74x4028 | BCD to decimal decoder | [implemented](ttl_74xx/spec/chips/ttl_74x4028.md) |
| Unknown | 74x4040 | 12-stage binary ripple counter | [implemented](ttl_74xx/spec/chips/ttl_74x4040.md) |
| Unknown | 74x4046 | phase-locked loop and voltage-controlled oscillator | [excluded](ttl_74xx/spec/chips/ttl_74x4046.md) |
| Unknown | 74x4049 | hex inverting buffer | [implemented](ttl_74xx/spec/chips/ttl_74x4049.md) |
| Unknown | 74x4050 | hex buffer/converter (non-inverting) | [implemented](ttl_74xx/spec/chips/ttl_74x4050.md) |
| Unknown | 74x4051 | high-speed 8-channel analog multiplexer/demultiplexer | [excluded](ttl_74xx/spec/chips/ttl_74x4051.md) |
| Unknown | 74x4052 | dual 4-channel analog multiplexer/demultiplexers | [excluded](ttl_74xx/spec/chips/ttl_74x4052.md) |
| Unknown | 74x4053 | triple 2-channel analog multiplexer/demultiplexers | [excluded](ttl_74xx/spec/chips/ttl_74x4053.md) |
| Unknown | 74x4059 | programmable divide-by-N counter | [implemented](ttl_74xx/spec/chips/ttl_74x4059.md) |
| Unknown | 74x4060 | 14-stage binary ripple counter with oscillator | [implemented](ttl_74xx/spec/chips/ttl_74x4060.md) |
| Unknown | 74x4061 | 14-stage asynchronous binary counter with oscillator | [pending](ttl_74xx/spec/chips/ttl_74x4061.md) |
| Unknown | 74x4066 | quad single-pole single-throw analog switch | [excluded](ttl_74xx/spec/chips/ttl_74x4066.md) |
| Unknown | 74x4067 | 16-channel analog multiplexer/demultiplexer | [excluded](ttl_74xx/spec/chips/ttl_74x4067.md) |
| Unknown | 74x4072 | dual 4-input OR gate | [implemented](ttl_74xx/spec/chips/ttl_74x4072.md) |
| Unknown | 74x4075 | triple 3-input OR gate | [implemented](ttl_74xx/spec/chips/ttl_74x4075.md) |
| Unknown | 74x4078 | single 8-input OR/NOR gate | [implemented](ttl_74xx/spec/chips/ttl_74x4078.md) |
| Unknown | 74x4094 | 8-bit three-state shift register/latch | [implemented](ttl_74xx/spec/chips/ttl_74x4094.md) |
| Unknown | 74x4102 | 2-digit BCD presettable synchronous down counter | [implemented](ttl_74xx/spec/chips/ttl_74x4102.md) |
| Unknown | 74x4103 | 8-bit binary presettable synchronous down counter | [implemented](ttl_74xx/spec/chips/ttl_74x4103.md) |
| Unknown | 74x4245 | 8-bit 3V/5V translating transceiver | [implemented](ttl_74xx/spec/chips/ttl_74x4245.md) |
| Unknown | 74x4301 | 8-bit latch, inverting | [implemented](ttl_74xx/spec/chips/ttl_74x4301.md) |
| Unknown | 74x4302 | 8-bit latch, non-inverting | [implemented](ttl_74xx/spec/chips/ttl_74x4302.md) |
| Unknown | 74x4303 | 8-bit D-type flip-flop, inverting outputs | [implemented](ttl_74xx/spec/chips/ttl_74x4303.md) |
| Unknown | 74x4304 | 8-bit D-type flip-flop, non-inverting outputs | [implemented](ttl_74xx/spec/chips/ttl_74x4304.md) |
| Unknown | 74x4305 | dual 4-bit buffer, inverting | [implemented](ttl_74xx/spec/chips/ttl_74x4305.md) |
| Unknown | 74x4306 | dual 4-bit buffer, non-inverting | [implemented](ttl_74xx/spec/chips/ttl_74x4306.md) |
| Unknown | 74x4316 | quad analog switch | [excluded](ttl_74xx/spec/chips/ttl_74x4316.md) |
| Unknown | 74x4351 | 8-channel analog multiplexer/demultiplexer with latch | [excluded](ttl_74xx/spec/chips/ttl_74x4351.md) |
| Unknown | 74x4352 | dual 4-channel analog multiplexer/demultiplexer with latch | [excluded](ttl_74xx/spec/chips/ttl_74x4352.md) |
| Unknown | 74x4353 | triple 2-channel analog multiplexer/demultiplexer with latch | [excluded](ttl_74xx/spec/chips/ttl_74x4353.md) |
| Unknown | 74x4374 | 8-bit dual-rank synchronizer | [implemented](ttl_74xx/spec/chips/ttl_74x4374.md) |
| Unknown | 74x4503 | controller for 64k/256k/1M dynamic RAM | [pending](ttl_74xx/spec/chips/ttl_74x4503.md) |
| Unknown | 74x4510 | BCD decade up/down counter | [implemented](ttl_74xx/spec/chips/ttl_74x4510.md) |
| Unknown | 74x4511 | BCD to 7-segment decoder | [implemented](ttl_74xx/spec/chips/ttl_74x4511.md) |
| Unknown | 74x4514 | 4-to-16 line decoder/demultiplexer, input latches | [implemented](ttl_74xx/spec/chips/ttl_74x4514.md) |
| Unknown | 74x4515 | 4-to-16 line decoder/demultiplexer with input latches; inverting | [implemented](ttl_74xx/spec/chips/ttl_74x4515.md) |
| Unknown | 74x4516 | 4-bit binary up/down counter | [implemented](ttl_74xx/spec/chips/ttl_74x4516.md) |
| Unknown | 74x4518 | dual 4-bit synchronous decade counter | [implemented](ttl_74xx/spec/chips/ttl_74x4518.md) |
| Unknown | 74x4520 | dual 4-bit synchronous binary counter | [implemented](ttl_74xx/spec/chips/ttl_74x4520.md) |
| Unknown | 74x4538 | dual retriggerable precision monostable multivibrator | [excluded](ttl_74xx/spec/chips/ttl_74x4538.md) |
| Unknown | 74x4543 | BCD to 7-segment latch/decoder/driver for LCDs | [implemented](ttl_74xx/spec/chips/ttl_74x4543.md) |
| Unknown | 74x4560 | 4-bit BCD adder | [implemented](ttl_74xx/spec/chips/ttl_74x4560.md) |
| Unknown | 74x4724 | 8-bit addressable latch | [implemented](ttl_74xx/spec/chips/ttl_74x4724.md) |
| Unknown | 74x4764 | programmable dRAM controller | [pending](ttl_74xx/spec/chips/ttl_74x4764.md) |
| Unknown | 74x4799 | Timer for NiCd and NiMH chargers | [pending](ttl_74xx/spec/chips/ttl_74x4799.md) |
| Unknown | 74x4851 | 8-channel analog multiplexer/demultiplexer | [excluded](ttl_74xx/spec/chips/ttl_74x4851.md) |
| Unknown | 74x4852 | dual 4-channel analog multiplexer/demultiplexer | [excluded](ttl_74xx/spec/chips/ttl_74x4852.md) |
| Unknown | 74x5074 | dual positive edge-triggered D-type flip-flop (metastable immune) | [implemented](ttl_74xx/spec/chips/ttl_74x5074.md) |
| Unknown | 74x5245 | octal bidirectional transceiver | [implemented](ttl_74xx/spec/chips/ttl_74x5245.md) |
| Unknown | 74x5300 | fiber optic LED driver | [excluded](ttl_74xx/spec/chips/ttl_74x5300.md) |
| Unknown | 74x5302 | dual fiber optic LED / clock driver | [excluded](ttl_74xx/spec/chips/ttl_74x5302.md) |
| Unknown | 74x5400 | 11-bit line/memory driver, non-inverting | [implemented](ttl_74xx/spec/chips/ttl_74x5400.md) |
| Unknown | 74x5401 | 11-bit line/memory driver, inverting | [implemented](ttl_74xx/spec/chips/ttl_74x5401.md) |
| Unknown | 74x5402 | 12-bit line/memory driver, non-inverting | [implemented](ttl_74xx/spec/chips/ttl_74x5402.md) |
| Unknown | 74x5403 | 12-bit line/memory driver, inverting | [implemented](ttl_74xx/spec/chips/ttl_74x5403.md) |
| Unknown | 74x5555 | programmable delay timer with oscillator | [pending](ttl_74xx/spec/chips/ttl_74x5555.md) |
| Unknown | 74x5620 | octal bidirectional transceiver | [implemented](ttl_74xx/spec/chips/ttl_74x5620.md) |
| Unknown | 74x6000 | logic-to-logic optocoupler, non-inverting | [implemented](ttl_74xx/spec/chips/ttl_74x6000.md) |
| Unknown | 74x6001 | logic-to-logic optocoupler, inverting | [implemented](ttl_74xx/spec/chips/ttl_74x6001.md) |
| Unknown | 74x6010 | logic-to-logic optocoupler, non-inverting | [implemented](ttl_74xx/spec/chips/ttl_74x6010.md) |
| Unknown | 74x6011 | logic-to-logic optocoupler, inverting | [implemented](ttl_74xx/spec/chips/ttl_74x6011.md) |
| Unknown | 74x6300 | programmable dynamic memory refresh timer | [pending](ttl_74xx/spec/chips/ttl_74x6300.md) |
| Unknown | 74x6301 | dynamic memory refresh controller, transparent and burst modes, for 16K, 64K, 256K, and 1M dRAM | [pending](ttl_74xx/spec/chips/ttl_74x6301.md) |
| Unknown | 74x6302 | dynamic memory refresh controller, transparent and burst modes, for 16K, 64K, 256K, and 1M dRAM | [pending](ttl_74xx/spec/chips/ttl_74x6302.md) |
| Unknown | 74x6310 | static column and page mode access detector for dRAM | [pending](ttl_74xx/spec/chips/ttl_74x6310.md) |
| Unknown | 74x6311 | static column and page mode access detector for dRAM | [pending](ttl_74xx/spec/chips/ttl_74x6311.md) |
| Unknown | 74x6323 | programmable ripple counter with oscillator | [pending](ttl_74xx/spec/chips/ttl_74x6323.md) |
| Unknown | 74x6364 | 64-bit flow-through error detection and correction circuit | [pending](ttl_74xx/spec/chips/ttl_74x6364.md) |
| Unknown | 74x6800 | 10-bit FET bus switch with precharge | [implemented](ttl_74xx/spec/chips/ttl_74x6800.md) |
| Unknown | 74x6845 | 8-bit FET bus switch with precharge and extended voltage range | [implemented](ttl_74xx/spec/chips/ttl_74x6845.md) |
| Unknown | 74x7001 | quad 2-input AND gate | [implemented](ttl_74xx/spec/chips/ttl_74x7001.md) |
| Unknown | 74x7002 | quad 2-input NOR gate | [implemented](ttl_74xx/spec/chips/ttl_74x7002.md) |
| Unknown | 74x7003 | quad 2-input NAND gate | [implemented](ttl_74xx/spec/chips/ttl_74x7003.md) |
| Unknown | 74x7006 | two inverters, one 3-input NAND, one 4-input NAND, one 3-input NOR, one 4-input NOR | [implemented](ttl_74xx/spec/chips/ttl_74x7006.md) |
| Unknown | 74x7007 | hex buffer gate | [implemented](ttl_74xx/spec/chips/ttl_74x7007.md) |
| Unknown | 74x7008 | two inverters, three 2-input NAND, three 2-input NOR | [implemented](ttl_74xx/spec/chips/ttl_74x7008.md) |
| Unknown | 74x7014 | hex buffer gate | [implemented](ttl_74xx/spec/chips/ttl_74x7014.md) |
| Unknown | 74x7022 | 4-stage ÷8 Johnson counter with power-up clear | [implemented](ttl_74xx/spec/chips/ttl_74x7022.md) |
| Unknown | 74x7030 | 576-bit FIFO memory (64x9) | [implemented](ttl_74xx/spec/chips/ttl_74x7030.md) |
| Unknown | 74x7032 | quad 2-input OR gates | [implemented](ttl_74xx/spec/chips/ttl_74x7032.md) |
| Unknown | 74x7038 | 9-bit bus transceiver with latch | [implemented](ttl_74xx/spec/chips/ttl_74x7038.md) |
| Unknown | 74x7046 | phase-locked loop with voltage-controlled oscillator and lock detector | [excluded](ttl_74xx/spec/chips/ttl_74x7046.md) |
| Unknown | 74x7060 | 14-stage binary counter with oscillator | [pending](ttl_74xx/spec/chips/ttl_74x7060.md) |
| Unknown | 74x7074 | two inverters, one 2-input NAND, one 2-input NOR, two D-type flip-flops | [implemented](ttl_74xx/spec/chips/ttl_74x7074.md) |
| Unknown | 74x7075 | two inverters, two 2-input NAND, two D-type flip-flops | [implemented](ttl_74xx/spec/chips/ttl_74x7075.md) |
| Unknown | 74x7076 | two inverters, two 2-input NOR, two D-type flip-flops | [implemented](ttl_74xx/spec/chips/ttl_74x7076.md) |
| Unknown | 74x7080 | 16-bit parity generator / checker | [implemented](ttl_74xx/spec/chips/ttl_74x7080.md) |
| Unknown | 74x7132 | quad adjustable comparator with output latches | [excluded](ttl_74xx/spec/chips/ttl_74x7132.md) |
| Unknown | 74x7200 | 2304-bit FIFO memory (256x9) | [implemented](ttl_74xx/spec/chips/ttl_74x7200.md) |
| Unknown | 74x7201 | 4608-bit FIFO memory (512x9) | [implemented](ttl_74xx/spec/chips/ttl_74x7201.md) |
| Unknown | 74x7202 | 9216-bit FIFO memory (1024x9) | [implemented](ttl_74xx/spec/chips/ttl_74x7202.md) |
| Unknown | 74x7203 | 18432-bit FIFO memory (2048x9) | [implemented](ttl_74xx/spec/chips/ttl_74x7203.md) |
| Unknown | 74x7205 | 73728-bit FIFO memory (8192x9) | [implemented](ttl_74xx/spec/chips/ttl_74x7205.md) |
| Unknown | 74x7206 | 147456-bit FIFO memory (16384x9) | [implemented](ttl_74xx/spec/chips/ttl_74x7206.md) |
| Unknown | 74x7240 | octal bus buffer, inverting | [implemented](ttl_74xx/spec/chips/ttl_74x7240.md) |
| Unknown | 74x7241 | octal bus buffer, non-inverting | [implemented](ttl_74xx/spec/chips/ttl_74x7241.md) |
| Unknown | 74x7244 | octal bus buffer, non-inverting | [implemented](ttl_74xx/spec/chips/ttl_74x7244.md) |
| Unknown | 74x7245 | octal bus transceiver, non-inverting | [implemented](ttl_74xx/spec/chips/ttl_74x7245.md) |
| Unknown | 74x7266 | quad 2-input XNOR gate | [implemented](ttl_74xx/spec/chips/ttl_74x7266.md) |
| Unknown | 74x7273 | octal positive edge-triggered D-type flip-flop with reset | [implemented](ttl_74xx/spec/chips/ttl_74x7273.md) |
| Unknown | 74x7292 | programmable divider/timer | [implemented](ttl_74xx/spec/chips/ttl_74x7292.md) |
| Unknown | 74x7294 | programmable divider/timer | [implemented](ttl_74xx/spec/chips/ttl_74x7294.md) |
| Unknown | 74x7340 | 8-bit bus driver with bidirectional registers | [implemented](ttl_74xx/spec/chips/ttl_74x7340.md) |
| Unknown | 74x7403 | 256-bit FIFO memory (64x4) | [implemented](ttl_74xx/spec/chips/ttl_74x7403.md) |
| Unknown | 74x7404 | 320-bit FIFO memory (64x5) | [implemented](ttl_74xx/spec/chips/ttl_74x7404.md) |
| Unknown | 74x7540 | octal buffer/line driver, inverting | [implemented](ttl_74xx/spec/chips/ttl_74x7540.md) |
| Unknown | 74x7541 | octal buffer/line driver, non-inverting | [implemented](ttl_74xx/spec/chips/ttl_74x7541.md) |
| Unknown | 74x7597 | 8-bit shift register with input latches | [implemented](ttl_74xx/spec/chips/ttl_74x7597.md) |
| Unknown | 74x7623 | octal bus transceiver, non-inverting | [implemented](ttl_74xx/spec/chips/ttl_74x7623.md) |
| Unknown | 74x7640 | octal bus transceiver, inverting | [implemented](ttl_74xx/spec/chips/ttl_74x7640.md) |
| Unknown | 74x7643 | octal bus transceiver, non-inverting/inverting | [implemented](ttl_74xx/spec/chips/ttl_74x7643.md) |
| Unknown | 74x7645 | octal bus transceiver, non-inverting | [implemented](ttl_74xx/spec/chips/ttl_74x7645.md) |
| Unknown | 74x7731 | quad 64-bit static shift register | [implemented](ttl_74xx/spec/chips/ttl_74x7731.md) |
| Unknown | 74x7793 | 8-bit noninverting transparent latch with readback | [implemented](ttl_74xx/spec/chips/ttl_74x7793.md) |
| Unknown | 74x7801 | 18432-bit FIFO memory (1024x18), clocked | [implemented](ttl_74xx/spec/chips/ttl_74x7801.md) |
| Unknown | 74x7802 | 18432-bit FIFO memory (1024x18) | [implemented](ttl_74xx/spec/chips/ttl_74x7802.md) |
| Unknown | 74x7803 | 9216-bit FIFO memory (512x18), clocked | [implemented](ttl_74xx/spec/chips/ttl_74x7803.md) |
| Unknown | 74x7804 | 9216-bit FIFO memory (512x18) | [implemented](ttl_74xx/spec/chips/ttl_74x7804.md) |
| Unknown | 74x7805 | 4608-bit FIFO memory (256x18), clocked | [implemented](ttl_74xx/spec/chips/ttl_74x7805.md) |
| Unknown | 74x7806 | 4608-bit FIFO memory (256x18) | [implemented](ttl_74xx/spec/chips/ttl_74x7806.md) |
| Unknown | 74x7807 | 18432-bit FIFO memory (2048x9), clocked | [implemented](ttl_74xx/spec/chips/ttl_74x7807.md) |
| Unknown | 74x7808 | 18432-bit FIFO memory (2048x9) | [implemented](ttl_74xx/spec/chips/ttl_74x7808.md) |
| Unknown | 74x7811 | 18432-bit FIFO memory (1024x18), clocked | [implemented](ttl_74xx/spec/chips/ttl_74x7811.md) |
| Unknown | 74x7813 | 1152-bit FIFO memory (64x18), clocked | [implemented](ttl_74xx/spec/chips/ttl_74x7813.md) |
| Unknown | 74x7814 | 1152-bit FIFO memory (64x18) | [implemented](ttl_74xx/spec/chips/ttl_74x7814.md) |
| Unknown | 74x7815 | 4608-bit bidirectional FIFO memory(2x64x36) | [implemented](ttl_74xx/spec/chips/ttl_74x7815.md) |
| Unknown | 74x7816 | 4608-bit bidirectional FIFO memory(2x64x36) | [implemented](ttl_74xx/spec/chips/ttl_74x7816.md) |
| Unknown | 74x7817 | 2304-bit FIFO memory(64x36) | [implemented](ttl_74xx/spec/chips/ttl_74x7817.md) |
| Unknown | 74x7818 | 2304-bit FIFO memory(64x36) | [implemented](ttl_74xx/spec/chips/ttl_74x7818.md) |
| Unknown | 74x7819 | 18432-bit bidirectional FIFO memory (2x512x18), clocked | [implemented](ttl_74xx/spec/chips/ttl_74x7819.md) |
| Unknown | 74x7820 | 18432-bit bidirectional FIFO memory (2x512x18) | [implemented](ttl_74xx/spec/chips/ttl_74x7820.md) |
| Unknown | 74x7821 | 32768-bit bidirectional FIFO memory (2x512x32) | [implemented](ttl_74xx/spec/chips/ttl_74x7821.md) |
| Unknown | 74x7822 | 32768-bit bidirectional FIFO memory (2x512x32), clocked | [implemented](ttl_74xx/spec/chips/ttl_74x7822.md) |
| Unknown | 74x7823 | 36864-bit FIFO memory (1024x36), clocked | [implemented](ttl_74xx/spec/chips/ttl_74x7823.md) |
| Unknown | 74x7881 | 18432-bit FIFO memory (1024x18), clocked | [implemented](ttl_74xx/spec/chips/ttl_74x7881.md) |
| Unknown | 74x7882 | 36864-bit FIFO memory (2048x18), clocked | [implemented](ttl_74xx/spec/chips/ttl_74x7882.md) |
| Unknown | 74x7884 | 73728-bit FIFO memory (4096x18), clocked | [implemented](ttl_74xx/spec/chips/ttl_74x7884.md) |
| Unknown | 74x8003 | dual 2-input NAND gate | [implemented](ttl_74xx/spec/chips/ttl_74x8003.md) |
| Unknown | 74x8151 | 10-bit inverting/non-inverting buffer | [implemented](ttl_74xx/spec/chips/ttl_74x8151.md) |
| Unknown | 74x8153 | 8-bit serial-to-parallel interface | [implemented](ttl_74xx/spec/chips/ttl_74x8153.md) |
| Unknown | 74x8154 | dual 16-bit counters with output registers | [implemented](ttl_74xx/spec/chips/ttl_74x8154.md) |
| Unknown | 74x8161 | 8-bit synchronous binary counter | [implemented](ttl_74xx/spec/chips/ttl_74x8161.md) |
| Unknown | 74x8240 | octal inverting buffer with JTAG port | [pending](ttl_74xx/spec/chips/ttl_74x8240.md) |
| Unknown | 74x8244 | octal non-inverting buffer with JTAG port | [pending](ttl_74xx/spec/chips/ttl_74x8244.md) |
| Unknown | 74x8245 | octal bus transceiver with JTAG port | [pending](ttl_74xx/spec/chips/ttl_74x8245.md) |
| Unknown | 74x8373 | octal D-type latch with JTAG port | [pending](ttl_74xx/spec/chips/ttl_74x8373.md) |
| Unknown | 74x8374 | octal D-type edge-triggered flip-flop with JTAG port | [pending](ttl_74xx/spec/chips/ttl_74x8374.md) |
| Unknown | 74x8400 | expandable error checker / corrector | [pending](ttl_74xx/spec/chips/ttl_74x8400.md) |
| Unknown | 74x8541 | 8-bit buffer, selectable inverting/non-inverting | [implemented](ttl_74xx/spec/chips/ttl_74x8541.md) |
| Unknown | 74x8543 | octal registered bus transceiver with JTAG port | [pending](ttl_74xx/spec/chips/ttl_74x8543.md) |
| Unknown | 74x8646 | octal bus transceiver and register with JTAG port | [pending](ttl_74xx/spec/chips/ttl_74x8646.md) |
| Unknown | 74x8652 | octal bus transceiver and register with JTAG port | [pending](ttl_74xx/spec/chips/ttl_74x8652.md) |
| Unknown | 74x8818 | 16-bit microprogram sequencer, cascadable | [pending](ttl_74xx/spec/chips/ttl_74x8818.md) |
| Unknown | 74x8832 | 32-bit registered ALU | [pending](ttl_74xx/spec/chips/ttl_74x8832.md) |
| Unknown | 74x8834 | 40-bit register file | [pending](ttl_74xx/spec/chips/ttl_74x8834.md) |
| Unknown | 74x8835 | 16-bit microprogram sequencer, cascadable | [pending](ttl_74xx/spec/chips/ttl_74x8835.md) |
| Unknown | 74x8836 | 32x32-bit multiplier/accumulator | [pending](ttl_74xx/spec/chips/ttl_74x8836.md) |
| Unknown | 74x8837 | 64-bit floating point unit | [pending](ttl_74xx/spec/chips/ttl_74x8837.md) |
| Unknown | 74x8838 | 64-bit barrel shifter | [implemented](ttl_74xx/spec/chips/ttl_74x8838.md) |
| Unknown | 74x8839 | 32-bit shuffle/exchange network | [pending](ttl_74xx/spec/chips/ttl_74x8839.md) |
| Unknown | 74x8840 | digital crossbar switch | [pending](ttl_74xx/spec/chips/ttl_74x8840.md) |
| Unknown | 74x8841 | digital crossbar switch | [pending](ttl_74xx/spec/chips/ttl_74x8841.md) |
| Unknown | 74x8847 | 64-bit floating point and integer unit | [pending](ttl_74xx/spec/chips/ttl_74x8847.md) |
| Unknown | 74x8867 | 32-bit vector processor unit | [pending](ttl_74xx/spec/chips/ttl_74x8867.md) |
| Unknown | 74x8952 | octal registered bus transceiver with JTAG port | [pending](ttl_74xx/spec/chips/ttl_74x8952.md) |
| Unknown | 74x8960 | 8-bit bidirectional latched FutureBus transceiver, inverting | [implemented](ttl_74xx/spec/chips/ttl_74x8960.md) |
| Unknown | 74x8961 | 8-bit bidirectional latched FutureBus transceiver, non-inverting | [implemented](ttl_74xx/spec/chips/ttl_74x8961.md) |
| Unknown | 74x8962 | 9-bit bidirectional latched FutureBus transceiver, inverting | [implemented](ttl_74xx/spec/chips/ttl_74x8962.md) |
| Unknown | 74x8963 | 9-bit bidirectional latched FutureBus transceiver, non-inverting | [implemented](ttl_74xx/spec/chips/ttl_74x8963.md) |
| Unknown | 74x8965 | 9-bit bidirectional latched FutureBus transceiver, latch select | [implemented](ttl_74xx/spec/chips/ttl_74x8965.md) |
| Unknown | 74x8966 | 9-bit bidirectional latched FutureBus transceiver, idle arbitration request / output | [implemented](ttl_74xx/spec/chips/ttl_74x8966.md) |
| Unknown | 74x8980 | JTAG test access port master with 8-bit host interface | [pending](ttl_74xx/spec/chips/ttl_74x8980.md) |
| Unknown | 74x8986 | linkable, multidrop-addressable JTAG transceiver | [pending](ttl_74xx/spec/chips/ttl_74x8986.md) |
| Unknown | 74x8990 | JTAG test access port master with 16-bit host interface | [pending](ttl_74xx/spec/chips/ttl_74x8990.md) |
| Unknown | 74x8994 | JTAG scan-controlled logic/signature analyzer | [pending](ttl_74xx/spec/chips/ttl_74x8994.md) |
| Unknown | 74x8996 | multidrop-addressable JTAG transceiver | [pending](ttl_74xx/spec/chips/ttl_74x8996.md) |
| Unknown | 74x8997 | scan-controlled JTAG concatenator | [pending](ttl_74xx/spec/chips/ttl_74x8997.md) |
| Unknown | 74x8999 | scan-controlled JTAG multiplexer | [pending](ttl_74xx/spec/chips/ttl_74x8999.md) |
| Unknown | 74x9000 | programmable timer with oscillator | [pending](ttl_74xx/spec/chips/ttl_74x9000.md) |
| Unknown | 74x9014 | nine-wide buffer/line driver, inverting | [implemented](ttl_74xx/spec/chips/ttl_74x9014.md) |
| Unknown | 74x9015 | nine-wide buffer/line driver, non-inverting | [implemented](ttl_74xx/spec/chips/ttl_74x9015.md) |
| Unknown | 74x9034 | nine-wide buffer, inverting | [implemented](ttl_74xx/spec/chips/ttl_74x9034.md) |
| Unknown | 74x9035 | nine-wide buffer, noninverting | [implemented](ttl_74xx/spec/chips/ttl_74x9035.md) |
| Unknown | 74x9046 | PLL with band gap controlled VCO | [excluded](ttl_74xx/spec/chips/ttl_74x9046.md) |
| Unknown | 74x9114 | nine-wide inverter | [implemented](ttl_74xx/spec/chips/ttl_74x9114.md) |
| Unknown | 74x9115 | nine-wide buffer | [implemented](ttl_74xx/spec/chips/ttl_74x9115.md) |
| Unknown | 74x9134 | nine-wide buffer, inverting | [implemented](ttl_74xx/spec/chips/ttl_74x9134.md) |
| Unknown | 74x9135 | nine-wide buffer, noninverting | [implemented](ttl_74xx/spec/chips/ttl_74x9135.md) |
| Unknown | 74x9164 | 8-bit shift register (serial in/out, parallel in/out) | [implemented](ttl_74xx/spec/chips/ttl_74x9164.md) |
| Unknown | 74x9240 | 9-bit buffer / line driver, inverting | [implemented](ttl_74xx/spec/chips/ttl_74x9240.md) |
| Unknown | 74x9244 | 9-bit buffer / line driver, non-inverting | [implemented](ttl_74xx/spec/chips/ttl_74x9244.md) |
| Unknown | 74x9245 | 9-bit bidirectional transceiver, non-inverting | [implemented](ttl_74xx/spec/chips/ttl_74x9245.md) |
| Unknown | 74x9323 | programmable ripple counter with oscillator | [pending](ttl_74xx/spec/chips/ttl_74x9323.md) |
| Unknown | 74x9510 | 16×16-bit multiplier/accumulator (compatible to Am29510 and TDC1010) | [pending](ttl_74xx/spec/chips/ttl_74x9510.md) |
| Unknown | 74x9541 | 8-bit buffer / line driver, inverting / non-inverting | [implemented](ttl_74xx/spec/chips/ttl_74x9541.md) |
| Unknown | 74x9595 | 8-bit shift register with latch (serial in, parallel out) | [implemented](ttl_74xx/spec/chips/ttl_74x9595.md) |
| Unknown | 74x40102 | presettable synchronous 2-decade BCD down counter | [implemented](ttl_74xx/spec/chips/ttl_74x40102.md) |
| Unknown | 74x40103 | presettable 8-bit synchronous down counter | [implemented](ttl_74xx/spec/chips/ttl_74x40103.md) |
| Unknown | 74x40104 | 4-bit bidirectional universal shift register | [implemented](ttl_74xx/spec/chips/ttl_74x40104.md) |
| Unknown | 74x40105 | 64-bit FIFO memory (16x4) | [implemented](ttl_74xx/spec/chips/ttl_74x40105.md) |
| Unknown | 74x1616 | 17-bit LVTTL-to-GTLP adjustable edge rate universal bus transceiver | [implemented](ttl_74xx/spec/chips/ttl_74x1616.md) |
| Unknown | 74x1645 | 16-bit LVTTL-to-GTLP adjustable edge rate bus transceiver | [implemented](ttl_74xx/spec/chips/ttl_74x1645.md) |
| Unknown | 74x16209 | 18-bit FET bus exchange switches | [implemented](ttl_74xx/spec/chips/ttl_74x16209.md) |
| Unknown | 74x16210 | 20-bit FET bus switch | [implemented](ttl_74xx/spec/chips/ttl_74x16210.md) |
| Unknown | 74x16211 | 24-bit FET bus switch | [implemented](ttl_74xx/spec/chips/ttl_74x16211.md) |
| Unknown | 74x16212 | 24-bit FET bus exchange switches | [implemented](ttl_74xx/spec/chips/ttl_74x16212.md) |
| Unknown | 74x16213 | 24-bit FET bus exchange switches | [implemented](ttl_74xx/spec/chips/ttl_74x16213.md) |
| Unknown | 74x16214 | 12-bit 1-of-3 FET multiplexer/demultiplexer | [implemented](ttl_74xx/spec/chips/ttl_74x16214.md) |
| Unknown | 74x16222 | 22-bit voltage clamp | [excluded](ttl_74xx/spec/chips/ttl_74x16222.md) |
| Unknown | 74x16232 | synchronous 16-bit 1-of-2 FET multiplexer/demultiplexer | [implemented](ttl_74xx/spec/chips/ttl_74x16232.md) |
| Unknown | 74x16233 | 16-bit 1-of-2 FET multiplexer/demultiplexer | [implemented](ttl_74xx/spec/chips/ttl_74x16233.md) |
| Unknown | 74x16240 | 16-bit inverting buffer/driver with grouped 4-bit output enables (all active-low) | [implemented](ttl_74xx/spec/chips/ttl_74x16240.md) |
| Unknown | 74x16241 | 16-bit non-inverting buffer/driver with grouped 4-bit output enables (1 and 4 active-low) | [implemented](ttl_74xx/spec/chips/ttl_74x16241.md) |
| Unknown | 74x16244 | 16-bit non-inverting buffer/driver with grouped 4-bit output enables (all active-low) | [implemented](ttl_74xx/spec/chips/ttl_74x16244.md) |
| Unknown | 74x16245 | 16-bit bus transceiver | [implemented](ttl_74xx/spec/chips/ttl_74x16245.md) |
| Unknown | 74x16246 | 11-bit incident wave switching bus transceiver | [implemented](ttl_74xx/spec/chips/ttl_74x16246.md) |
| Unknown | 74x16260 | 12-bit to 24-bit multiplexed D-type latches | [pending](ttl_74xx/spec/chips/ttl_74x16260.md) |
| Unknown | 74x16269 | 12-bit to 24-bit registered bus exchanger | [pending](ttl_74xx/spec/chips/ttl_74x16269.md) |
| Unknown | 74x16270 | 12-bit to 24-bit registered bus exchanger | [pending](ttl_74xx/spec/chips/ttl_74x16270.md) |
| Unknown | 74x16271 | 12-bit to 24-bit multiplexed bus exchanger | [pending](ttl_74xx/spec/chips/ttl_74x16271.md) |
| Unknown | 74x16282 | 18-bit to 36-bit registered bus exchanger | [pending](ttl_74xx/spec/chips/ttl_74x16282.md) |
| Unknown | 74x16292 | 12-bit 1-of-2 FET multiplexer/demultiplexer | [implemented](ttl_74xx/spec/chips/ttl_74x16292.md) |
| Unknown | 74x16334 | 16-bit universal bus driver | [implemented](ttl_74xx/spec/chips/ttl_74x16334.md) |
| Unknown | 74x16344 | 1-bit to 4-bit address driver | [implemented](ttl_74xx/spec/chips/ttl_74x16344.md) |
| Unknown | 74x16373 | 16-bit transparent D-type latches | [implemented](ttl_74xx/spec/chips/ttl_74x16373.md) |
| Unknown | 74x16374 | 16-bit edge-triggered D-type flip-flops | [implemented](ttl_74xx/spec/chips/ttl_74x16374.md) |
| Unknown | 74x16377 | 16-bit edge-triggered D-type flip-flops | [implemented](ttl_74xx/spec/chips/ttl_74x16377.md) |
| Unknown | 74x16390 | 16-bit to 32-bit FET multiplexer/demultiplexer bus switch | [implemented](ttl_74xx/spec/chips/ttl_74x16390.md) |
| Unknown | 74x16409 | 9-bit 4-port universal bus exchanger | [pending](ttl_74xx/spec/chips/ttl_74x16409.md) |
| Unknown | 74x16460 | 4-to-1 multiplexed/demultiplexed registered transceiver | [pending](ttl_74xx/spec/chips/ttl_74x16460.md) |
| Unknown | 74x16470 | 16-bit registered transceiver | [implemented](ttl_74xx/spec/chips/ttl_74x16470.md) |
| Unknown | 74x16500 | 18-bit universal bus transceiver (registered, active low clock) | [implemented](ttl_74xx/spec/chips/ttl_74x16500.md) |
| Unknown | 74x16501 | 18-bit universal bus transceiver (registered, active high clock) | [implemented](ttl_74xx/spec/chips/ttl_74x16501.md) |
| Unknown | 74x16524 | 18-bit registered bus transceiver | [implemented](ttl_74xx/spec/chips/ttl_74x16524.md) |
| Unknown | 74x16525 | 18-bit registered bus transceiver | [implemented](ttl_74xx/spec/chips/ttl_74x16525.md) |
| Unknown | 74x16540 | 16-bit inverting buffer/driver with grouped 8-bit output enables (active-low) | [implemented](ttl_74xx/spec/chips/ttl_74x16540.md) |
| Unknown | 74x16541 | 16-bit non-inverting buffer/driver with grouped 8-bit output enables (active-low) | [implemented](ttl_74xx/spec/chips/ttl_74x16541.md) |
| Unknown | 74x16543 | 16-bit registered tranceiver | [implemented](ttl_74xx/spec/chips/ttl_74x16543.md) |
| Unknown | 74x16600 | 18-bit universal bus transceiver (registered, active low clock) | [implemented](ttl_74xx/spec/chips/ttl_74x16600.md) |
| Unknown | 74x16601 | 18-bit universal bus transceiver (registered, active high clock) | [implemented](ttl_74xx/spec/chips/ttl_74x16601.md) |
| Unknown | 74x16612 | 18-bit LVTTL-to-GTL+ universal bus transceiver | [implemented](ttl_74xx/spec/chips/ttl_74x16612.md) |
| Unknown | 74x16616 | 17-bit LVTTL-to-GTL+ universal bus transceiver | [implemented](ttl_74xx/spec/chips/ttl_74x16616.md) |
| Unknown | 74x16620 | 16-bit bus transceiver | [implemented](ttl_74xx/spec/chips/ttl_74x16620.md) |
| Unknown | 74x16622 | 18-bit LVTTL-to-GTL+ bus transceiver | [implemented](ttl_74xx/spec/chips/ttl_74x16622.md) |
| Unknown | 74x16623 | 16-bit bus transceiver | [implemented](ttl_74xx/spec/chips/ttl_74x16623.md) |
| Unknown | 74x16640 | 16-bit bus transceiver | [implemented](ttl_74xx/spec/chips/ttl_74x16640.md) |
| Unknown | 74x16646 | 16-bit bus transceiver and registers | [implemented](ttl_74xx/spec/chips/ttl_74x16646.md) |
| Unknown | 74x16648 | 16-bit bus transceiver and registers | [implemented](ttl_74xx/spec/chips/ttl_74x16648.md) |
| Unknown | 74x16651 | 16-bit bus transceiver and registers | [implemented](ttl_74xx/spec/chips/ttl_74x16651.md) |
| Unknown | 74x16652 | 16-bit bus transceiver and registers | [implemented](ttl_74xx/spec/chips/ttl_74x16652.md) |
| Unknown | 74x16657 | 16-bit bus transceiver with parity generators/checkers | [pending](ttl_74xx/spec/chips/ttl_74x16657.md) |
| Unknown | 74x16721 | 3.3-V 20-bit flip-flop | [implemented](ttl_74xx/spec/chips/ttl_74x16721.md) |
| Unknown | 74x16722 | 22-bit flip-flop | [implemented](ttl_74xx/spec/chips/ttl_74x16722.md) |
| Unknown | 74x16800 | 20-bit FET bus switch | [implemented](ttl_74xx/spec/chips/ttl_74x16800.md) |
| Unknown | 74x16811 | 24-bit FET bus switch | [implemented](ttl_74xx/spec/chips/ttl_74x16811.md) |
| Unknown | 74x16820 | 3.3-V 10-bit flip-flop with dual outputs | [implemented](ttl_74xx/spec/chips/ttl_74x16820.md) |
| Unknown | 74x16821 | 20-bit bus interface flip-flops | [implemented](ttl_74xx/spec/chips/ttl_74x16821.md) |
| Unknown | 74x16823 | 18-bit bus interface flip-flops | [implemented](ttl_74xx/spec/chips/ttl_74x16823.md) |
| Unknown | 74x16825 | 18-bit non-inverting bus buffer/driver | [implemented](ttl_74xx/spec/chips/ttl_74x16825.md) |
| Unknown | 74x16826 | 18-bit inverting bus buffer/driver | [implemented](ttl_74xx/spec/chips/ttl_74x16826.md) |
| Unknown | 74x16827 | 20-bit non-inverting bus buffer/driver | [implemented](ttl_74xx/spec/chips/ttl_74x16827.md) |
| Unknown | 74x16828 | 20-bit inverting bus buffer/driver | [implemented](ttl_74xx/spec/chips/ttl_74x16828.md) |
| Unknown | 74x16831 | 1-to-4 address register/driver | [pending](ttl_74xx/spec/chips/ttl_74x16831.md) |
| Unknown | 74x16832 | 1-to-4 address register/driver | [pending](ttl_74xx/spec/chips/ttl_74x16832.md) |
| Unknown | 74x16833 | dual 8-bit to 9-bit parity bus transceivers | [pending](ttl_74xx/spec/chips/ttl_74x16833.md) |
| Unknown | 74x16834 | 18-bit universal bus driver | [implemented](ttl_74xx/spec/chips/ttl_74x16834.md) |
| Unknown | 74x16835 | 18-bit universal bus driver | [implemented](ttl_74xx/spec/chips/ttl_74x16835.md) |
| Unknown | 74x16841 | 20-bit bus interface D-type latches | [implemented](ttl_74xx/spec/chips/ttl_74x16841.md) |
| Unknown | 74x16843 | 18-bit bus interface D-type latches | [implemented](ttl_74xx/spec/chips/ttl_74x16843.md) |
| Unknown | 74x16853 | dual 8-bit to 9-bit parity bus transceiver | [pending](ttl_74xx/spec/chips/ttl_74x16853.md) |
| Unknown | 74x16857 | 14-bit registered buffer | [implemented](ttl_74xx/spec/chips/ttl_74x16857.md) |
| Unknown | 74x16859 | 13-bit to 26-bit registered buffer | [implemented](ttl_74xx/spec/chips/ttl_74x16859.md) |
| Unknown | 74x16861 | 20-bit FET bus switch | [implemented](ttl_74xx/spec/chips/ttl_74x16861.md) |
| Unknown | 74x16863 | 18-bit bus transceiver | [implemented](ttl_74xx/spec/chips/ttl_74x16863.md) |
| Unknown | 74x16901 | 18-bit universal bus transceiver with parity generators/checkers | [pending](ttl_74xx/spec/chips/ttl_74x16901.md) |
| Unknown | 74x16903 | 3.3-V 12-bit universal bus driver with parity checker | [pending](ttl_74xx/spec/chips/ttl_74x16903.md) |
| Unknown | 74x16912 | 18-bit LVTTL-to-GTLP universal bus transceiver | [implemented](ttl_74xx/spec/chips/ttl_74x16912.md) |
| Unknown | 74x16916 | 17-bit LVTTL-to-GTLP universal bus transceiver | [implemented](ttl_74xx/spec/chips/ttl_74x16916.md) |
| Unknown | 74x16923 | 18-bit LVTTL-to-GTLP universal bus transceiver | [implemented](ttl_74xx/spec/chips/ttl_74x16923.md) |
| Unknown | 74x16945 | 16-bit LVTTL-to-GTLP bus transceiver | [implemented](ttl_74xx/spec/chips/ttl_74x16945.md) |
| Unknown | 74x16952 | 16-bit registered transceiver | [implemented](ttl_74xx/spec/chips/ttl_74x16952.md) |
| Unknown | 74x16973 | 8-bit bus transceiver and transparent D-type latch | [implemented](ttl_74xx/spec/chips/ttl_74x16973.md) |
| Unknown | 74x161284 | 19-bit bus interface | [implemented](ttl_74xx/spec/chips/ttl_74x161284.md) |
| Unknown | 74x162240 | 3.3-V ABT 16-bit buffer/driver | [implemented](ttl_74xx/spec/chips/ttl_74x162240.md) |
| Unknown | 74x162241 | 3.3-V ABT 16-bit buffer/driver | [implemented](ttl_74xx/spec/chips/ttl_74x162241.md) |
| Unknown | 74x162244 | 16-bit buffer/driver | [implemented](ttl_74xx/spec/chips/ttl_74x162244.md) |
| Unknown | 74x162245 | 16-bit bus transceiver | [implemented](ttl_74xx/spec/chips/ttl_74x162245.md) |
| Unknown | 74x162260 | 12-bit to 24-bit multiplexed D-type latch | [implemented](ttl_74xx/spec/chips/ttl_74x162260.md) |
| Unknown | 74x162268 | 12-bit to 24-bit registered bus exchanger | [implemented](ttl_74xx/spec/chips/ttl_74x162268.md) |
| Unknown | 74x162280 | 16-bit to 32-bit registered bus exchanger with byte masks | [pending](ttl_74xx/spec/chips/ttl_74x162280.md) |
| Unknown | 74x162282 | 18-bit to 36-bit registered bus exchanger | [pending](ttl_74xx/spec/chips/ttl_74x162282.md) |
| Unknown | 74x162292 | 12-bit 1-of-2 FET multiplexer/demultiplexer | [implemented](ttl_74xx/spec/chips/ttl_74x162292.md) |
| Unknown | 74x162334 | 16-bit universal bus driver | [implemented](ttl_74xx/spec/chips/ttl_74x162334.md) |
| Unknown | 74x162344 | 1-bit to 4-bit address driver | [implemented](ttl_74xx/spec/chips/ttl_74x162344.md) |
| Unknown | 74x162373 | 3.3-V ABT 16-bit transparent D-type latch | [implemented](ttl_74xx/spec/chips/ttl_74x162373.md) |
| Unknown | 74x162374 | 3.3-V ABT 16-bit edge triggered D-type flip-flop | [implemented](ttl_74xx/spec/chips/ttl_74x162374.md) |
| Unknown | 74x162460 | 4-to-1 multiplexed/demultiplexed registered transceiver | [pending](ttl_74xx/spec/chips/ttl_74x162460.md) |
| Unknown | 74x162500 | 18-bit universal bus transceiver | [implemented](ttl_74xx/spec/chips/ttl_74x162500.md) |
| Unknown | 74x162501 | 18-bit registered transceiver | [implemented](ttl_74xx/spec/chips/ttl_74x162501.md) |
| Unknown | 74x162525 | 18-bit registered bus transceiver | [pending](ttl_74xx/spec/chips/ttl_74x162525.md) |
| Unknown | 74x162541 | 3.3-V ABT 16-bit buffers/drivers | [implemented](ttl_74xx/spec/chips/ttl_74x162541.md) |
| Unknown | 74x162543 | 16-bit latched transceiver | [implemented](ttl_74xx/spec/chips/ttl_74x162543.md) |
| Unknown | 74x162601 | 18-bit universal bus tranceiver | [implemented](ttl_74xx/spec/chips/ttl_74x162601.md) |
| Unknown | 74x162646 | 16-bit registered transceiver | [implemented](ttl_74xx/spec/chips/ttl_74x162646.md) |
| Unknown | 74x162652 | 16-bit registered transceiver | [implemented](ttl_74xx/spec/chips/ttl_74x162652.md) |
| Unknown | 74x162721 | 3.3-V 20-bit flip-flop | [implemented](ttl_74xx/spec/chips/ttl_74x162721.md) |
| Unknown | 74x162820 | 3.3-V 10-bit flip-flop | [implemented](ttl_74xx/spec/chips/ttl_74x162820.md) |
| Unknown | 74x162821 | 20-bit bus interface flip-flops | [implemented](ttl_74xx/spec/chips/ttl_74x162821.md) |
| Unknown | 74x162823 | 18-bit bus interface flip-flops | [implemented](ttl_74xx/spec/chips/ttl_74x162823.md) |
| Unknown | 74x162825 | 18-bit buffer/driver | [implemented](ttl_74xx/spec/chips/ttl_74x162825.md) |
| Unknown | 74x162827 | 20-bit buffer/driver | [implemented](ttl_74xx/spec/chips/ttl_74x162827.md) |
| Unknown | 74x162830 | 1-bit to 2-bit address driver | [implemented](ttl_74xx/spec/chips/ttl_74x162830.md) |
| Unknown | 74x162831 | 1-bit to 4-bit address register/driver | [pending](ttl_74xx/spec/chips/ttl_74x162831.md) |
| Unknown | 74x162832 | 1-bit to 4-bit address register/driver | [pending](ttl_74xx/spec/chips/ttl_74x162832.md) |
| Unknown | 74x162834 | 3.3-V CMOS 18-bit universal bus driver | [implemented](ttl_74xx/spec/chips/ttl_74x162834.md) |
| Unknown | 74x162835 | 18-bit universal bus driver | [implemented](ttl_74xx/spec/chips/ttl_74x162835.md) |
| Unknown | 74x162836 | 20-bit universal bus driver | [implemented](ttl_74xx/spec/chips/ttl_74x162836.md) |
| Unknown | 74x162841 | 20-bit bus interface D-type latch | [implemented](ttl_74xx/spec/chips/ttl_74x162841.md) |
| Unknown | 74x164245 | 16-bit dual supply bus transceiver | [implemented](ttl_74xx/spec/chips/ttl_74x164245.md) |
| Unknown | 74x18245 | scan test devices with 18-bit bus transceivers | [pending](ttl_74xx/spec/chips/ttl_74x18245.md) |
| Unknown | 74x18502 | scan test devices with 18-bit universal bus transceivers | [pending](ttl_74xx/spec/chips/ttl_74x18502.md) |
| Unknown | 74x18504 | scan test devices with 20-bit universal bus transceivers | [pending](ttl_74xx/spec/chips/ttl_74x18504.md) |
| Unknown | 74x18512 | scan test devices with 18-bit universal bus transceivers | [pending](ttl_74xx/spec/chips/ttl_74x18512.md) |
| Unknown | 74x18640 | scan test devices with 18-bit inverting bus transceivers | [pending](ttl_74xx/spec/chips/ttl_74x18640.md) |
| Unknown | 74x18646 | scan test devices with 18-bit transceivers and registers | [pending](ttl_74xx/spec/chips/ttl_74x18646.md) |
| Unknown | 74x18652 | scan test devices with 18-bit transceivers and registers | [pending](ttl_74xx/spec/chips/ttl_74x18652.md) |
| Unknown | 74x182502 | scan test devices with 18-bit universal bus transceivers | [pending](ttl_74xx/spec/chips/ttl_74x182502.md) |
| Unknown | 74x182504 | scan test devices with 20-bit universal bus transceivers | [pending](ttl_74xx/spec/chips/ttl_74x182504.md) |
| Unknown | 74x182512 | scan test devices with 18-bit universal bus transceivers | [pending](ttl_74xx/spec/chips/ttl_74x182512.md) |
| Unknown | 74x182646 | scan test devices with 18-bit transceivers and registers | [pending](ttl_74xx/spec/chips/ttl_74x182646.md) |
| Unknown | 74x182652 | scan test devices with 18-bit transceivers and registers | [pending](ttl_74xx/spec/chips/ttl_74x182652.md) |
| Unknown | 74x20245 | 20-bit dual supply bus transceiver | [implemented](ttl_74xx/spec/chips/ttl_74x20245.md) |
| Unknown | 74x22033 | 8-bit LVTTL-to-GTLP adjustable edge rate registered transceiver | [implemented](ttl_74xx/spec/chips/ttl_74x22033.md) |
| Unknown | 74x22501 | 8-bit universal bus transceiver and two 1-bit bus transceivers | [implemented](ttl_74xx/spec/chips/ttl_74x22501.md) |
| Unknown | 74x25244 | 25-Ω octal bus transceiver | [implemented](ttl_74xx/spec/chips/ttl_74x25244.md) |
| Unknown | 74x25245 | 25-Ω octal bus transceiver | [implemented](ttl_74xx/spec/chips/ttl_74x25245.md) |
| Unknown | 74x25642 | 25-Ω octal bus transceiver | [implemented](ttl_74xx/spec/chips/ttl_74x25642.md) |
| Unknown | 74x29821 | 10-bit bus interface flip-flops | [implemented](ttl_74xx/spec/chips/ttl_74x29821.md) |
| Unknown | 74x29825 | 8-bit bus interface flip-flops | [implemented](ttl_74xx/spec/chips/ttl_74x29825.md) |
| Unknown | 74x29827 | 10-bit bus buffer/driver | [implemented](ttl_74xx/spec/chips/ttl_74x29827.md) |
| Unknown | 74x29828 | 10-bit bus buffer/driver | [implemented](ttl_74xx/spec/chips/ttl_74x29828.md) |
| Unknown | 74x29841 | 10-bit bus interface D-type latches | [implemented](ttl_74xx/spec/chips/ttl_74x29841.md) |
| Unknown | 74x29843 | 9-bit bus interface D-type latches | [implemented](ttl_74xx/spec/chips/ttl_74x29843.md) |
| Unknown | 74x29854 | 8-bit to 9-bit parity bus transceiver | [implemented](ttl_74xx/spec/chips/ttl_74x29854.md) |
| Unknown | 74x29863 | 9-bit bus transceiver | [implemented](ttl_74xx/spec/chips/ttl_74x29863.md) |
| Unknown | 74x29864 | 9-bit bus transceiver | [implemented](ttl_74xx/spec/chips/ttl_74x29864.md) |
| Unknown | 74x32240 | 32-bit bus buffer/driver | [implemented](ttl_74xx/spec/chips/ttl_74x32240.md) |
| Unknown | 74x32244 | 32-bit bus buffer/driver | [implemented](ttl_74xx/spec/chips/ttl_74x32244.md) |
| Unknown | 74x32245 | 36-bit bus tranceiver | [implemented](ttl_74xx/spec/chips/ttl_74x32245.md) |
| Unknown | 74x32316 | 16-bit tri-port universal bus exchangers | [pending](ttl_74xx/spec/chips/ttl_74x32316.md) |
| Unknown | 74x32318 | 18-bit tri-port universal bus exchangers | [pending](ttl_74xx/spec/chips/ttl_74x32318.md) |
| Unknown | 74x32373 | 32-bit D-type latches | [implemented](ttl_74xx/spec/chips/ttl_74x32373.md) |
| Unknown | 74x32374 | 32-bit D-type flip-flops | [implemented](ttl_74xx/spec/chips/ttl_74x32374.md) |
| Unknown | 74x32501 | 36-bit universal bus transceiver | [implemented](ttl_74xx/spec/chips/ttl_74x32501.md) |
| Unknown | 74x32543 | 36-bit registered bus transceiver | [implemented](ttl_74xx/spec/chips/ttl_74x32543.md) |
| Unknown | 74x32973 | 16-bit bus transceiver and transparent D-type latch | [implemented](ttl_74xx/spec/chips/ttl_74x32973.md) |
| Unknown | 74x322244 | 32-bit buffer/driver | [implemented](ttl_74xx/spec/chips/ttl_74x322244.md) |
| Unknown | 74x322374 | 32-bit D-type flip-flops | [implemented](ttl_74xx/spec/chips/ttl_74x322374.md) |
| Unknown | 74x324245 | 32-bit dual supply bus transceiver | [implemented](ttl_74xx/spec/chips/ttl_74x324245.md) |
The 6507 year is historically reported as 1975; the exact manufacturer launch
notice remains unverified. Technical package behavior uses the MOS family
datasheet and photographed die ties. See the [6507 overview](mos_6507/README.md)
for sources and the [measured package report](mos_6507/report/final_report.md).

The 6510 entry uses a by-1982 bound from the manufacturer's November 1982
preliminary datasheet. See the [6510 history and source ledger](mos_6510/README.md)
and [measured report](mos_6510/report/final_report.md), including the
independent emulators' reset disagreement and sampled charge limitations.

The 6526 is documented by the November 1981 preliminary manufacturer sheet;
its exact launch remains unconfirmed. The [CIA overview](mos_6526/README.md)
separates the verified timer foundation from the remaining device work.

The Ricoh RP2A03 and RP2C02 entries record **1983**, the year the Family
Computer that introduced them launched in Japan
([history](https://en.wikipedia.org/wiki/Nintendo_Entertainment_System#History)).
No month-level chip date is asserted. Behaviour is sourced from the NESdev
wiki, which is compiled from the Visual 2A03/2C02 die simulations and
hardware tests; see the [2A03 overview](ricoh_2a03/README.md),
[2C02 overview](ricoh_2c02/README.md) and their measured reports.

The WDC W65C816S entry records **1984**, the year WDC sampled the part
after announcing it in 1983 ([history](https://en.wikipedia.org/wiki/WDC_65C816)).
The Ricoh 5A22, 5C77 and 5C78 and the Sony SPC700, S-SMP and S-DSP entries
record **1990**, the year the Super Famicom that introduced them launched in
Japan ([history](https://en.wikipedia.org/wiki/Super_Nintendo_Entertainment_System#History)).
No month-level chip date is asserted. Behaviour is sourced from fullsnes and
the SNESdev wiki; see each chip README and its measured report.

## Canonical family folders and chip tracking

Family issues own the corresponding root folder; physical chips use member sub-issues and member folders. Shared RTL is linked rather than copied. The historical chip index above retains each sourced introduction year.

- [amd_640](amd_640/README.md)
- [intel_420tx](intel_420tx/README.md)
- [amd_am25xx](amd_am25xx/README.md)
- [amd_am26xx](amd_am26xx/README.md)
- [amd_am29xx](amd_am29xx/README.md)
- [amd_am29xxx](amd_am29xxx/README.md)
- [amd_am486](amd_am486/README.md)
- [dec_vax](dec_vax/README.md)
- [intel_8086_8088](intel_8086_8088/README.md)
- [intel_80386](intel_80386/README.md)
- [intel_80387](intel_80387/README.md)
- [intel_i486](intel_i486/README.md)
- [intel_mcs4](intel_mcs4/README.md)
- [intel_mcs8](intel_mcs8/README.md)
- [intel_p6](intel_p6/README.md)
- [intel_pentium](intel_pentium/README.md)
- [mos_6502_family](mos_6502_family/README.md)
- [dec_cvax](dec_cvax/README.md)

The numbered 74-series parts stay in the single [ttl_74xx](ttl_74xx/README.md) library folder, which owns the RTL, formal and testbench files for every implemented 74xx number. The identified physical packages that a board actually used keep member profiles under [ttl_74xx/members/](ttl_74xx/members/README.md); those profiles link the shared model instead of copying it.

The [Apple II support-package library](apple_ii_chips/README.md) retains shared board models; their 74LS member profiles belong to the 74-series issue, and the remaining identified package profiles are children of the Apple II support tracker. An unqualified generic mask ROM is not treated as an identified physical chip.
# Chip Designs

This directory contains the historical chip designs recreated and verified by the project. Each entry records the year in which the chip was first introduced and links to the design folder.

## Chip index

Sorted by first-introduced year; within a year, entries are grouped by company and then chip number. Dating conventions used in the Year column:

- `1970*` â€” the earliest located dated documentation or announcement, not a confirmed first-shipment date; each case is discussed in the [date provenance notes](#date-provenance-notes) below.
- `By 1978*` â€” located documentation proves availability no later than that year; the exact introduction year is unknown.
- Parenthesized qualifiers describe the kind of evidence behind the date (announcement, marketing material, availability evidence, manufacturer history).

| Year | Chip | Description | Design |
|---:|---|---|---|
| 1964 (announced 7 April 1964) | IBM System/360 | Family architecture: byte addressing, 24-bit addresses, 16 general registers, PSW, channel I/O; shared core implements 67 instructions including the fixed-point group, SS moves/compares/logical operations, translate, EXECUTE, SVC, the packed-decimal group and EDIT/EDIT AND MARK, with program interruptions 1/2/3/4/5/6/7/8/9/10/11, storage protection keys, operand and instruction-address exceptions and an external timer interruption | [ibm_system360](ibm_system360/) |
| 1970* (commercial; silicon 1969) | AMD Am9300 | Four-bit parallel-load/JK serial shift register; asynchronous master clear | [amd_am9300](amd_am9300/) |
| 1970* | AMD Am2501 | Four-bit binary synchronous up/down counter with preset and carry look-ahead | [amd_am2501](amd_am25xx/amd_am2501//) |
| 1970 | 74181 / SN74LS181 | 4-bit TTL arithmetic logic unit and function generator | [ttl_74xx](ttl_74xx/) |
| 1971* | AMD Am2505 | Four-by-two-bit Booth multiplier/partial-product slice; both logic polarities | [amd_am2505](amd_am25xx/amd_am2505//) |
| 1971* | AMD Am3101 | 16x4 asynchronous bipolar RAM; inverted open-collector outputs | [amd_am3101](amd_am3101/) |
| 1971 | Intel 4001 | 2048-bit mask-programmable ROM + 4-bit I/O port chip (MCS-4) | [intel_4001](intel_mcs4/intel_4001//) |
| 1971 | Intel 4002 | 320-bit RAM (256Ã—4 main + 16Ã—4 status) + 4-bit output port (MCS-4) | [intel_4002](intel_mcs4/intel_4002//) |
| 1971 | Intel 4003 | 10-bit serial-in/parallel-out shift-register I/O expander (MCS-4) | [intel_4003](intel_mcs4/intel_4003//) |
| 1971 | Intel 4004 | 4-bit microprocessor (MCS-4); authentic Busicom manual regression | [intel_4004](intel_mcs4/intel_4004//) |
| 1972 | Intel 8008 | 8-bit microprocessor (MCS-8); SCELBAL software regression | [intel_8008](intel_mcs8/intel_8008//) |
| 1973* | Intel 3205 | One-of-eight binary decoder with active-low outputs and three chip enables; MCS-8 chip-select and state decode | [intel_3205](intel_mcs8/intel_3205//) |
| 1973* | Intel 3404 | Six-bit latch as independent 4-bit and 2-bit inverting sections with separate write enables; MCS-8 address and flag latch | [intel_3404](intel_mcs8/intel_3404//) |
| 1974* | AMD Am9102 / Am9102A / Am9102B | 1024x1 asynchronous NMOS RAM; tri-state output and retained-power standby | [amd_am9102](amd_am9102/) |
| 1974* | AMD Am2600 | Single retriggerable monostable; five-input trigger network, dual active-low clears; RC-set pulse width abstracted to a reference clock | [amd_am26xx/members/am2600](amd_am26xx/members/am2600//) |
| 1974* | AMD Am2602 | Dual retriggerable resettable monostable; !I0 ∨ I1 trigger per channel | [amd_am26xx/members/am2602](amd_am26xx/members/am2602//) |
| 1974* | AMD Am26L02 | Low-power dual retriggerable resettable monostable; Am2602 truth table, 100 ns minimum pulse | [amd_am26xx/members/am26l02](amd_am26xx/members/am26l02//) |
| 1974* | AMD Am26S02 | Schottky dual retriggerable resettable monostable; contract fixed by the 1974 preliminary and 1978 final function tables | [amd_am26xx/members/am26s02](amd_am26xx/members/am26s02//) |
| 1974* | AMD Am26123 | Dual retriggerable resettable monostable, 74123-compatible !A && B trigger; output-stability latch grade | [amd_am26xx/members/am26123](amd_am26xx/members/am26123//) |
| 1974* | AMD Am2614 | Quad single-ended inverting line driver; two data inputs and a common strobe per pair | [amd_am26xx/members/am2614](amd_am26xx/members/am2614//) |
| 1974* | AMD Am2615 | Dual differential line receiver; per-receiver strobe and documented open-line fail-safe | [amd_am26xx/members/am2615](amd_am26xx/members/am2615//) |
| 1974* | AMD Am26S10 | Quad open-collector bus transceiver; inverting driver, always-active inverting receiver | [amd_am26xx/members/am26s10](amd_am26xx/members/am26s10//) |
| 1974* | AMD Am26S11 | Quad open-collector bus transceiver; non-inverting driver on the Am26S10 pin map | [amd_am26xx/members/am26s11](amd_am26xx/members/am26s11//) |
| 1974* | AMD Am26S12 | Quad open-collector bus transceiver; dual-enable AND, 2.0/1.4 V receiver hysteresis | [amd_am26xx/members/am26s12](amd_am26xx/members/am26s12//) |
| 1974* | AMD Am26S12A | Same transceiver at the revised 2.25/1.2 V receiver hysteresis grade; shared source with an explicit revision selection | [amd_am26xx/members/am26s12a](amd_am26xx/members/am26s12a//) |
| 1974 | Intel 8080 | 8-bit microprocessor; all 256 opcodes on a functional transaction bus, plus a native machine-cycle top | [intel_8080](intel_8080/) |
| 1974 (March announcement) | Motorola MC6800 | 8-bit microprocessor; full documented ISA (197 opcodes) passing an independent-oracle vector regression and 50 vendored hakanrw/mc6800 self-checking programs; formal bmc/prove/cover | [motorola_6800](motorola_6800/) |
| 1975 | AMD Am2901 | Four-bit ALU/register processor slice; documented Am2901A native clock phases and all 512 microinstructions | [amd_am2901](amd_am29xx/amd_am2901//) |
| 1975* (announcement) | AMD Am2902 | Four-group carry look-ahead generator; active-low P/G and hierarchical expansion | [amd_am2902](amd_am29xx/amd_am2902//) |
| 1975* (marketing) | AMD Am2909 | Four-bit microprogram sequencer; four-word return stack, separate register/direct buses and OR branching | [amd_am2909](amd_am29xx/amd_am2909//) |
| 1975* (Am9080A evidence) | AMD Am9080 / Am9080A | 8-bit processor; complete documented Am9080A instruction set and functional transaction bus | [amd_am9080](amd_am9080/) |
| 1975 | MOS Technology 6502 physical-bus variant | Documented NMOS ISA with pin/cycle timing for the Apple II revision-0 motherboard | [mos_6502_cycle](mos_6502_family/mos_6502/cycle//) |
| 1975 | MOS Technology 6502 | 8-bit microprocessor; functional and native bus engines, all opcode slots, independent timing and historical software regressions; silicon/board gates open | [mos_6502](mos_6502_family/mos_6502//) |
| 1975* (historically reported; primary launch unconfirmed) | MOS Technology 6507 | Thirteen-bit physical bus, native NMOS CPU, internal IRQ/NMI ties; package and historical software regressions | [mos_6507](mos_6507/) |
| By 1982* (preliminary datasheet; launch unconfirmed) | MOS Technology 6510 | Native NMOS CPU with integrated processor port and AEC drivers; digital and real-software gates pass, physical/reset discrepancies open | [mos_6510](mos_6510/) |
| By 1981* (preliminary datasheet; launch unconfirmed) | MOS Technology 6526 CIA | Ports, linked timers, serial, TOD/alarm and interrupts; assembled sampled CIA and eleven original KERNAL-backed Lorenz programs, Transactor read-loss profiles, original serial delay/load and 66 TOD software samples verified; physical revision qualification open | [mos_6526](mos_6526/) |
| 1975* | Intel 8251 / 8251A | Programmable synchronous/asynchronous serial interface (USART) | [intel_8251](intel_8251/) |
| 1975* / 1982* | Intel 8253 / 8254 | Three-channel programmable interval timers | [intel_8253_8254](intel_8253_8254/) |
| 1975* | Intel 8255 / 8255A | 24-line programmable peripheral interface | [intel_8255](intel_8255/) |
| By 1976* (KIM-1 manual; launch year unconfirmed) | MOS Technology 6530 RRIOT | Mask ROM, 64-byte RAM, ports and timer; both KIM-1 masks and original monitor regression | [mos_6530](mos_6530/) |
| 1976* (availability evidence) | AMD Am2911 | Four-bit microprogram sequencer; shared direct/register bus, four-word return stack | [amd_am2911](amd_am29xx/amd_am2911//) |
| 1976 | Intel 8259 / 8259A | Eight-input programmable interrupt controller; manufacturer-based request-withdrawal regression | [intel_8259](intel_8259/) |
| 1976 (July launch) | Zilog Z80 | 8-bit microprocessor; 8080-compatible ISA plus alternate register file, IX/IY, bit and block instructions, three interrupt modes and DRAM refresh. The complete NMOS instruction set with MEMPTR and the Q latch matches the SingleStepTests/z80 corpus, bus transfers included. Interrupts, HALT refresh, a native M-cycle engine, formal and synthesis; internal T-states of the native engine are open | [zilog_z80](zilog_z80/) |
| 1977 (manufacturer history) | AMD Am9511 | Signed integer/native floating arithmetic, conversions and transcendental processing unit | [amd_am9511](amd_am9511/) |
| 1977* | AMD Am26LS31 | Quad differential RS-422 line driver; complementary 3-state pairs and OR-ed complementary enables | [amd_am26xx/members/am26ls31](amd_am26xx/members/am26ls31//) |
| 1977* | AMD Am26LS32 | Quad differential RS-422/RS-423 line receiver; ±200 mV over ±7 V, fail-safe open-line outputs | [amd_am26xx/members/am26ls32](amd_am26xx/members/am26ls32//) |
| 1977* | AMD Am26LS33 | Quad differential line receiver; the LS32 contract at ±500 mV over ±15 V | [amd_am26xx/members/am26ls33](amd_am26xx/members/am26ls33//) |
| 1978* | AMD Am26LS29 | Quad three-state single-ended RS-423 line driver; per-output slew-rate control | [amd_am26xx/members/am26ls29](amd_am26xx/members/am26ls29//) |
| 1978* | AMD Am26LS30 | Mode-switched dual differential RS-422 / quad single-ended RS-423 line driver; both published function tables verified | [amd_am26xx/members/am26ls30](amd_am26xx/members/am26ls30//) |
| 1979* (planned availability, AMD 1979 Designer's Guide) | AMD Am9513 / Am9513A | Programmable system timing controller with five 16-bit counters, FOUT and time of day. Sampled digital model with Am9513A Mode X. | [amd_am9513](amd_am9513/) |
| 1979 (manufacturer history) | AMD Am9512 | Stack-oriented floating-point processor: 32/64-bit add, subtract, multiply and divide, 16 commands, 8-bit host interface; exact-rational arithmetic regression, directed busy-bus checks and formal transport verification | [amd_am9512](amd_am9512/) |
| 1979* | AMD Am2616 | Quad MIL-188C and RS-232C line driver; mark-forcing per-driver inhibits | [amd_am26xx/members/am2616](amd_am26xx/members/am2616//) |
| 1979* | AMD Am2617 | Quad RS-232C line receiver; guaranteed thresholds and per-receiver response control | [amd_am26xx/members/am2617](amd_am26xx/members/am2617//) |
| 1979* | AMD Am26L123 | Low-power dual retriggerable resettable monostable; selection-guide-to-26123 contract composition | [amd_am26xx/members/am26l123](amd_am26xx/members/am26l123//) |
| 1977* (board use) | Apple II revision-0 support packages | 4116 RAM, ROM, 2513, TTL/bus interfaces and analog support; package years vary | [apple_ii_chips](apple_ii_chips/) |
| By 1977* (preliminary datasheet; launch unconfirmed) | MOS Technology 6522 VIA | Ports, input latches, handshake, timers and eight serial modes; sampled contract verified, NMOS timing open | [mos_6522](mos_6522/) |
| 1977* | Intel 8273 | HDLC/SDLC serial protocol controller; framing, NRZI, CRC, DMA and loop relay | [intel_8273](intel_8273/) |
| 1977* | Intel 8275 | DMA-fed programmable CRT controller; raster, attributes, cursor and light pen | [intel_8275](intel_8275/) |
| 1977* | Intel 8279 / 8279-5 | Programmable keyboard/display interface | [intel_8279](intel_8279/) |
| By 1978* (exact year unknown) | AMD Am2903 | Enhanced four-bit processor slice; expandable native RAM, multiply/divide/normalize, parity and sign extension | [amd_am2903](amd_am29xx/amd_am2903//) |
| By 1978* (advance information; exact launch year unknown) | AMD Am2904 | Micro/machine status registers, conditional tests, carry and shift control | [amd_am2904](amd_am29xx/amd_am2904//) |
| By 1978* (exact year unknown) | AMD Am2910 | Twelve-bit microprogram controller; five-level stack, loop counter and sixteen instructions | [amd_am2910](amd_am29xx/amd_am2910//) |
| By 1978* (exact year unknown) | AMD Am2913 | Eight-input priority interrupt expander with five output gates | [amd_am2913](amd_am29xx/amd_am2913//) |
| By 1978* (exact year unknown) | AMD Am2914 | Eight-level vectored interrupt controller; pulse capture, masks, thresholds and cascade | [amd_am2914](amd_am29xx/amd_am2914//) |
| By 1978* (exact year unknown) | AMD Am2918 | Quad D register with continuous Q and three-state Y outputs | [amd_am2918](amd_am29xx/amd_am2918//) |
| By 1978* (public announcement; exact shipment unknown) | AMD Am9517 | Four-channel multimode DMA, memory copy/fill and cascade expansion | [amd_am9517](amd_am9517/) |
| 1980 | AMD Am9518 | NBS/DES data ciphering processor; ECB/CBC/8-bit-CFB, master/slave/key ports, E/D/master key registers, IV registers and per-byte key parity | [amd_am9518](amd_am9518/) |
| 1978 | Intel 8086 | 16-bit microprocessor; complete documented ISA and native digital BIU with independent physical-chip tests | [intel_8086](intel_8086_8088/intel_8086/) |
| 1979 | Intel 8088 | 8-bit-bus 16-bit microprocessor; shared 8086 execution unit behind a four-byte byte-fetch BIU with independent physical-8088 tests | [intel_8088](intel_8086_8088/intel_8088/) |
| 1978 | Motorola MC6809 | 8-bit microprocessor; full documented ISA (pages 1/2/3, indexed postbyte indirection, TFR/EXG, MUL, long branches, FIRQ/CWAI/SYNC) passing the hardware-validated reyco2000 functional and interrupt suites; formal bmc/prove/cover | [motorola_6809](motorola_6809/) |
| 1979 (September announcement) | Motorola MC68000 | Work in progress: 16/32-bit processor; verification harness complete (SingleStepTests 680x0 suite, 1,000,060 single-instruction vectors) and RTL skeleton lint/synthesis clean; instruction classes land incrementally against the vectors | [motorola_68000](motorola_68000/) |
| 1979* (family) | Intel 8237 / 8237A | Four-channel programmable DMA controller; original IBM PC BIOS integration | [intel_8237](intel_8237/) |
| 1980 | Intel 8087 | Architectural numeric coprocessor core; 80-bit stack, original ESC instructions and transactional memory interface | [intel_8087](intel_8087/) |
| 1980* / 1982* | Intel 8272 / 8272A | Four-drive decoded-media floppy controller; FM/MFM/CRC helpers and original IBM PC BIOS/DMA regression | [intel_8272](intel_8272/) |
| By 1981* (data-book evidence; launch unconfirmed) | Motorola MC146818 | Real-time clock plus 64-byte CMOS RAM (the IBM PC AT RT/CMOS): BCD/binary calendar with leap years and daylight saving, alarm with don't-care codes, periodic interrupt/SQW, update cycle, RESET/PS pins, multiplexed Motorola bus; data-sheet reference model in lockstep (directed, 32 random seeds), IBM AT BIOS port 70h/71h sequences, formal, mutation check and synthesis | [motorola_mc146818](motorola_mc146818/) |
| 1982 | Intel 80186 | High-integration 16-bit x86 processor (68-pin, 16-bit `AD15:0` bus, 6-byte queue) with integrated clock/reset/ready, chip-select/wait-state, 3 timers, 2-channel DMA, and Master/Slave PIC; 59,597 `SingleStepTests/8086` + 8,974 `SingleStepTests/80286` real-mode captures, 39 delta checks, formal BMC/prove/cover, self-checking monitor ROM, unchanged MS-DOS 1.25 `DEBUG.COM`, Xezim UVM, and Yosys synthesis | [intel_80186](intel_80186/intel_80186/) |
| 1982 | Intel 80188 | High-integration 8-bit-bus 16-bit x86 processor (68-pin, `AD7:0` + `A15:8`, `S7=1`, 4-byte queue, byte-only DMA); reuses shared `intel_80186` EU and integrated peripherals with native 8-bit BIU; formal BMC/prove/cover, self-checking monitor ROM, unchanged MS-DOS 1.25 `DEBUG.COM`, Xezim UVM, and Yosys synthesis | [intel_80188](intel_80186/intel_80188/) |
| 1982 | Intel 80286 | Work in progress: 24-bit CPU core with real and protected mode, physical-capture and PCE-286 oracle replays and IBM AT BIOS runs; see its README for what remains open | [intel_80286](intel_80286/) |
| By 1982* (catalog evidence; launch year unconfirmed) | MOS Technology 6532 RIOT | 128-byte RAM, two eight-bit ports, interval timer and PA7 edge interrupts | [mos_6532](mos_6532/) |
| 1982* (fitted to the 1982 Commodore 64; chip launch unconfirmed) | Commodore 906114-01 PLA (82S100) | C64 address decoder: RAM/ROM/I/O/color-RAM/cartridge selects for CPU and VIC cycles; all 65,536 input words checked against unchanged VICE memory tables, formal, nine mutants, synthesis; boots the original C64 ROMs cycle-exact against VICE | [commodore_906114](commodore_906114/) |
| 1983 | Apple IIe MMU (341-0266) | Firmware-validated memory mapper: main/aux/bank-switched RAM selection, soft switches, ROM decode and multiplexed DRAM address | [apple_iie_mmu](apple_iie_mmu/) |
| 1983 | Apple IIe IOU (341-0267) | Firmware-validated video machine: read/write video switches, display scanner and interleaved display-address fold, video-mode soft switches, keyboard strobe/auto-repeat, annunciator/speaker/cassette outputs | [apple_iie_iou](apple_iie_iou/) |
| 1983 | Apple IIe timing PAL (PAL16R8) | Apple-programmed timing generator: Ï†0/Ï†1 CPU clocks, asymmetric Q3 strobe, PRAS'/PCAS' DRAM strobes with CAS gating, LDPS' video load and the 7 MHz dot clock | [apple_iie_pal](apple_iie_pal/) |
| 1983 | Ricoh RP2A03 / RP2A07 | NES CPU: native NMOS 6502 with decimal disabled, APU (pulse, triangle, noise, DMC, frame sequencer), OAM/DMC DMA, controller I/O; NTSC and PAL; independent CPU vectors, nestest and blargg test ROMs | [ricoh_2a03](ricoh_2a03/) |
| 1983 | Ricoh RP2C02 / RP2C07 | NES PPU: dot-level background pipeline, sprite evaluation with the overflow bug, sprite-0 hit, scroll registers, vblank/NMI races; NTSC and PAL; reference-renderer frame compare and blargg PPU test ROMs | [ricoh_2c02](ricoh_2c02/) |
| By February 1983* (data sheet; 1982 launch unconfirmed) | Intel 80287 | 80286 numeric processor extension (M1, architectural): the shared x87 controller as VARIANT 1 with FSETPM protected-mode pointers, FSTSW AX, ERROR# reporting and no-op FENI/FDISI; 246,934 checks including the host-x87 arithmetic oracle and Intel ARRSUM software; native PEREQ/PEACK# interface planned | [intel_80287](intel_80287/) |
| By 1983* (keyboard-controller ROM dated 1983; launch unconfirmed) | Intel 8042 (UPI-42) | Universal Peripheral Interface microcontroller (MCS-48 family): 2K ROM, 128-byte RAM, timer, ports and host data/status buffers; core matches an independent manual-derived model on directed, random and IBM PC AT keyboard-controller firmware runs; formal proof and synthesis; the IBM 1503033 ROM is only partly public | [intel_8042](intel_mcs48/intel_8042/) |
| By 1983* (dated manufacturer description; launch unconfirmed) | MOS Technology 6560 / 6561 VIC | VIC-20 video/sound; complete digital chip (registers, PAL/NTSC raster/interlace, fetch/pixels, light pen, sound) matches MAME per clock and boots original VIC-20 firmware; analog outputs/POT conversion and physical validation pending | [mos_6560](mos_6560/) |
| By 1983* (dated manufacturer description; launch unconfirmed) | MOS Technology 6567 / 6569 VIC-II | C64 video controller; dot-level digital chip for 6569, 6567R8, 6567R56A, 8565 and 8562 matches MAME per fetch, bus cycle and pixel; original C64 software and physical validation pending | [mos_6567](mos_6567/) |
| By 1983* (dated manufacturer description; launch unconfirmed) | MOS Technology 6581 / 8580 SID | C64 sound; digital core (oscillators, noise, envelopes, sync/ring, OSC3/ENV3/POT, bus latch) matches reSIDfp per clock for both models; analog DAC/filter stage and original software pending | [mos_6581](mos_6581/) |
| 1983 | Apple IIe MMU (341-0266) | Full-custom memory mapper: main/aux/bank-switched RAM selection, soft switches, ROM decode and multiplexed DRAM address | [apple_iie_mmu](apple_iie_mmu/) |
| 1983 | Apple IIe IOU (341-0267) | Full-custom video machine: display scanner and interleaved display-address fold, video-mode soft switches, keyboard strobe/auto-repeat, annunciator/speaker/cassette outputs | [apple_iie_iou](apple_iie_iou/) |
| 1983 | Apple IIe timing PAL (PAL16R8) | Apple-programmed timing generator: φ0/φ1 CPU clocks, asymmetric Q3 strobe, PRAS'/PCAS' DRAM strobes with CAS gating, LDPS' video load and the 7 MHz dot clock | [apple_iie_pal](apple_iie_pal/) |
| 1985 (October) | Intel 80386DX | Work in progress: 32-bit CPU core with real, protected (including task switching), paged and V86 operation, debug breakpoints and single step, and LOADALL. The 32-bit bus unit supports BS16# and NA#, and an 80387 is driven through the native protocol (PEREQ, BUSY#, ERROR#, #MF); a prefetch queue pipelines code reads across transactions. 1,758,690 of 1,758,699 physical-386EX real-mode captures replay (9 waived, 0 open). DOS, JEMM386, DPMI, Lua (80387), #MF and debug (ring 0, ring 3, V86) software runs in lockstep against a Bochs trace: 537.7M instructions over 17 scenarios, 0 mismatches | [intel_80386dx](intel_80386/intel_80386dx/) |
| By 1986* (bibliographic evidence; launch unconfirmed) | MOS Technology 8520 CIA | Amiga peripheral controller: 6526 core with binary 24-bit TOD event counter and 8520 timer/interrupt timing; matches MAME except nine classified residuals; Amiga software pending | [mos_8520](mos_8520/) |
| 1984 (announced 10 September 1984) | IBM Enhanced Graphics Adapter (EGA) | ISA display card and its five LSI devices (CRTC, sequencer, two graphics controllers, attribute controller), 256 KB planes, BIOS ROM 6277356 at C0000h; matches an independent technical-reference model on directed, random, all 23 BIOS mode-table entries and BIOS font-load/mode-set replays (modes 3, 3*, 7) pixel for pixel; formal, mutation, synthesis | [ibm_ega](ibm_ega/) |
| 1984 | WDC W65C816S | 16-bit 6502 extension: run-time 8/16-bit registers, relocatable direct page, 24-bit banks, block moves, emulation mode; every bus cycle matches SingleStepTests (5.08 million records) | [wdc_65c816](wdc_65c816/) |
| 1985* (advanced information; final datasheet December 1987) | AMD Am29331 | 16-bit microprogram sequencer: 64 high-level instructions, 33-deep stack with modulo-64 pointer, interrupts with automatic return push, FC/C̄IN traps, breakpoint comparator and master/slave ERROR checking; all 64 opcodes against AMD Tables 1/2, Figure 3/4–7 flows, formal BMC/PDR/cover | [amd_am29331](amd_am29xxx/members/am29331/) |
| 1985* (advanced information) | AMD Am29323 | 32 × 32 multiplier with 67-bit accumulator: PASS/ACCUMULATE/SHIFT-AND-ACCUMULATE, dual input registers, format adjust and rounding, mixed TC/unsigned modes, byte parity and master/slave checking; FA-slice geometry from the format figures, formal BMC/PDR/cover | [amd_am29323](amd_am29xxx/members/am29323/) |
| 1985* (advanced information; full datasheet in the 1988 data book) | AMD Am29325 | 32-bit ECL floating-point processor: eight operations (R±S, R×S, 2−S, INT↔FP, IEEE↔DEC) over IEEE and DEC formats, four rounding modes with the DEC ties-to-larger-magnitude rule, six status flags with flush-to-zero and saturation bounds, projective/affine infinity modes, three I/O datapath modes with falling-edge holding registers; oracle check-table of the manual's worked examples plus independent float verification, 16,389-vector lockstep, formal BMC depth 20/cover | [amd_am29325](amd_am29xxx/members/am29325/) |
| 1985* (advanced information; final datasheet Amendment 10, 1988) | AMD Am29334 | 64 × 18 dual-access four-port register file: per-byte write enables, on-chip read/write address multiplexer with read-during-write transparency, transparent output latches, three-state ports; asynchronous latch-based model, formal BMC/PDR/cover | [amd_am29334](amd_am29xxx/members/am29334/) |
| 1985 (introduced 1 November 1985) | Xilinx XC2064 | First FPGA (Logic Cell Array), complete chip: configuration controller in all five modes with length-count start-up and daisy chain, 160 x 71 configuration memory, 64 CLBs, 58 IOBs and the programmable interconnect (switch matrices, PIPs, Long Lines, direct connections, GCLK/ACLK buffers) configured from it; XACT TEST1 loads bit-exactly, decodes and routes in agreement with its XACT design, ten XACT bitstreams resolve all 442 interconnect sinks as an independent reference does, and placed-and-routed designs run correctly from the pins | [xc2064](xilinx_xc2000/xc2064/) |
| 1988* (advance information) | AMD Am29338 | 32-bit byte queue: 128-byte parity ring FIFO, 1–4 bytes queued and 1–16 dequeued per cycle, BSW byte reorder, LSB-aligned output window, RXMIT retransmit, POS cascade quadrants and count statuses; lockstep oracle and formal BMC/PDR/cover | [amd_am29338](amd_am29xxx/members/am29338/) |
| 1987 (Publication # 08546 Rev B, June 1987) | AMD Am29337 | 16-bit cascadable bounds checker: two limit registers (active-HIGH ENL/ENU loads), signed/unsigned comparators, carry-relaxed CO_L/CO_U cascade semantics (Table 1), OOB = ¬(CO_L·CO_U) with the sixteen Table 2 region rows including the impossible combination; render-verified tables-as-contract oracle with a two-slice 32-bit cascade check against true comparisons, 31,032-comparison lockstep, formal BMC/induction/cover | [amd_am29337](amd_am29xxx/members/am29337/) |
| 1986* (advanced information) | AMD Am29520/29521 | multilevel pipeline registers: four 8-bit registers as a dual 2-level pipeline or single 4-level push-only stack, two-bit instruction (I=0 4-level push A1←D←A2←B1←B2, I=1 B-first-level load, I=2 A-first-level load, I=3 hold) with the '9520 move-vs-'9521 overwrite difference, S1/S0-multiplexed 8-bit three-state output; HSP9520/9521-Table-1-as-contract oracle, 3,037-vector lockstep per variant, formal BMC/induction/cover on both | [amd_am29520](amd_am29xxx/members/am29520/) |
| 1986* (advanced information; final CMOS datasheet January 1988) | AMD Am29509 | 12 x 12-bit multiplier/accumulator: 24-bit product zero-filled or sign-extended to the 27-bit accumulator (XTP+MSP+LSP), registered TC/RND/ACC/SUB-ADD control (CLKX|CLKY OR-gate clock), LOAD/ADD/SUBTRACT/PRELOAD functions, per-section dual-function LEx/OEx preload/output-enable pins on the bidirectional P ports; oracle check-table with exact integer verification, 4,132-vector lockstep, formal BMC/induction/cover | [amd_am29509](amd_am29xxx/members/am29509/) |
| 1986 (PRELIMINARY, 1986 Am29500 Family Handbook, Order # 03563C) | AMD Am29510 | 16 x 16-bit multiplier/accumulator: registered TC/RND/ACC/SUB-ADD, 35-bit accumulator (XTP+MSP+LSP) with LOAD/ADD/SUBTRACT/PRELOAD, accumulator − product subtract direction; exact-integer oracle, lockstep, formal BMC/induction/cover | [amd_am29510](amd_am29xxx/members/am29510/) |
| 1986 (Array Processing and DSP Handbook, Order # 07593A) | AMD Am29524 | dual 7-deep / single 14-deep 8-bit pipeline register with 16:1 output multiplexer (incl. Zero) and three-state OE#; shared parameterized core with Am29525, lockstep and formal BMC/induction/cover | [amd_am29524](amd_am29xxx/members/am29524/) |
| 1986 (Array Processing and DSP Handbook, Order # 07593A) | AMD Am29525 | dual 8-deep / single 16-deep 8-bit pipeline register exposing all 16 registers on the 16:1 output multiplexer; Am29524 core variant | [amd_am29525](amd_am29xxx/members/am29525/) |
| 1985 (Bipolar Microprocessor Logic and Interface Data Book, Order # 05404) | AMD Am29526 | 2,048 x 8 sine generator, MS byte of Q15 −sin(Aπ/2048) with E1#/E2/E3 three-state gating; independent math oracle over all addresses, datasheet header-swap erratum ledger | [amd_am29526](amd_am29xxx/members/am29526/) |
| 1985 (Bipolar Microprocessor Logic and Interface Data Book, Order # 05404) | AMD Am29527 | 2,048 x 8 sine generator, LS byte of Q15 −sin(Aπ/2048); Am29526 core variant | [amd_am29527](amd_am29xxx/members/am29527/) |
| 1985 (Bipolar Microprocessor Logic and Interface Data Book, Order # 05404) | AMD Am29528 | 2,048 x 8 cosine generator, MS byte of Q15 −cos(Aπ/2048); Am29526 core variant | [amd_am29528](amd_am29xxx/members/am29528/) |
| 1985 (Bipolar Microprocessor Logic and Interface Data Book, Order # 05404) | AMD Am29529 | 2,048 x 8 cosine generator, LS byte of Q15 −cos(Aπ/2048); Am29526 core variant | [amd_am29529](amd_am29xxx/members/am29529/) |
| 1985* (Bipolar Microprocessor Logic and Interface Data Book, Order # 03567C; exact introduction date unestablished) | AMD Am29540 | programmable FFT address sequencer (2–65,536 points): radix-2/4, DIT/DIF, in-place/non-in-place, Bergland real-valued-input, coefficient and shading addresses, IT/FFT COMP and KNZ flags; Python oracle, closed-loop FFT lockstep, formal BMC/induction/cover | [amd_am29540](amd_am29xxx/members/am29540/) |
| 1987 (Am29332 Instruction Manual © 1987; datasheet Amendment 10, 1988) | AMD Am29332 | 32-bit non-cascadable ALU: 124-instruction set over byte-aligned and variable-field operands, 64-in/32-out funnel shifter, priority encoder, mask generator, modified-Booth multiply and nonrestoring divide steps over the Q register, two-cycle BCD arithmetic with nibble carries, interruptible 32-bit status register, byte parity and master/slave checking; all 124 opcodes against the manual's worked traces, independent arithmetic oracle, formal BMC/induction/cover | [amd_am29332](amd_am29xxx/members/am29332/) |
| 1986* (preliminary, September 1986) | AMD Am29434 | ECL 64 × 18 four-port dual-access register file; same documented function as the Am29334, shares its RTL and suite | [amd_am29434](amd_am29xxx/members/am29434/) |
| 1987 (announced 2 April 1987) | IBM PS/2 Display Adapter (ISA VGA) | ISA VGA card: VGA gate-array function (CRTC, sequencer, graphics and attribute controllers), 256 KB in four maps, 256 x 18-bit video DAC, 46E8h/POS 102h enable, BIOS ROM 10/27/86 at C0000h; matches an independent technical-reference model on directed, random and all 28 BIOS mode-table entries (22 against IBM's timing figures), and on the ROM's own POST and INT 10h mode 3/12h/13h executed in Unicorn, pixel for pixel; formal, mutation, synthesis | [ibm_vga](ibm_vga/) |
| 1987 | Intel 80387DX | IEEE 754 numeric processor extension (M1, architectural): the shared x87 controller as VARIANT 2 (SNaN/QNaN, unsupported formats, FUCOM, FPREM1, stack fault, 32-bit images) matches the host x87 bit-exactly on 4,140,084 differential cases; FSIN/FCOS/FSINCOS and full-range transcendentals within 8 ULP on 180,024 cases; 386 coprocessor bus planned | [intel_80387dx](intel_80387/intel_80387dx/) |
| 1979* | AMD Am2616 | Quad MIL-188C and RS-232C line driver; mark-forcing per-driver inhibits | [amd_am26xx/members/am2616](amd_am26xx/members/am2616//) |
| 1979* | AMD Am2617 | Quad RS-232C line receiver; guaranteed thresholds and per-receiver response control | [amd_am26xx/members/am2617](amd_am26xx/members/am2617//) |
| 1979* | AMD Am26L123 | Low-power dual retriggerable resettable monostable; selection-guide-to-26123 contract composition | [amd_am26xx/members/am26l123](amd_am26xx/members/am26l123//) |
| 1977* (board use) | Apple II revision-0 support packages | 4116 RAM, ROM, 2513, TTL/bus interfaces and analog support; package years vary | [apple_ii_chips](apple_ii_chips/) |
| By 1977* (preliminary datasheet; launch unconfirmed) | MOS Technology 6522 VIA | Ports, input latches, handshake, timers and eight serial modes; sampled contract verified, NMOS timing open | [mos_6522](mos_6522/) |
| 1977* | Intel 8273 | HDLC/SDLC serial protocol controller; framing, NRZI, CRC, DMA and loop relay | [intel_8273](intel_8273/) |
| 1977* | Intel 8275 | DMA-fed programmable CRT controller; raster, attributes, cursor and light pen | [intel_8275](intel_8275/) |
| 1977* | Intel 8279 / 8279-5 | Programmable keyboard/display interface | [intel_8279](intel_8279/) |
| By 1978* (exact year unknown) | AMD Am2903 | Enhanced four-bit processor slice; expandable native RAM, multiply/divide/normalize, parity and sign extension | [amd_am2903](amd_am29xx/amd_am2903//) |
| By 1978* (advance information; exact launch year unknown) | AMD Am2904 | Micro/machine status registers, conditional tests, carry and shift control | [amd_am2904](amd_am29xx/amd_am2904//) |
| By 1978* (exact year unknown) | AMD Am2910 | Twelve-bit microprogram controller; five-level stack, loop counter and sixteen instructions | [amd_am2910](amd_am29xx/amd_am2910//) |
| By 1978* (exact year unknown) | AMD Am2913 | Eight-input priority interrupt expander with five output gates | [amd_am2913](amd_am29xx/amd_am2913//) |
| By 1978* (exact year unknown) | AMD Am2914 | Eight-level vectored interrupt controller; pulse capture, masks, thresholds and cascade | [amd_am2914](amd_am29xx/amd_am2914//) |
| By 1978* (exact year unknown) | AMD Am2918 | Quad D register with continuous Q and three-state Y outputs | [amd_am2918](amd_am29xx/amd_am2918//) |
| By 1978* (public announcement; exact shipment unknown) | AMD Am9517 | Four-channel multimode DMA, memory copy/fill and cascade expansion | [amd_am9517](amd_am9517/) |
| 1980 | AMD Am9518 | NBS/DES data ciphering processor; ECB/CBC/8-bit-CFB, master/slave/key ports, E/D/master key registers, IV registers and per-byte key parity | [amd_am9518](amd_am9518/) |
| 1978 | Intel 8086 | 16-bit microprocessor; complete documented ISA and native digital BIU with independent physical-chip tests | [intel_8086](intel_8086_8088/intel_8086/) |
| 1979 | Intel 8088 | 8-bit-bus 16-bit microprocessor; shared 8086 execution unit behind a four-byte byte-fetch BIU with independent physical-8088 tests | [intel_8088](intel_8086_8088/intel_8088/) |
| 1978 | Motorola MC6809 | 8-bit microprocessor; full documented ISA (pages 1/2/3, indexed postbyte indirection, TFR/EXG, MUL, long branches, FIRQ/CWAI/SYNC) passing the hardware-validated reyco2000 functional and interrupt suites; formal bmc/prove/cover | [motorola_6809](motorola_6809/) |
| 1979 (September announcement) | Motorola MC68000 | Work in progress: 16/32-bit processor; verification harness complete (SingleStepTests 680x0 suite, 1,000,060 single-instruction vectors) and RTL skeleton lint/synthesis clean; instruction classes land incrementally against the vectors | [motorola_68000](motorola_68000/) |
| 1979* (family) | Intel 8237 / 8237A | Four-channel programmable DMA controller; original IBM PC BIOS integration | [intel_8237](intel_8237/) |
| 1980 | Intel 8087 | Architectural numeric coprocessor core; 80-bit stack, original ESC instructions and transactional memory interface | [intel_8087](intel_8087/) |
| 1980* / 1982* | Intel 8272 / 8272A | Four-drive decoded-media floppy controller; FM/MFM/CRC helpers and original IBM PC BIOS/DMA regression | [intel_8272](intel_8272/) |
| By 1981* (data-book evidence; launch unconfirmed) | Motorola MC146818 | Real-time clock plus 64-byte CMOS RAM (the IBM PC AT RT/CMOS): BCD/binary calendar with leap years and daylight saving, alarm with don't-care codes, periodic interrupt/SQW, update cycle, RESET/PS pins, multiplexed Motorola bus; data-sheet reference model in lockstep (directed, 32 random seeds), IBM AT BIOS port 70h/71h sequences, formal, mutation check and synthesis | [motorola_mc146818](motorola_mc146818/) |
| 1982 | Intel 80286 | Work in progress: 24-bit CPU core with real and protected mode, physical-capture and PCE-286 oracle replays and IBM AT BIOS runs; see its README for what remains open | [intel_80286](intel_80286/) |
| By 1982* (catalog evidence; launch year unconfirmed) | MOS Technology 6532 RIOT | 128-byte RAM, two eight-bit ports, interval timer and PA7 edge interrupts | [mos_6532](mos_6532/) |
| 1982* (fitted to the 1982 Commodore 64; chip launch unconfirmed) | Commodore 906114-01 PLA (82S100) | C64 address decoder: RAM/ROM/I/O/color-RAM/cartridge selects for CPU and VIC cycles; all 65,536 input words checked against unchanged VICE memory tables, formal, nine mutants, synthesis; boots the original C64 ROMs cycle-exact against VICE | [commodore_906114](commodore_906114/) |
| 1983 | Apple IIe MMU (341-0266) | Firmware-validated memory mapper: main/aux/bank-switched RAM selection, soft switches, ROM decode and multiplexed DRAM address | [apple_iie_mmu](apple_iie_mmu/) |
| 1983 | Apple IIe IOU (341-0267) | Firmware-validated video machine: read/write video switches, display scanner and interleaved display-address fold, video-mode soft switches, keyboard strobe/auto-repeat, annunciator/speaker/cassette outputs | [apple_iie_iou](apple_iie_iou/) |
| 1983 | Apple IIe timing PAL (PAL16R8) | Apple-programmed timing generator: Ï†0/Ï†1 CPU clocks, asymmetric Q3 strobe, PRAS'/PCAS' DRAM strobes with CAS gating, LDPS' video load and the 7 MHz dot clock | [apple_iie_pal](apple_iie_pal/) |
| 1983 | Ricoh RP2A03 / RP2A07 | NES CPU: native NMOS 6502 with decimal disabled, APU (pulse, triangle, noise, DMC, frame sequencer), OAM/DMC DMA, controller I/O; NTSC and PAL; independent CPU vectors, nestest and blargg test ROMs | [ricoh_2a03](ricoh_2a03/) |
| 1983 | Ricoh RP2C02 / RP2C07 | NES PPU: dot-level background pipeline, sprite evaluation with the overflow bug, sprite-0 hit, scroll registers, vblank/NMI races; NTSC and PAL; reference-renderer frame compare and blargg PPU test ROMs | [ricoh_2c02](ricoh_2c02/) |
| By February 1983* (data sheet; 1982 launch unconfirmed) | Intel 80287 | 80286 numeric processor extension (M1, architectural): the shared x87 controller as VARIANT 1 with FSETPM protected-mode pointers, FSTSW AX, ERROR# reporting and no-op FENI/FDISI; 246,934 checks including the host-x87 arithmetic oracle and Intel ARRSUM software; native PEREQ/PEACK# interface planned | [intel_80287](intel_80287/) |
| By 1983* (keyboard-controller ROM dated 1983; launch unconfirmed) | Intel 8042 (UPI-42) | Universal Peripheral Interface microcontroller (MCS-48 family): 2K ROM, 128-byte RAM, timer, ports and host data/status buffers; core matches an independent manual-derived model on directed, random and IBM PC AT keyboard-controller firmware runs; formal proof and synthesis; the IBM 1503033 ROM is only partly public | [intel_8042](intel_mcs48/intel_8042/) |
| By 1983* (dated manufacturer description; launch unconfirmed) | MOS Technology 6560 / 6561 VIC | VIC-20 video/sound; complete digital chip (registers, PAL/NTSC raster/interlace, fetch/pixels, light pen, sound) matches MAME per clock and boots original VIC-20 firmware; analog outputs/POT conversion and physical validation pending | [mos_6560](mos_6560/) |
| By 1983* (dated manufacturer description; launch unconfirmed) | MOS Technology 6567 / 6569 VIC-II | C64 video controller; dot-level digital chip for 6569, 6567R8, 6567R56A, 8565 and 8562 matches MAME per fetch, bus cycle and pixel; original C64 software and physical validation pending | [mos_6567](mos_6567/) |
| By 1983* (dated manufacturer description; launch unconfirmed) | MOS Technology 6581 / 8580 SID | C64 sound; digital core (oscillators, noise, envelopes, sync/ring, OSC3/ENV3/POT, bus latch) matches reSIDfp per clock for both models; analog DAC/filter stage and original software pending | [mos_6581](mos_6581/) |
| 1983 | Apple IIe MMU (341-0266) | Full-custom memory mapper: main/aux/bank-switched RAM selection, soft switches, ROM decode and multiplexed DRAM address | [apple_iie_mmu](apple_iie_mmu/) |
| 1983 | Apple IIe IOU (341-0267) | Full-custom video machine: display scanner and interleaved display-address fold, video-mode soft switches, keyboard strobe/auto-repeat, annunciator/speaker/cassette outputs | [apple_iie_iou](apple_iie_iou/) |
| 1983 | Apple IIe timing PAL (PAL16R8) | Apple-programmed timing generator: φ0/φ1 CPU clocks, asymmetric Q3 strobe, PRAS'/PCAS' DRAM strobes with CAS gating, LDPS' video load and the 7 MHz dot clock | [apple_iie_pal](apple_iie_pal/) |
| 1985 (October) | Intel 80386DX | Work in progress: 32-bit CPU core with real, protected (including task switching), paged and V86 operation, debug breakpoints and single step, and LOADALL. The 32-bit bus unit supports BS16# and NA#, and an 80387 is driven through the native protocol (PEREQ, BUSY#, ERROR#, #MF); a prefetch queue pipelines code reads across transactions. 1,758,690 of 1,758,699 physical-386EX real-mode captures replay (9 waived, 0 open). DOS, JEMM386, DPMI, Lua (80387), #MF and debug (ring 0, ring 3, V86) software runs in lockstep against a Bochs trace: 537.7M instructions over 17 scenarios, 0 mismatches | [intel_80386dx](intel_80386/intel_80386dx/) |
| By 1986* (bibliographic evidence; launch unconfirmed) | MOS Technology 8520 CIA | Amiga peripheral controller: 6526 core with binary 24-bit TOD event counter and 8520 timer/interrupt timing; matches MAME except nine classified residuals; Amiga software pending | [mos_8520](mos_8520/) |
| 1984 (announced 10 September 1984) | IBM Enhanced Graphics Adapter (EGA) | ISA display card and its five LSI devices (CRTC, sequencer, two graphics controllers, attribute controller), 256 KB planes, BIOS ROM 6277356 at C0000h; matches an independent technical-reference model on directed, random, all 23 BIOS mode-table entries and BIOS font-load/mode-set replays (modes 3, 3*, 7) pixel for pixel; formal, mutation, synthesis | [ibm_ega](ibm_ega/) |
| 1984 | Philips SAA1099 | 6-voice stereo Programmable Sound Generator (C/MS / Game Blaster / SB 1.0): 6 tone channels, 2 LFSR noise generators, 2 hardware envelope generators; 1,200-sample stereo lockstep vs independent oracle, formal bmc/prove/cover, Yosys synthesis | [philips_saa1099](philips_saa1099/) |
| 1984 | WDC W65C816S | 16-bit 6502 extension: run-time 8/16-bit registers, relocatable direct page, 24-bit banks, block moves, emulation mode; every bus cycle matches SingleStepTests (5.08 million records) | [wdc_65c816](wdc_65c816/) |
| 1985* (advanced information; final datasheet December 1987) | AMD Am29331 | 16-bit microprogram sequencer: 64 high-level instructions, 33-deep stack with modulo-64 pointer, interrupts with automatic return push, FC/C̄IN traps, breakpoint comparator and master/slave ERROR checking; all 64 opcodes against AMD Tables 1/2, Figure 3/4–7 flows, formal BMC/PDR/cover | [amd_am29331](amd_am29xxx/members/am29331/) |
| 1985* (advanced information) | AMD Am29323 | 32 × 32 multiplier with 67-bit accumulator: PASS/ACCUMULATE/SHIFT-AND-ACCUMULATE, dual input registers, format adjust and rounding, mixed TC/unsigned modes, byte parity and master/slave checking; FA-slice geometry from the format figures, formal BMC/PDR/cover | [amd_am29323](amd_am29xxx/members/am29323/) |
| 1985* (advanced information; full datasheet in the 1988 data book) | AMD Am29325 | 32-bit ECL floating-point processor: eight operations (R±S, R×S, 2−S, INT↔FP, IEEE↔DEC) over IEEE and DEC formats, four rounding modes with the DEC ties-to-larger-magnitude rule, six status flags with flush-to-zero and saturation bounds, projective/affine infinity modes, three I/O datapath modes with falling-edge holding registers; oracle check-table of the manual's worked examples plus independent float verification, 16,389-vector lockstep, formal BMC depth 20/cover | [amd_am29325](amd_am29xxx/members/am29325/) |
| 1985* (advanced information; final datasheet Amendment 10, 1988) | AMD Am29334 | 64 × 18 dual-access four-port register file: per-byte write enables, on-chip read/write address multiplexer with read-during-write transparency, transparent output latches, three-state ports; asynchronous latch-based model, formal BMC/PDR/cover | [amd_am29334](amd_am29xxx/members/am29334/) |
| 1985 (introduced 1 November 1985) | Xilinx XC2064 | First FPGA (Logic Cell Array), complete chip: configuration controller in all five modes with length-count start-up and daisy chain, 160 x 71 configuration memory, 64 CLBs, 58 IOBs and the programmable interconnect (switch matrices, PIPs, Long Lines, direct connections, GCLK/ACLK buffers) configured from it; XACT TEST1 loads bit-exactly, decodes and routes in agreement with its XACT design, ten XACT bitstreams resolve all 442 interconnect sinks as an independent reference does, and placed-and-routed designs run correctly from the pins | [xc2064](xilinx_xc2000/xc2064/) |
| 1985 | Yamaha YM3812 (OPL2) | 9-channel / 18-operator 2-op FM synthesizer and companion YM3014B floating-point DAC profile: 4 waveforms, dual timers (80/320 µs), AM/VIB LFOs, CSM, 5-voice rhythm percussion with 23-bit LFSR noise; 2,200-sample lockstep vs independent manual oracle, AdLib timer detection, formal bmc/prove/cover, Yosys synthesis | [yamaha_ym3812](yamaha_ym3812/) |
| 1985* (per ATI's 1988 README; earliest dated ATI file April 1986) | ATI Graphics Solution (CW16800-A, CW16800-B Plus, 18700 GS-SC) | ATI's first product line: ISA display card emulating MDA, Hercules, CGA and Plantronics ColorPlus, with ATI 640x200x16 (colour and 640x400 mono emulation) and 132-column text; one RTL with a VARIANT parameter for the three chips; register map recovered from ATI's GSDEMO1.C and MS.COM; 6845 CRTC, 64 KB VRAM; whole frames match an independent model in every mode of every variant, ATI's GSDEMO1 and MultiSwitch run on an 8086 and checked pixel for pixel; formal, mutation, synthesis | [ati/graphics_solution](ati/graphics_solution/) |
| 1988* (advance information) | AMD Am29338 | 32-bit byte queue: 128-byte parity ring FIFO, 1–4 bytes queued and 1–16 dequeued per cycle, BSW byte reorder, LSB-aligned output window, RXMIT retransmit, POS cascade quadrants and count statuses; lockstep oracle and formal BMC/PDR/cover | [amd_am29338](amd_am29xxx/members/am29338/) |
| 1987 (Publication # 08546 Rev B, June 1987) | AMD Am29337 | 16-bit cascadable bounds checker: two limit registers (active-HIGH ENL/ENU loads), signed/unsigned comparators, carry-relaxed CO_L/CO_U cascade semantics (Table 1), OOB = ¬(CO_L·CO_U) with the sixteen Table 2 region rows including the impossible combination; render-verified tables-as-contract oracle with a two-slice 32-bit cascade check against true comparisons, 31,032-comparison lockstep, formal BMC/induction/cover | [amd_am29337](amd_am29xxx/members/am29337/) |
| 1986* (advanced information) | AMD Am29520/29521 | multilevel pipeline registers: four 8-bit registers as a dual 2-level pipeline or single 4-level push-only stack, two-bit instruction (I=0 4-level push A1←D←A2←B1←B2, I=1 B-first-level load, I=2 A-first-level load, I=3 hold) with the '9520 move-vs-'9521 overwrite difference, S1/S0-multiplexed 8-bit three-state output; HSP9520/9521-Table-1-as-contract oracle, 3,037-vector lockstep per variant, formal BMC/induction/cover on both | [amd_am29520](amd_am29xxx/members/am29520/) |
| 1986* (advanced information; final CMOS datasheet January 1988) | AMD Am29509 | 12 x 12-bit multiplier/accumulator: 24-bit product zero-filled or sign-extended to the 27-bit accumulator (XTP+MSP+LSP), registered TC/RND/ACC/SUB-ADD control (CLKX|CLKY OR-gate clock), LOAD/ADD/SUBTRACT/PRELOAD functions, per-section dual-function LEx/OEx preload/output-enable pins on the bidirectional P ports; oracle check-table with exact integer verification, 4,132-vector lockstep, formal BMC/induction/cover | [amd_am29509](amd_am29xxx/members/am29509/) |
| 1986 (PRELIMINARY, 1986 Am29500 Family Handbook, Order # 03563C) | AMD Am29510 | 16 x 16-bit multiplier/accumulator: registered TC/RND/ACC/SUB-ADD, 35-bit accumulator (XTP+MSP+LSP) with LOAD/ADD/SUBTRACT/PRELOAD, accumulator − product subtract direction; exact-integer oracle, lockstep, formal BMC/induction/cover | [amd_am29510](amd_am29xxx/members/am29510/) |
| 1986 (Array Processing and DSP Handbook, Order # 07593A) | AMD Am29524 | dual 7-deep / single 14-deep 8-bit pipeline register with 16:1 output multiplexer (incl. Zero) and three-state OE#; shared parameterized core with Am29525, lockstep and formal BMC/induction/cover | [amd_am29524](amd_am29xxx/members/am29524/) |
| 1986 (Array Processing and DSP Handbook, Order # 07593A) | AMD Am29525 | dual 8-deep / single 16-deep 8-bit pipeline register exposing all 16 registers on the 16:1 output multiplexer; Am29524 core variant | [amd_am29525](amd_am29xxx/members/am29525/) |
| 1985 (Bipolar Microprocessor Logic and Interface Data Book, Order # 05404) | AMD Am29526 | 2,048 x 8 sine generator, MS byte of Q15 −sin(Aπ/2048) with E1#/E2/E3 three-state gating; independent math oracle over all addresses, datasheet header-swap erratum ledger | [amd_am29526](amd_am29xxx/members/am29526/) |
| 1985 (Bipolar Microprocessor Logic and Interface Data Book, Order # 05404) | AMD Am29527 | 2,048 x 8 sine generator, LS byte of Q15 −sin(Aπ/2048); Am29526 core variant | [amd_am29527](amd_am29xxx/members/am29527/) |
| 1985 (Bipolar Microprocessor Logic and Interface Data Book, Order # 05404) | AMD Am29528 | 2,048 x 8 cosine generator, MS byte of Q15 −cos(Aπ/2048); Am29526 core variant | [amd_am29528](amd_am29xxx/members/am29528/) |
| 1985 (Bipolar Microprocessor Logic and Interface Data Book, Order # 05404) | AMD Am29529 | 2,048 x 8 cosine generator, LS byte of Q15 −cos(Aπ/2048); Am29526 core variant | [amd_am29529](amd_am29xxx/members/am29529/) |
| 1985* (Bipolar Microprocessor Logic and Interface Data Book, Order # 03567C; exact introduction date unestablished) | AMD Am29540 | programmable FFT address sequencer (2–65,536 points): radix-2/4, DIT/DIF, in-place/non-in-place, Bergland real-valued-input, coefficient and shading addresses, IT/FFT COMP and KNZ flags; Python oracle, closed-loop FFT lockstep, formal BMC/induction/cover | [amd_am29540](amd_am29xxx/members/am29540/) |
| 1987 (Am29332 Instruction Manual © 1987; datasheet Amendment 10, 1988) | AMD Am29332 | 32-bit non-cascadable ALU: 124-instruction set over byte-aligned and variable-field operands, 64-in/32-out funnel shifter, priority encoder, mask generator, modified-Booth multiply and nonrestoring divide steps over the Q register, two-cycle BCD arithmetic with nibble carries, interruptible 32-bit status register, byte parity and master/slave checking; all 124 opcodes against the manual's worked traces, independent arithmetic oracle, formal BMC/induction/cover | [amd_am29332](amd_am29xxx/members/am29332/) |
| 1986* (preliminary, September 1986) | AMD Am29434 | ECL 64 × 18 four-port dual-access register file; same documented function as the Am29334, shares its RTL and suite | [amd_am29434](amd_am29xxx/members/am29434/) |
| 1987 (announced 2 April 1987) | IBM PS/2 Display Adapter (ISA VGA) | ISA VGA card: VGA gate-array function (CRTC, sequencer, graphics and attribute controllers), 256 KB in four maps, 256 x 18-bit video DAC, 46E8h/POS 102h enable, BIOS ROM 10/27/86 at C0000h; matches an independent technical-reference model on directed, random and all 28 BIOS mode-table entries (22 against IBM's timing figures), and on the ROM's own POST and INT 10h mode 3/12h/13h executed in Unicorn, pixel for pixel; formal, mutation, synthesis | [ibm_vga](ibm_vga/) |
| 1987 | AdLib Music Synthesizer Card | 8-bit ISA OPL2 sound card integrating `yamaha_ym3812`, 10-bit ISA I/O decode (`388h`–`389h`, `!AEN`), `OSC` 14.31818 MHz ÷ 4 divider, `RESET DRV` bridge, and YM3014B DAC outputs; ISA isolation, DOS AdLib detection, 2,200-sample lockstep vs oracle, formal bmc/prove/cover, Yosys synthesis | [adlib_msc](adlib_msc/) |
| 1987 | Intel 80387DX | IEEE 754 numeric processor extension (M1, architectural): the shared x87 controller as VARIANT 2 (SNaN/QNaN, unsupported formats, FUCOM, FPREM1, stack fault, 32-bit images) matches the host x87 bit-exactly on 4,140,084 differential cases; FSIN/FCOS/FSINCOS and full-range transcendentals within 8 ULP on 180,024 cases; 386 coprocessor bus planned | [intel_80387dx](intel_80387/intel_80387dx/) |
| 1988 | Intel 80386SX | Work in progress: the shared 386 core behind the 16-bit bus unit and 24-bit address; DOS, protected-mode, 80387 and debug software run at the pins in lockstep against a Bochs trace, with the native 387 protocol and cross-transaction pipelining | [intel_80386sx](intel_80386/intel_80386sx/) |
| By November 1988* (data sheet 240225-002) | Intel 80387SX | Implemented: the 80387 architecture behind the 16-bit 386SX coprocessor bus; lockstep-verified through the 386SX pins (80.6M instructions, 0 mismatches) | [intel_80387sx](intel_80387/intel_80387sx/) |
| 1988* (advance information, 1988 Data Book) | AMD Am29C325 | CMOS 32-bit floating-point processor: pin- and function-compatible low-power CMOS counterpart of the Am29325; shares `am29325` RTL and verification suite | [amd_am29c325](amd_am29xxx/members/am29c325/) |
| 1987 (Publication # 09418 Rev B, November 1987) | AMD Am29C327 | CMOS double-precision floating-point processor: IEEE SP/DP (gradual underflow/TRP/SU/SAT), DEC F/D/G, IBM SP/DP, 32/64-bit integer, 8×65-bit RF, 3-input `(P*Q)+T` ALU, 8 bus modes with dual-edge RT/ST, 1/2-stage pipelined MAC, FSEL, master/slave checking; 50k ALU diff + 17,314 half-cycle lockstep, formal BMC/induction/cover, Yosys synthesis | [amd_am29c327](amd_am29xxx/members/am29c327/) |
| 1988 (Publication # 09288 Rev C, January 1988) | AMD Am29C332 | CMOS 32-bit non-cascadable ALU: pin- and function-compatible low-power CMOS counterpart of the Am29332; shares `am29332` RTL and verification suite | [amd_am29c332](amd_am29xxx/members/am29c332/) |
| 1987 (Publication # 08786 Rev B, December 1987) | AMD Am29C334 | CMOS 64 × 18 four-port dual-access register file: Non-Pipelined (`PIPE=1`) Am29334 mode plus Pipelined (`PIPE=0`) CLKA/CLKB edge-clocked mode with per-byte forwarding comparators over LVT RAM; 38,719-case lockstep, formal BMC/induction/cover, Yosys synthesis | [amd_am29c334](amd_am29xxx/members/am29c334/) |
| 1987* (*Am29000 User's Manual* © 1987; Data Sheet Rev. C Amendment 0, November 1989) | AMD Am29000 | 32-bit three-bus Streamlined Instruction Processor (29K RISC): four-stage pipeline, 192×32 banked GPR file, 64-entry 2-way MMU/TLB, 512-byte BTC, simple/pipelined/burst channels, `BREQ_n`/`BGRT_n`/`BINV_n`/`LOCK_n`, coprocessor port, programmable timer, interrupts/traps/`WARN_n`, `CNTL` debug/test & `MSERR_n`; four-stage oracle/nanochess/1997 G11 boot ROM simulation, formal BMC/induction/cover, Yosys synthesis | [amd_am29000](amd_am29xxx/members/am29000/) |
| 1993* (Pub. # 09075 Rev. E, Feb 1993) | AMD Am29005 | Cost-reduced 32-bit three-bus 29K RISC processor: Am29000 core without MMU/TLB or BTC (`mpgm_o` forced `00`); 4-stage oracle + 1997 G11 boot ROM simulation PASS, SBY bmc/prove/cover PASS, Yosys synthesis clean | [amd_am29005](amd_am29xxx/members/am29005/) |
| 1991* (29K Programming Guide; Pub. # 18150 Rev. A, Aug 1993) | AMD Am29030 | Two-bus 32-bit 29K RISC processor: 8 KB 2-way synchronous-SRAM instruction cache, 8/16/32-bit dynamic bus sizing, IEEE 1149.1 JTAG (`IDCODE=0x00029030`); 3-stage oracle + cache benchmark + G11 boot ROM PASS, SBY PASS, Yosys synthesis clean | [amd_am29030](amd_am29xxx/members/am29030/) |
| 1991* (29K Programming Guide; Pub. # 18150 Rev. A, Aug 1993) | AMD Am29035 | Two-bus 32-bit 29K RISC processor: 4 KB direct-mapped instruction cache (`CFG.PRL=0x60`), 8/16/32-bit bus sizing, IEEE 1149.1 JTAG (`IDCODE=0x00029035`); 3-stage oracle + cache benchmark + G11 boot ROM PASS, SBY PASS, Yosys synthesis clean | [amd_am29035](amd_am29xxx/members/am29035/) |
| 1995* (Pub. # 18459 Rev. B, Jun 1995) | AMD Am29040 | Two-bus 32-bit 29K RISC processor: 8 KB 2-way I-cache, 4 KB 2-way write-through D-cache, single-cycle 32×32 hardware multiplier (`MULTIPLY`/`MULTIPLU`/`MULTM`/`MULTMU`), IEEE 1149.1 JTAG (`IDCODE=0x00029040`); oracle + cache/mul + G11 boot ROM PASS, SBY PASS, Yosys synthesis clean | [amd_am29040](amd_am29xxx/members/am29040/) |
| 1991* (*Am29050 User's Manual* © 1991; Pub. # 15039 Rev. B, Dec 1994) | AMD Am29050 | Superscalar-ready 32-bit 29K RISC processor with on-chip IEEE-754 SP/DP FPU (4×64-bit accumulators, `FMAC`/`FDIV`/`SQRT`), 1 KB BTC, RMU0/1, Monitor Mode (`RSN`/`SPC0..2`), instruction breakpoints (`IBA0..1`/`IBC0..1`) and CC accumulator; 957/957 FPU unit + 4-stage CPU/FPU/G11 boot ROM PASS, SBY PASS, Yosys synthesis clean | [amd_am29050](amd_am29xxx/members/am29050/) |
| 1992* (Pub. # 16361 Rev. C) | AMD Am29200 | 32-bit 29K RISC microcontroller: ROM/DRAM/PIA chip-selects, 2-channel DMA, 16-bit PIO, Centronics parallel port, serial port, video serializer/deserializer, interrupt controller, IEEE 1149.1 JTAG (`IDCODE=0x00029200`); oracle + peripheral/JTAG + G11 boot ROM PASS, SBY PASS, Yosys synthesis clean | [amd_am29200](amd_am29xxx/members/am29200/) |
| 1995* (Pub. # 19716 Rev. A, Mar 1995) | AMD Am29202 | 32-bit 29K RISC microcontroller: IEEE Std 1284-1994 parallel port (Compatibility/Nibble/Byte/ECP), 12-bit PIO, 2-port PIA, 2-channel DMA, ROM/DRAM/Serial/Video, JTAG (`IDCODE=0x00029202`); oracle + IEEE-1284/JTAG + G11 boot ROM PASS, SBY PASS, Yosys synthesis clean | [amd_am29202](amd_am29xxx/members/am29202/) |
| 1992* (Pub. # 16361 Rev. C) | AMD Am29205 | 16-bit external-bus 29K RISC microcontroller: 8-bit PIO, 2 PIA chip-selects, ROM/DRAM/2-ch DMA/Parallel/Serial/Video, JTAG (`IDCODE=0x00029205`); oracle + peripheral/JTAG + G11 boot ROM PASS, SBY PASS, Yosys synthesis clean | [amd_am29205](amd_am29xxx/members/am29205/) |
| 1994* (Pub. # 20068 Rev. A, May 1997) | AMD Am29240 | High-integration 29K RISC microcontroller: 4 KB I-cache, write-through D-cache, 32×32 HW multiplier, MMU/TLB, 4-channel DMA, Video interface, ROM/DRAM/PIA/PIO/Parallel/Serial, JTAG (`IDCODE=0x00029240`); oracle + cache/mul/peripheral + G11 boot ROM PASS, SBY PASS, Yosys synthesis clean | [amd_am29240](amd_am29xxx/members/am29240/) |
| 1994* (Pub. # 20068 Rev. A, May 1997) | AMD Am29243 | 29K RISC microcontroller without Video interface: 4 KB I-cache, D-cache, 32×32 HW multiplier, MMU/TLB, 4-channel DMA, JTAG (`IDCODE=0x00029243`); oracle + cache/mul/peripheral + G11 boot ROM PASS, SBY PASS, Yosys synthesis clean | [amd_am29243](amd_am29xxx/members/am29243/) |
| 1994* (Pub. # 20068 Rev. A, May 1997) | AMD Am29245 | Cost-reduced 29K RISC microcontroller: 4 KB I-cache, MMU/TLB, 2-channel DMA, Video interface (no D-cache, no HW multiplier), JTAG (`IDCODE=0x00029245`); oracle + peripheral/JTAG + G11 boot ROM PASS, SBY PASS, Yosys synthesis clean | [amd_am29245](amd_am29xxx/members/am29245/) |
| 1986* (preliminary, September 1986) | AMD Am29434 | ECL 64 × 18 four-port dual-access register file; same documented function as the Am29334, shares its RTL and suite | [amd_am29434](amd_am29xxx/members/am29434/) |
| 1987 (announced 2 April 1987) | IBM PS/2 Display Adapter (ISA VGA) | ISA VGA card: VGA gate-array function (CRTC, sequencer, graphics and attribute controllers), 256 KB in four maps, 256 x 18-bit video DAC, 46E8h/POS 102h enable, BIOS ROM 10/27/86 at C0000h; matches an independent technical-reference model on directed, random and all 28 BIOS mode-table entries (22 against IBM's timing figures), and on the ROM's own POST and INT 10h mode 3/12h/13h executed in Unicorn, pixel for pixel; formal, mutation, synthesis | [ibm_vga](ibm_vga/) |
| 1989 | Roland LAPC-I | 8-bit ISA MIDI & LA audio card combining `roland_mpu401` (Intelligent & UART modes, `330h`/`331h`, IRQ) and `roland_la32` (32-partial LA synth, MT-32/CM-32L SysEx + LCD buffer, 4-mode digital reverb, external PCM ROM port); Verilator lint/sim, formal bmc/prove/cover, Yosys synthesis | [roland_lapc_i](roland_lapc_i/) |
| 1989–1992 | Creative Sound Blaster Family (1.0+C/MS, 2.0, Pro 2, 16) | Parameterized ISA sound card family combining sb_dsp (v1.05/2.01/3.02/4.05, 8/16-bit DMA, IRQ), sb_mixer (CT1345/CT1745), yamaha_ym3812/yamaha_ymf262, and dual philips_saa1099; all 4 profiles verified with Verilator lint/sim, formal bmc/prove/cover, Yosys synthesis | [sound_blaster](sound_blaster/) |
| 1990 | Ricoh 5A22 (S-CPU) | SNES CPU: 65C816 core with 6/8/12-clock memory cycles, DRAM refresh, 8-channel DMA/HDMA, H/V IRQ/NMI, multiplier/divider, auto-joypad; Peter Lemon CPU, bank and HDMA test ROMs | [ricoh_5a22](ricoh_5a22/) |
| 1990 | Ricoh 5C77 (S-PPU1) | SNES picture unit 1: VRAM/OAM, modes 0–7, offset-per-tile, Mode 7 and multiplier, sprites with overflow flags, high resolution, interlace, mosaic; matched against test-ROM screenshots | [ricoh_5c77](ricoh_5c77/) |
| 1990 | Ricoh 5C78 (S-PPU2) | SNES picture unit 2: NTSC/PAL timing, CGRAM, windows, priority, colour math, brightness, H/V latches; matched against test-ROM screenshots | [ricoh_5c78](ricoh_5c78/) |
| 1990 | Sony SPC700 | SNES sound CPU core: 6502-like ISA with YA pair, MUL/DIV, bit operations and TCALL; every bus cycle matches SingleStepTests | [sony_spc700](sony_spc700/) |
| 1990 | Sony S-SMP | SNES sound CPU chip: SPC700 core, IPL boot ROM interface, four CPU ports, three timers, DSP register window; Peter Lemon SPC700 test ROMs | [sony_s_smp](sony_s_smp/) |
| 1990 | Sony S-DSP | SNES sound generator: eight BRR voices, gaussian interpolation, ADSR/GAIN, noise, pitch modulation, FIR echo on a 32-phase schedule; registers, samples and echo RAM match blargg's SPC_DSP phase by phase | [sony_s_dsp](sony_s_dsp/) |
| 1991 | Yamaha YMF262 (OPL3) | Stereo 18-channel / 36-operator FM synthesizer and YAC512 DAC profile: 6 four-operator channel pairs (all 4 algorithms), 8 waveforms, CHA/CHB stereo panning, OPL2 backward compatibility; 1,500-sample lockstep vs independent oracle, formal bmc/prove/cover, Yosys synthesis | [yamaha_ymf262](yamaha_ymf262/) |

## Date provenance notes

A year marked with an asterisk (`*`) is the earliest located dated documentation or announcement, not a claim of an exact commercial launch date; availability may have preceded or followed that document, and the uncertainty is retained rather than guessed. The notes below record the sources behind each index date and are grouped by company and chip series.

### AMD â€” Am9300
### MOS — 6522, 6530, 6532 and reconstruction series

The 6522 entry uses a **by 1977** bound from the [November 1977 MOS preliminary datasheet](https://www.6502.org/documents/datasheets/mos/mos_6522_preliminary_nov_1977.pdf), not an exact shipment date. See the [VIA history and unresolved timing discrepancies](mos_6522/README.md).

The 6530 entry uses **by 1976** from the manufacturer's [August 1976 KIM-1 User Manual](https://bitsavers.org/components/mosTechnology/kim-1/6500-15B_KIM-1_Users_Manual_197608.pdf). Its October 1975 firmware revision does not establish an exact chip launch date; see the [RRIOT history and mask-specific reconstruction](mos_6530/README.md).

The 6532 year is an availability bound from the [1982 MOS Data Catalog](https://bitsavers.trailing-edge.com/components/mosTechnology/_dataBooks/1982_MOS_Technology_Data_Catalog.pdf), not a claim that it launched in 1982. The archived datasheet is assigned 1976 by a secondary catalog, but the date is not established on the scan; see the [chip history](mos_6532/README.md). The requested sequential chip reconstructions followed by Atari 2600, Commodore 64, NES and Super Nintendo are tracked in the [MOS series ledger](../plans/mos_historical_series.md).

The 6560/6561, 6567/6569 and 6581 entries are bounded by later printings of Commodore manuals that are explicitly dated 1983 (the VIC-20 Programmer's Reference Guide sixth printing and the C64 Programmer's Reference Guide eighth printing); no earlier dated primary document was located, and the 6569 and 8580 revisions are not dated by them. See each chip README.

### ATI — Graphics Solution

The Graphics Solution year comes from ATI's own diskette README (2 August 1988), which refers to "the introduction of the GRAPHICS SOLUTION in 1985"; secondary histories often give 1986, and the earliest dated ATI file that programs the card is `GSDEMO1.C` (14 April 1986). No dated 1985 announcement was located; see the [Graphics Solution README](ati/graphics_solution/README.md).

### IBM — Enhanced Graphics Adapter

The EGA year is the date of IBM announcement letter ENUS184-114 (10 September 1984); InfoWorld reported the product on 8 October 1984. The modeled technical reference is dated August 2, 1984 and its BIOS ROM 9/13/84. The month of first shipment is not established; see the [EGA README](ibm_ega/README.md).

The PS/2 Display Adapter year is the date of IBM announcement letter ENUS187-054 (2 April 1987, the PS/2 announcement), located through a secondary citation; its BIOS ROM is dated 10/27/86. The month of first shipment is not established; see the [VGA README](ibm_vga/README.md).

### AMD — Am9300

The AMD Am9300 entry uses **1970*** for commercial availability, separating it from first working silicon in **1969**. First-person and AMD-sourced accounts differ on the exact first-shipment milestone; see the [chip history and source discussion](amd_am9300/README.md). The ongoing [historical AMD series ledger](../plans/amd_historical_series.md) records the remaining requested designs and their actual completion state.

### AMD — Am9511 and Am9512

The Am9511 and Am9512 introduction years follow AMD's May 1981 *Am9511A/Am9512
Floating Point Processor Manual*, which dates the Am9511 to 1977 and the Am9512
to 1979. No exact launch month is asserted. *Electronics* described the Am9512
in July 1979; see the [Am9512 overview](amd_am9512/README.md).

### AMD — Am29300 and the Am29xxx series card

The Am29331 entry uses **1985*** for the advanced-information datasheet in the
[1985 Am29300 Family Handbook](https://bitsavers.trailing-edge.com/components/amd/bitslice/1985_AM29300_Family_Handbook.pdf),
with the final production datasheet dated December 1987 (Issue 05729E/0) in the
[1988 Am29C300/29300 Data Book](https://bitsavers.trailing-edge.com/components/amd/bitslice/1988_AMD_32-Bit_Microprogrammable_Products_Am29C300_29300_Data_Book.pdf).
No exact first-shipment month is asserted; the Am29331A speed grade is a later
ordering option. The Am29000 entry uses **1987*** from the copyright of the
*Am29000 Streamlined Instruction Processor User's Manual* (© 1987 Advanced Micro
Devices), paired with Publication # 09075 Rev. C Amendment 0 (November 1989) in
the 1990 *AMD 29K Family Data Book* as the primary datasheet contract; no exact
first-shipment month is asserted.

| Year | Chip | Summary | Link |
| --- | --- | --- | --- |
| 1987* (*Am29000 User's Manual* © 1987; Data Sheet Rev. C, Nov 1989) | AMD Am29000 | 32-bit three-bus 29K RISC processor: 4-stage pipeline, 192 GPRs, 64-entry TLB, 512B BTC, channel protocols, timer/traps/interrupts/`WARN_n`; 4-stage oracle + `nanochess/Am29000` + 1997 G11 boot ROM simulation PASS, SBY formal PASS, Yosys synthesis clean | [amd_am29000](amd_am29xxx/members/am29000/) |
| 1989 (Publication # 09114 Rev. C Amendment /0, October 1989) | AMD Am29027 | Floating-point accelerator for the 29K buses: 57 arithmetic/logic instructions over IEEE SP/DP, DEC D/G and IBM H/D plus 32/64-bit integers, input sign-change blocks and output sign block, on-chip constants, flow-through and 4-stage pipelined timing, save state, master/slave compare; exact-rational ALU differential 250k+ randomized-sign cases clean (600k+ total), 2740-case bus lockstep TEST PASSED | [amd_am29027](amd_am29xxx/members/am29027/) |
| 1989 (Intel data sheet) | Intel i486 DX | Five-stage Intel pipeline with x87, protected-mode paging, and Linux and Windows 3.1 boot regressions | [intel_80486dx](intel_80486dx/) |
| 1991 (Intel annual report) | Intel i486SX | 486 integer core and 8 KiB write-through cache with software x87 emulation | [intel_80486sx](intel_i486/intel_80486sx/) |
| 1993 (Intel 243326-001 p. 4, note 4) | Intel Pentium P5 | Original 60/66 MHz part: dual-issue pipelines, split 8 KiB caches, branch prediction, x87, 64-bit bus; optional local APIC of later parts | [intel_pentium](intel_pentium/p5/) |
| 1993 (AMD annual filing) | AMD Am486DX | Original single-clock 486 with an 8 KiB write-through cache and integrated x87 | [amd_am486dx](amd_am486/amd_am486dx/) |
| 1995 (*Microprocessor Report*, Nov 13, 1995) | AMD Am5x86 | Clock-quadrupled 486-class processor with a 16 KB MESI write-back cache, System Management Mode, Stop Grant and CPUID; boots Linux 1.2.13 and runs Doom and Quake | [amd_am5x86](amd_am5x86/amd_am5x86/) |
| 1995 (*Microprocessor Report*, Nov 13, 1995) | Intel Pentium Pro | Twelve-stage out-of-order x86 CPU with integer and x87 execution, paging, task switching, APIC, 256 or 512 KiB L2 and a transaction-level bus | [Pentium Pro](intel_p6/pentium_pro/) |
| 1996 | 3dfx Voodoo Graphics (SST-1) card | PCI target, posted writes, dual 64-bit EDO interfaces, gamma correction and digital scanout | [3dfx_voodoo_graphics](3dfx_voodoo_graphics/) |
| 1996 | 3dfx Voodoo Graphics (SST-1) FBI | Frame Buffer Interface for the PCI 3D accelerator. Interpolated triangles, depth, fog, alpha blending and RGB565 dithering | [3dfx_voodoo_graphics/fbi](3dfx_voodoo_graphics/fbi/) |
| 1996 | 3dfx Voodoo Graphics (SST-1) TMU | Perspective texture mapping, mip addressing, format conversion and filtering | [3dfx_voodoo_graphics/tmu](3dfx_voodoo_graphics/tmu/) |
| 1996 (*Microprocessor Report*, Mar 25, 1996) | AMD K5 (AMD-K5, 5K86) | Four-way superscalar out-of-order x86 with a 16-entry reorder buffer, predecoded 16 KB instruction and 8 KB MESI data caches, pipelined x87 and the Pentium-compatible 64-bit bus; Models 0 to 3 | [amd_k5](amd_k5/amd_k5/) |
| 1997 (AMD data sheet 20695) | AMD K6 (Models 6 and 7) | Out-of-order x86 from NexGen's Nx686: 24-operation scheduler, six issues per clock, 32+32 KB sectored caches, MMX, Socket 7 bus. **In progress: the instruction decoder, the integer core, the caches, the bus unit, the microcode with real, protected and V86 mode, SMM, debugging, the floating-point unit, MMX, branch prediction, Model 7, the self-test, boundary scan, clock control and the top module exist, and Doom and Quake run on it** | [amd_k6](amd_k6/amd_k6/) |
| 1998 (launched May 28, 1998; AMD, Hot Chips 10) | AMD K6-2 (Model 8) | The K6 with 3DNow! floating-point SIMD: two MMX units, a shared 3DNow! ALU and multiplier, 100-MHz Super7 bus; steppings 0 to 7, and 8 to F with write merging, uncacheable ranges and global pages | [amd_k6_2](amd_k6/amd_k6_2/) |
| 1999 (*Microprocessor Report*, July 12, 1999) | AMD Athlon Model 1 (K7 "Argon") | Out-of-order x86 with three complete decoders, a 72-entry reorder buffer, a fully pipelined x87, MMX and 3DNow! unit, 64+64 KB caches and the Alpha 21264 bus. **In progress: fetch, decoders, integer core, load/store unit, L1 and L2 caches, TLBs, paging, memory types, write combining, system bus and the integer microcode for real mode are built and verified; protected mode and floating point are not** | [amd_athlon_argon](amd_k7/amd_athlon_argon/) |
| 1993* (Pub. # 09075 Rev. E, Feb 1993) | AMD Am29005 | Cost-reduced 32-bit three-bus 29K RISC processor: Am29000 core without MMU/TLB or BTC (`mpgm_o` forced `00`); 4-stage oracle + 1997 G11 boot ROM simulation PASS, SBY bmc/prove/cover PASS, Yosys synthesis clean | [amd_am29005](amd_am29xxx/members/am29005/) |
| 1991* (29K Programming Guide; Pub. # 18150 Rev. A, Aug 1993) | AMD Am29030 | Two-bus 32-bit 29K RISC processor: 8 KB 2-way synchronous-SRAM instruction cache, 8/16/32-bit dynamic bus sizing, IEEE 1149.1 JTAG (`IDCODE=0x00029030`); 3-stage oracle + cache benchmark + G11 boot ROM PASS, SBY PASS, Yosys synthesis clean | [amd_am29030](amd_am29xxx/members/am29030/) |
| 1991* (29K Programming Guide; Pub. # 18150 Rev. A, Aug 1993) | AMD Am29035 | Two-bus 32-bit 29K RISC processor: 4 KB direct-mapped instruction cache (`CFG.PRL=0x60`), 8/16/32-bit bus sizing, IEEE 1149.1 JTAG (`IDCODE=0x00029035`); 3-stage oracle + cache benchmark + G11 boot ROM PASS, SBY PASS, Yosys synthesis clean | [amd_am29035](amd_am29xxx/members/am29035/) |
| 1995* (Pub. # 18459 Rev. B, Jun 1995) | AMD Am29040 | Two-bus 32-bit 29K RISC processor: 8 KB 2-way I-cache, 4 KB 2-way write-through D-cache, single-cycle 32×32 hardware multiplier (`MULTIPLY`/`MULTIPLU`/`MULTM`/`MULTMU`), IEEE 1149.1 JTAG (`IDCODE=0x00029040`); oracle + cache/mul + G11 boot ROM PASS, SBY PASS, Yosys synthesis clean | [amd_am29040](amd_am29xxx/members/am29040/) |
| 1991* (*Am29050 User's Manual* © 1991; Pub. # 15039 Rev. B, Dec 1994) | AMD Am29050 | Superscalar-ready 32-bit 29K RISC processor with on-chip IEEE-754 SP/DP FPU (4×64-bit accumulators, `FMAC`/`FDIV`/`SQRT`), 1 KB BTC, RMU0/1, Monitor Mode (`RSN`/`SPC0..2`), instruction breakpoints (`IBA0..1`/`IBC0..1`) and CC accumulator; 957/957 FPU unit + 4-stage CPU/FPU/G11 boot ROM PASS, SBY PASS, Yosys synthesis clean | [amd_am29050](amd_am29xxx/members/am29050/) |
| 1992* (Pub. # 16361 Rev. C) | AMD Am29200 | 32-bit 29K RISC microcontroller: ROM/DRAM/PIA chip-selects, 2-channel DMA, 16-bit PIO, Centronics parallel port, serial port, video serializer/deserializer, interrupt controller, IEEE 1149.1 JTAG (`IDCODE=0x00029200`); oracle + peripheral/JTAG + G11 boot ROM PASS, SBY PASS, Yosys synthesis clean | [amd_am29200](amd_am29xxx/members/am29200/) |
| 1995* (Pub. # 19716 Rev. A, Mar 1995) | AMD Am29202 | 32-bit 29K RISC microcontroller: IEEE Std 1284-1994 parallel port (Compatibility/Nibble/Byte/ECP), 12-bit PIO, 2-port PIA, 2-channel DMA, ROM/DRAM/Serial/Video, JTAG (`IDCODE=0x00029202`); oracle + IEEE-1284/JTAG + G11 boot ROM PASS, SBY PASS, Yosys synthesis clean | [amd_am29202](amd_am29xxx/members/am29202/) |
| 1992* (Pub. # 16361 Rev. C) | AMD Am29205 | 16-bit external-bus 29K RISC microcontroller: 8-bit PIO, 2 PIA chip-selects, ROM/DRAM/2-ch DMA/Parallel/Serial/Video, JTAG (`IDCODE=0x00029205`); oracle + peripheral/JTAG + G11 boot ROM PASS, SBY PASS, Yosys synthesis clean | [amd_am29205](amd_am29xxx/members/am29205/) |
| 1994* (Pub. # 20068 Rev. A, May 1997) | AMD Am29240 | High-integration 29K RISC microcontroller: 4 KB I-cache, write-through D-cache, 32×32 HW multiplier, MMU/TLB, 4-channel DMA, Video interface, ROM/DRAM/PIA/PIO/Parallel/Serial, JTAG (`IDCODE=0x00029240`); oracle + cache/mul/peripheral + G11 boot ROM PASS, SBY PASS, Yosys synthesis clean | [amd_am29240](amd_am29xxx/members/am29240/) |
| 1994* (Pub. # 20068 Rev. A, May 1997) | AMD Am29243 | 29K RISC microcontroller without Video interface: 4 KB I-cache, D-cache, 32×32 HW multiplier, MMU/TLB, 4-channel DMA, JTAG (`IDCODE=0x00029243`); oracle + cache/mul/peripheral + G11 boot ROM PASS, SBY PASS, Yosys synthesis clean | [amd_am29243](amd_am29xxx/members/am29243/) |
| 1994* (Pub. # 20068 Rev. A, May 1997) | AMD Am29245 | Cost-reduced 29K RISC microcontroller: 4 KB I-cache, MMU/TLB, 2-channel DMA, Video interface (no D-cache, no HW multiplier), JTAG (`IDCODE=0x00029245`); oracle + peripheral/JTAG + G11 boot ROM PASS, SBY PASS, Yosys synthesis clean | [amd_am29245](amd_am29xxx/members/am29245/) |

The remaining 29K RISC, Am29300/Am29C300 and Am295xx devices
are explicit inventory gaps tracked under the [Am29xxx series card](amd_am29xxx/README.md)
(canonical issue [#126](https://github.com/hevangel/ai_hw_engineer/issues/126)).

### Apple â€” IIe MMU and IOU

The Apple IIe MMU, IOU and timing-PAL entries record **1983**, the IIe's introduction month being January 1983 per the [IIe historical summary](https://en.wikipedia.org/wiki/Apple_IIe) and the [Centre for Computing History](https://www.computinghistory.org.uk/det/209/Apple-IIe); the exact introduction day is not asserted. The MMU and IOU (Apple 341-0266 / 341-0267) are Synertek-manufactured full-custom DIP-40 chips and the timing generator is an Apple-programmed PAL16R8. Technical behavior follows the [Apple IIe Technical Reference Manual, 2nd ed.](https://archive.org/details/Apple_IIe_Technical_Reference_Manual) and is cross-checked against the schematic-derived CC0 [frozen-signal reimplementation](https://github.com/frozen-signal/Apple_IIe_MMU_IOU) (MMU/IOU only); see each design's [specification](apple_iie_mmu/spec/spec.md) ([IOU](apple_iie_iou/spec/spec.md), [PAL](apple_iie_pal/spec/spec.md)) for the assumption ledgers.

### Intel â€” MCS-4 family (4001, 4002, 4003, 4004)

The Intel 4001 entry records **1971**, the year the MCS-4 family (4004 CPU, 4001 ROM + I/O, 4002 RAM, 4003 shift register) reached the market. The family was developed for the Busicom 141-PF calculator and announced through Intel's advertisement in the November 15, 1971 issue of *Electronic News*, the date the industry treats as the first commercial microprocessor announcement ([EDN](https://www.edn.com/intel-4004-is-announced-november-15-1971/), [Computer History Museum](https://www.computerhistory.org/tdih/november/15/)); the November 1971 [MCS-4 data sheet](https://deramp.com/downloads/mfe_archive/011-Other%20Computers%20and%20Boards/Intel/MCS-4/MCS4_Data_Sheet_Nov71.pdf) is the earliest located Intel document describing the 4001 as the set's mask-programmable program storage. The November 15 date is specifically the advertisement's publication date and some accounts frame earlier mentions differently; the year itself is not in dispute. Technical behavior is sourced from the [MCS-4 Users Manual scan](https://archive.org/details/bitsavers_intelMCS4M_18342130) and the design's [specification](intel_mcs4/intel_4001//spec/spec.md).

The Intel 4002 entry records the same **1971** family year as the rest of the MCS-4 set; see the Intel 4001 note above for the family-announcement sources. No separate month-level launch claim is made.

The Intel 4003 entry records **1971**: it is the I/O expander of the MCS-4 chip set (4004 CPU, 4001 ROM, 4002 RAM, 4003 shift register) announced on November 15, 1971 in Intel's *Electronic News* advertisement, and the November 1971 MCS-4 data catalog already contains the 4003 data sheet, so the part shipped with the family from launch. Secondary retellings differ on how prominently the support chips figured in the original ad, and the exact volume-shipping date is not established; the year is retained rather than a month-level claim. Despite informal summaries calling it a 16-bit part, the [MCS-4 Users Manual (February 1973)](https://archive.org/stream/bitsavers_intelMCS4M_18342130/MCS-4_UsersManual_Feb73_djvu.txt), the [November 1971 data sheet scan](https://deramp.com/downloads/mfe_archive/011-Other%20Computers%20and%20Boards/Intel/MCS-4/MCS4_Data_Sheet_Nov71.pdf) and [IEEE's "The History of the 4004"](https://www.computer.org/csdl/magazine/mi/1996/06/m6010/13rRUytWFdY) uniformly describe a 10-bit serial-in/parallel-out, serial-out static shift register; technical behavior is summarized in the design's [specification](intel_mcs4/intel_4003//spec/spec.md) and [historical overview](intel_mcs4/intel_4003//README.md).

The Intel 4004 entry records **1971**: Intel announced the 4004 on November 15, 1971 in Electronic News as the MCS-4 central processor developed for the Busicom 141-PF calculator, making it the first commercially available microprocessor, per the [Intel 4004 historical summary](https://en.wikipedia.org/wiki/Intel_4004) and the [Intel 4004 anniversary project](https://www.4004.com/). Technical behavior is sourced from the [scanned MCS-4 user manual](http://codeabbey.github.io/heavy-data-1/msc4-manual.pdf), instruction-set transcriptions at the [e4004 project](http://e4004.szyc.org/iset.html) and [pastraiser](https://pastraiser.com/cpu/i4004/i4004_opcodes.html), and cross-checked against the [MAME MCS-40 core](https://github.com/mamedev/mame/blob/master/src/devices/cpu/mcs40/mcs40.cpp), summarized in the design's [specification](intel_mcs4/intel_4004//spec/spec.md).

### Intel â€” MCS-8 (3205, 3404, 8008)

The Intel 3205 entry uses **1973*** as the earliest located dated Intel documentation: the [November 1973 MCS-8 Users Manual](../references/intel_mcs8_users_manual_nov1973.pdf) prints the decoder's truth table (scan page 32) and uses 3205s throughout the SIM8-01 for 8008 state-line decoding and memory chip selects. The same manual's service note that SIM8-01 boards built prior to October 1972 must be modified shows the MCS-8 module was already in field use, so the decoder's availability may have been earlier; the uncertainty is retained rather than guessed. Function follows the combined [Intel 3205/3404 data sheet](../references/intel_3205_3404_datasheet.pdf); see the [design overview](intel_mcs8/intel_3205//README.md).

The Intel 3404 entry uses **1973*** on the same evidence: the MCS-8 manual latches the 8008's time-multiplexed address bytes and the INP flag output in 3404s across the SIM8-01 (scan page 33), and the same pre-October-1972 board-revision note implies earlier availability; the uncertainty is retained rather than guessed. The latch's transparent-while-low, store-on-rising-edge function and its independent 4-bit and 2-bit organization follow the combined [Intel 3205/3404 data sheet](../references/intel_3205_3404_datasheet.pdf); the section bit mapping and the synchronous reset artifact are recorded in the design's assumption ledger, see the [design overview](intel_mcs8/intel_3404//README.md).

The Intel 8008 entry records **1972**, with Intel dating its introduction to April 1972 in its [8008 history](https://www.intel.com/content/www/us/en/history/virtual-vault/articles/the-8008.html). Technical behavior follows the downloaded [MCS-8 Users Manual](intel_mcs8/intel_8008//references/intel_mcs8_users_manual_nov1973.md) and is checked against SCELBAL and the independent SIMH model; see the [design overview](intel_mcs8/intel_8008//README.md).

### Intel â€” 8080

The Intel 8080 entry records **1974**, following Intel's [manufacturer history](https://www.intel.com/content/www/us/en/newsroom/news/50-years-ago-the-influential-intel-8080.html). Announcement and release are distinguished differently in month-level retellings; no exact month is claimed here. The initial design implements documented instructions through a functional transaction bus, with Intel-specific ANA/ANI flags; native pin timing and undocumented aliases remain separate milestones. See the [design overview](intel_8080/README.md).

### Zilog — Z80

The Zilog Z80 entry records **July 1976**, the launch month given by the [Z80 historical summary](https://en.wikipedia.org/wiki/Zilog_Z80), which also dates the first working Mostek samples to 9 March 1976. No primary Zilog announcement fixing a specific day was located, so only the month is claimed. The design targets the NMOS Z8400 family and separates a functional transaction-bus engine from a later native M-cycle engine; the undocumented encodings that the ZEXALL exerciser and the published undocumented-instruction list agree on are part of the compatibility contract, and so are the MEMPTR and Q latch flag leaks, which the SingleStepTests/z80 corpus checks. See the [chip overview](zilog_z80/README.md) and [specification](zilog_z80/spec/spec.md).

### Intel â€” 8086

The Intel 8086 entry records **1978**; Intel dates its introduction to June 8, 1978 in its [manufacturer history](https://timeline.intel.com/1978/the-beginning-of-a-legend%3A-the-8086). This design implements the complete documented instruction set, interrupts and a six-byte prefetch BIU with minimum/maximum-mode digital pins. Independent physical-chip vectors, original DEBUG.COM, formal checks and native bus tests verify the implementation; original EU cycle counts and electrical timing are outside its RTL contract. See the [chip overview](intel_8086_8088/intel_8086//README.md). Its standalone software regression runs unchanged Microsoft DEBUG.COM through the execution unit and both native bus modes.

### Intel — 80386DX and 80386SX

The Intel 80386DX entry records **October 1985**. Secondary sources give the launch day as 16 or 17 October 1985, with pre-production samples first and volume production from 1986 ([Centre for Computing History](https://www.computinghistory.org.uk/det/6192/Intel-introduces-the-80386-microprocessor/), [WikiChip](https://en.wikichip.org/wiki/i386)). No Intel press release fixing the day was located, so only the month is claimed. The 80386SX entry records **1988**: [WikiChip](https://en.wikichip.org/wiki/i386) dates the first 386SX-16 to June 16, 1988, which has not been checked against an Intel source. Both chips share one execution core. Real-address mode is checked against the SingleStepTests/80386 captures, which come from a physical 80386EX. Protected mode, paging, V86 mode and both bus units are checked by running DOS-era software in lockstep against a Bochs trace. See the [family overview](intel_80386/README.md).

### Intel — 80287 and 80387

The Intel 80287 entry records **by February 1983**, the date of its [data sheet](https://bitsavers.org/components/intel/_dataSheets/80287_Data_Sheet_Feb83.pdf). A 1982 introduction alongside the 80286 is commonly cited, but no Intel announcement was located. The 80387DX entry records **1987**: its data sheet, order 231920-002, is dated January 1987 and is reproduced in the [80387 Programmer's Reference Manual](https://ftp.mirrorservice.org/sites/www.bitsavers.org/components/intel/80386/231917-001_80387_Programmers_Reference_Manual_1987.pdf). The 80387SX date follows its data sheet 240225-002 (November 1988), as cited in the family issue. All three run on the shared x87 controller of the [8087](intel_8087/README.md). See the [80287](intel_80287/README.md) and [80387 family](intel_80387/README.md) overviews.

### Motorola — 6800, 6809, 68000

The Motorola 6800 entry records **1974 (March announcement)**: the [M6800 Microcomputer System announcement](https://en.wikipedia.org/wiki/Motorola_6800) is dated March 1974 with full production by year end; secondary sources differ on the exact day within March 1974, so only the month is claimed. Technical behavior follows the [M6800 Programming Reference Manual M68PRM(D), November 1976](https://bitsavers.trailing-edge.com/components/motorola/6800/Motorola_M6800_Programming_Reference_Manual_M68PRM(D)_Nov76.pdf) (bitsavers). See the [chip overview](motorola_6800/README.md).

The Motorola 6809 entry records **1978**; secondary sources agree on the year but differ on the month, so only the year is claimed. Technical behavior follows the Motorola MC6809 data sheet and programming manual, cross-checked against [MAME's m6809 core](https://github.com/mamedev/mame/blob/master/src/devices/cpu/m6809/m6809.h) (vector map) and the hardware-validated [reyco2000/6809_6309_code_tester](https://github.com/reyco2000/6809_6309_code_tester) programs. See the [chip overview](motorola_6809/README.md).

The Motorola 68000 entry records **1979 (September announcement)**; the September 1979 announcement is the commonly cited date and the exact day is not asserted. The design is work in progress: verification harness complete (SingleStepTests 680x0 suite, 1,000,060 single-instruction vectors), RTL skeleton lint/synthesis clean, instruction classes landing incrementally. See the [chip overview](motorola_68000/README.md).

The Motorola MC146818 entry records **By 1981\***: the earliest dated source located is the advance-information sheet in the Motorola *Microprocessors Data Manual* (1981), p. 4-1046; the revised sheet ADI-856-R1 appears in the 1983 *8-Bit Microprocessor and Peripheral Data* book. No announcement or first-shipment date was found. See the [chip overview](motorola_mc146818/README.md).

### Intel — support and peripheral devices (8237, 8251, 8253/8254, 8255, 8259, 8272, 8273, 8275, 8279)

The Intel 8237/8237A entry records **1979*** for the original 8237 family: the [May 1979 Intel 8237/8237-2 datasheet](https://web.cecs.pdx.edu/~mpj/llp/references/Intel-8237-dma.pdf) is dated by the [technical specification index](https://wiki.osdev.org/Technical_Specifications), and the [family history](https://en.wikipedia.org/wiki/Intel_8237) cites an Intel *Preview* announcement in May/June 1979. The exact introduction date of the later 8237A revision is not established; the year is not an A-revision launch claim. The design follows the [Intel 8237A datasheet](https://www.pcjs.org/documents/datasheets/intel/INTEL_8237A_DMA.pdf); implementation scope and uncertainties are documented in the [chip overview](intel_8237/README.md).

The AMD Am26xx entries use **1974*** for the parts documented in the [1974 AMD Data Book](../references/1974_AMD_Data_Book.pdf) (Am2600, Am2602, Am26L02, Am26S02, Am26123, Am2614, Am2615, Am26S10, Am26S11, Am26S12/S12A) and **1977*/1978*/1979*** for the parts whose earliest located dated AMD documentation is the [1977](https://www.bitsavers.org/components/amd/_dataBooks/1977_AMD_Linear_and_Interface_Data_Book.pdf), [1978](https://www.bitsavers.org/components/amd/_dataBooks/1978_AMD_Schottky_and_Low-Power_Schottky_Data_Book_including_Digital_Signal_Processing_Handbook_Second_Edition_197807.pdf) or [1979 Linear and Interface Data Book](../references/1979_AMD_Linear_and_Interface_Data_Book.pdf) (Am26LS31/LS32/LS33 1977; Am26LS29/LS30 1978; Am2616/Am2617/Am26L123 1979). These are earliest-located-documentation bounds, not exact commercial launch claims; availability may have preceded the books, and the uncertainty is retained rather than guessed. The Am26S02 contract is qualified across the 1974 preliminary sheet and the 1978 final printing (function table unchanged, pulse range narrowed from 40 ns to 28 ns). The Am26L123 has no dedicated datasheet page in the located sources; its contract is the 1979 selection guide's "Low-Power version 26123" composed with the Am26123 truth table, recorded in that member's assumption ledger. The monostable members model the documented trigger/clear/retrigger digital contract with a parameterized pulse width standing in for the external RC network; line-interface members model the pin, polarity and boolean contracts at zero delay. See the [family README](amd_am26xx/README.md) and each member's specification.

The Intel 8251/8251A entry uses **1975*** as the earliest located dated Intel documentation, not as a claim of an exact commercial launch date. The device appears as the 8251 Programmable Communication Interface in Intel's [September 1975 8080 Microcomputer Systems User's Manual](https://archive.org/details/bitsavers_intelMCS80ocomputerSystemsUsersManual197509_43049640). Dated Intel references for the later variants are narrower and later: per the [8251 historical summary](https://en.wikipedia.org/wiki/Intel_8251), an industrial-grade `ID8251` appears in the March/April 1979 *Intel Preview* and the 8251A in the May/June 1980 issue, neither of which is necessarily an introduction date. Availability may therefore have preceded or followed those documents, so the uncertainty is retained rather than guessed. Technical behavior is sourced from the [Intel 8251A datasheet reproduction](https://www.alldatasheet.com/datasheet-pdf/pdf/66096/INTEL/8251A.html), cross-checked against the [NJIT EE395 8251A programming notes](https://web.njit.edu/~gilhc/EE395/8251int.htm), and summarized in the design's [specification](intel_8251/spec/spec.md).

The Intel 8253/8254 entry uses **1975*** and **1982*** as the earliest located dated Intel documentation for each device, not as exact commercial launch claims. The 8253 appears in Intel's [September 1975 8080 systems manual](https://archive.org/details/intel8080microco00inte), while Intel's [1982 Systems Data Catalog](https://archive.org/stream/bitsavers_inteldataBCatalog_75793335/1982_Systems_Data_Catalog_djvu.txt) contains preliminary 8254 material. Availability may have preceded those documents, so the uncertainty is retained. Technical behavior is documented in the design's [specification](intel_8253_8254/spec/spec.md). Original IBM Model 30 POST also validates Mode 0 count rewrites; the [failure note](../failure_notes/2026-10-15-pit-mode0-rearm.md) records the required OUT edge and added regression.

The Intel 8255 entry uses **1975*** as the earliest located dated Intel documentation, not as a claim of an exact commercial launch date. Historical summaries place development in the first half of the 1970s, a September 1975 Intel systems manual documents the device, and the [Computer History Museum catalogs an Intel 8255A applications note from 1976](https://www.computerhistory.org/collections/catalog/102671978). The precise introduction date may be earlier; this uncertainty is retained rather than guessed. Technical behavior is sourced from the [Intel datasheet reproduction](https://www.cambridge.org/core/books/ibmpc-in-the-laboratory/8255-programmable-peripheral-interface-data-sheets/1B5F5ABF95580D00D463BA07BF9A892A) and the design's [specification](intel_8255/spec/spec.md).

The Intel 8259/8259A entry records **1976**, the year the 8259 was introduced as part of Intel's MCS-85 family, per the [8259 historical summary](https://en.wikipedia.org/wiki/Intel_8259). The exact commercial launch date within 1976 was not established, so the index records the year rather than a month-level date. The later 8259A added 8086/8088 mode and became a fixture of the IBM PC/AT interrupt architecture. Technical behavior is sourced from the [Intel 8259A datasheet reproduction](https://www.pcjs.org/documents/datasheets/intel/INTEL_8259A_PIC.pdf) and the [Intel "Programming the 8259A" application note](http://www.idc-online.com/technical_references/pdfs/electronic_engineering/Programming_THE_8259A.pdf), summarized in the design's [specification](intel_8259/spec/spec.md).

The Intel 8272/8272A entry uses **1980*** and **1982*** as the earliest located dated Intel documentation, not exact commercial launch claims. A January 1980 Intel 8272 sheet is reproduced in the [CompuPro Disk 1 manual](https://www.bitsavers.org/pdf/compupro/Storage/171_DISK1/171F_Disk_1_Technical_Manual_1982.pdf); the [8272A preliminary sheet](https://www.threedee.com/jcm/terak/docs/Intel%208272A%20Floppy%20Controller.pdf) carries Â©1982. Exact first-shipment dates were not established. See the [design overview](intel_8272/README.md) for its decoded-media scope and sources.

The Intel 8273 entry uses **1977*** for announced availability: Intel's [advertisement in Electronic Design, November 22, 1977](https://device.report/m/8bc5b6376694b97e23c2f7405d8292f666953225fb3eb6506aa146bfc391ae7c) lists the 8273 with fourth-quarter 1977 availability. An exact first-shipment date was not established. The [design overview](intel_8273/README.md) describes the sourced programming model, real serial framing and functional boundaries.

The Intel 8275 entry records **1977*** for public introduction: the contemporary [May 26, 1977 Electronics report](https://www.worldradiohistory.com/Archive-Electronics/70s/77/Electronics-1977-05-26.pdf) describes the new controller and says sample quantities are forthcoming. This does not establish an exact first-shipment date. The design follows Intel's [8275 AFN-00224B datasheet scan](intel_8275/references/intel_8275.pdf); see the [overview](intel_8275/README.md) and [specification](intel_8275/spec/spec.md) for sources and implementation boundaries.

The 8279 entry uses **1977*** because a contemporary [May 26, 1977 *Electronics* report](https://www.worldradiohistory.com/Archive-Electronics/70s/77/Electronics-1977-05-26.pdf) describes the new 8279 keyboard/display interface. This establishes public availability by that date but not an exact first-shipment date. The digital programming model follows the [Intel 8279/8279-5 data sheet](https://datasheets.pl/elementy_czynne/IC/8/8279.pdf) and is detailed in the [design specification](intel_8279/spec/spec.md).

### MOS Technology â€” 6502

The MOS Technology 6502 entry records **1975**, supported by the [IEEE historical exhibit](https://history.ieee.org/programs/ieee-global-museum/microchips-that-shook-the-world/). The exact commercial introduction date is not asserted; the index records the year rather than a month-level date. Instruction behavior is grounded in MOS Technology's [January 1976 programming manual](https://www.bitsavers.org/components/mosTechnology/6500-50A_MCS6500pgmManJan76.pdf), and cycle timing must be checked against its [hardware manual](https://archive.6502.org/books/mcs6500_family_hardware_manual.pdf); see the [chip overview](mos_6502_family/mos_6502//README.md).

### Texas Instruments â€” 74181

The 74181 entry uses **1970** as the introduction year. Historical references differ on the exact month, so the index intentionally records the year rather than a month-level date. The year is supported by the [74181 historical summary](https://en.wikipedia.org/wiki/74181) and [Ken Shirriff's historical analysis](https://www.righto.com/2017/03/inside-vintage-74181-alu-chip.html). Technical device information is available from [Texas Instruments' SN54S181 product page](https://www.ti.com/product/SN54S181) and the design's [specification](ttl_74xx/spec/spec.md).

Source material is summarized and rephrased for licensing compliance.


The Intel 8042 entry records **By 1983\***: no Intel document located so far dates the UPI-42's introduction. The April 1980 [UPI-41A User's Manual](https://mark-ogden.uk/files/intel/publications/9800504-02B%20UPI-41A%20Users%20Manual%20Apr%2080.pdf) covers only the 1K 8041A/8741A, and MAME dates the IBM PC AT keyboard-controller ROM 1503033 that runs on an 8042 to 1983 ([at_keybc.cpp](https://github.com/mamedev/mame/blob/master/src/devices/machine/at_keybc.cpp)). The AT itself was announced in 1984. Technical behavior is sourced in the design's [specification](intel_mcs48/intel_8042/spec/spec.md).
## Design documentation

Each chip folder contains its own historical overview, specification, implementation plans, RTL, verification environment, formal properties, scripts, and reports. Start with the chip folder's `README.md` for historical context and links to its Markdown documentation.

## System integration updates

The [1983 IBM XT platform](../system/ibm_pc_xt_5160/README.md) uses the Intel
8086 core's additional ESC/WAIT observation outputs and the Intel 8087's
execution-gated numeric datapaths. The chip introduction years and respective
architectural verification boundaries above remain unchanged.

### Apple â€” revision-0 support packages

The grouped support-package entry records **1977 board use**, established by
the [Apple II Reference Manual](https://apple2history.org/dl/Apple_II_Redbook.pdf),
rather than asserting a common first-introduced year for the individual TTL,
RAM, ROM and analog parts. Individual variant dates remain unestablished;
see the [package overview](apple_ii_chips/README.md).

Apple IIe board integration now exercises the unchanged original ROM, BASIC and
80-column firmware. Primary-manual corrections to Cxxx ROM selection and
read-side video switches are documented in the [platform](../system/apple_iie/)
and [post-mortem](../failure_notes/2026-10-19-apple-iie-rom-switches.md).

## Numbered 74-series digital functions

All functions are grouped in [ttl_74xx](ttl_74xx/README.md). Unknown* records an unestablished first-introduced year; manufacturer sources and normalized interface contracts are linked per part. The extended inventory includes numbers above 74299 and wide-bus parts. See the
[coverage report](ttl_74xx/report/extended_report.md) for pending digital functions
and analog exclusions. Pending entries are not completed designs.

| First introduced | Chip | Function | Design/specification |
|---|---|---|---|
| Unknown* | 74x00 | quad 2-input NAND gate | [ttl_74x00](ttl_74xx/spec/chips/ttl_74x00.md) |
| Unknown* | 74x01 | quad 2-input NAND gate; different pinout for 74H01 | [ttl_74x01](ttl_74xx/spec/chips/ttl_74x01.md) |
| Unknown* | 74x02 | quad 2-input NOR gate | [ttl_74x02](ttl_74xx/spec/chips/ttl_74x02.md) |
| Unknown* | 74x03 | quad 2-input NAND gate | [ttl_74x03](ttl_74xx/spec/chips/ttl_74x03.md) |
| Unknown* | 74x04 | hex inverter gate | [ttl_74x04](ttl_74xx/spec/chips/ttl_74x04.md) |
| Unknown* | 74x05 | hex inverter gate | [ttl_74x05](ttl_74xx/spec/chips/ttl_74x05.md) |
| Unknown* | 74x06 | hex inverter gate | [ttl_74x06](ttl_74xx/spec/chips/ttl_74x06.md) |
| Unknown* | 74x07 | hex buffer gate | [ttl_74x07](ttl_74xx/spec/chips/ttl_74x07.md) |
| Unknown* | 74x08 | quad 2-input AND gate | [ttl_74x08](ttl_74xx/spec/chips/ttl_74x08.md) |
| Unknown* | 74x09 | quad 2-input AND gate | [ttl_74x09](ttl_74xx/spec/chips/ttl_74x09.md) |
| Unknown* | 74x10 | triple 3-input NAND gate | [ttl_74x10](ttl_74xx/spec/chips/ttl_74x10.md) |
| Unknown* | 74x11 | triple 3-input AND gate | [ttl_74x11](ttl_74xx/spec/chips/ttl_74x11.md) |
| Unknown* | 74x12 | triple 3-input NAND gate | [ttl_74x12](ttl_74xx/spec/chips/ttl_74x12.md) |
| Unknown* | 74x13 | dual 4-input NAND gate | [ttl_74x13](ttl_74xx/spec/chips/ttl_74x13.md) |
| Unknown* | 74x14 | hex inverter gate | [ttl_74x14](ttl_74xx/spec/chips/ttl_74x14.md) |
| Unknown* | 74x15 | triple 3-input AND gate | [ttl_74x15](ttl_74xx/spec/chips/ttl_74x15.md) |
| Unknown* | 74x16 | hex inverter gate | [ttl_74x16](ttl_74xx/spec/chips/ttl_74x16.md) |
| Unknown* | 74x17 | hex buffer gate | [ttl_74x17](ttl_74xx/spec/chips/ttl_74x17.md) |
| Unknown* | 74x18 | dual 4-input NAND gate | [ttl_74x18](ttl_74xx/spec/chips/ttl_74x18.md) |
| Unknown* | 74x19 | hex inverter gate | [ttl_74x19](ttl_74xx/spec/chips/ttl_74x19.md) |
| Unknown* | 74x20 | dual 4-input NAND gate | [ttl_74x20](ttl_74xx/spec/chips/ttl_74x20.md) |
| Unknown* | 74x21 | dual 4-input AND gate | [ttl_74x21](ttl_74xx/spec/chips/ttl_74x21.md) |
| Unknown* | 74x22 | dual 4-input NAND gate | [ttl_74x22](ttl_74xx/spec/chips/ttl_74x22.md) |
| Unknown* | 74x23 | dual 4-input NOR gate with strobe, one gate expandable with 74x60 | [ttl_74x23](ttl_74xx/spec/chips/ttl_74x23.md) |
| Unknown* | 74x24 | quad 2-input NAND gate | [ttl_74x24](ttl_74xx/spec/chips/ttl_74x24.md) |
| Unknown* | 74x25 | dual 4-input NOR gate with strobe | [ttl_74x25](ttl_74xx/spec/chips/ttl_74x25.md) |
| Unknown* | 74x26 | quad 2-input NAND gate | [ttl_74x26](ttl_74xx/spec/chips/ttl_74x26.md) |
| Unknown* | 74x27 | triple 3-input NOR gate | [ttl_74x27](ttl_74xx/spec/chips/ttl_74x27.md) |
| Unknown* | 74x28 | quad 2-input NOR gate | [ttl_74x28](ttl_74xx/spec/chips/ttl_74x28.md) |
| Unknown* | 74x29 | dual 4-input NOR gate | [ttl_74x29](ttl_74xx/spec/chips/ttl_74x29.md) |
| Unknown* | 74x30 | single 8-input NAND gate | [ttl_74x30](ttl_74xx/spec/chips/ttl_74x30.md) |
| Unknown* | 74x32 | quad 2-input OR gate | [ttl_74x32](ttl_74xx/spec/chips/ttl_74x32.md) |
| Unknown* | 74x33 | quad 2-input NOR gate | [ttl_74x33](ttl_74xx/spec/chips/ttl_74x33.md) |
| Unknown* | 74x34 | hex buffer gate | [ttl_74x34](ttl_74xx/spec/chips/ttl_74x34.md) |
| Unknown* | 74x35 | hex buffer gate | [ttl_74x35](ttl_74xx/spec/chips/ttl_74x35.md) |
| Unknown* | 74x36 | quad 2-input NOR gate (different pinout than 7402) | [ttl_74x36](ttl_74xx/spec/chips/ttl_74x36.md) |
| Unknown* | 74x37 | quad 2-input NAND gate | [ttl_74x37](ttl_74xx/spec/chips/ttl_74x37.md) |
| Unknown* | 74x38 | quad 2-input NAND gate | [ttl_74x38](ttl_74xx/spec/chips/ttl_74x38.md) |
| Unknown* | 74x39 | quad 2-input NAND gate (different pinout than 7438) | [ttl_74x39](ttl_74xx/spec/chips/ttl_74x39.md) |
| Unknown* | 74x40 | dual 4-input NAND gate | [ttl_74x40](ttl_74xx/spec/chips/ttl_74x40.md) |
| Unknown* | 74x41 | BCD to decimal decoder / Nixie tube driver | [ttl_74x41](ttl_74xx/spec/chips/ttl_74x41.md) |
| Unknown* | 74x42 | BCD to decimal decoder | [ttl_74x42](ttl_74xx/spec/chips/ttl_74x42.md) |
| Unknown* | 74x43 | excess-3 to decimal decoder | [ttl_74x43](ttl_74xx/spec/chips/ttl_74x43.md) |
| Unknown* | 74x44 | Gray code to decimal decoder | [ttl_74x44](ttl_74xx/spec/chips/ttl_74x44.md) |
| Unknown* | 74x45 | BCD to decimal decoder/driver | [ttl_74x45](ttl_74xx/spec/chips/ttl_74x45.md) |
| Unknown* | 74x46 | BCD to 7-segment display decoder/driver | [ttl_74x46](ttl_74xx/spec/chips/ttl_74x46.md) |
| Unknown* | 74x47 | BCD to 7-segment decoder/driver | [ttl_74x47](ttl_74xx/spec/chips/ttl_74x47.md) |
| Unknown* | 74x48 | BCD to 7-segment decoder/driver | [ttl_74x48](ttl_74xx/spec/chips/ttl_74x48.md) |
| Unknown* | 74x49 | BCD to 7-segment decoder/driver | [ttl_74x49](ttl_74xx/spec/chips/ttl_74x49.md) |
| Unknown* | 74x50 | dual 2-2-input AND-OR-Invert gate, one gate expandable | [ttl_74x50](ttl_74xx/spec/chips/ttl_74x50.md) |
| Unknown* | 7451 | dual 2-2-input AND-OR-Invert (AOI) gate | [ttl_7451](ttl_74xx/spec/chips/ttl_7451.md) |
| Unknown* | 74L51 | 3-3-input AND-OR-Invert gate and 2-2-input AND-OR-Invert gate | [ttl_74l51](ttl_74xx/spec/chips/ttl_74l51.md) |
| Unknown* | 74x52 | 3-2-2-2-input AND-OR gate, expandable with 74x61 | [ttl_74x52](ttl_74xx/spec/chips/ttl_74x52.md) |
| Unknown* | 7453 | 2-2-2-2-input AND-OR-Invert gate, expandable | [ttl_7453](ttl_74xx/spec/chips/ttl_7453.md) |
| Unknown* | 74H53 | 3-2-2-2-input AND-OR-Invert gate, expandable | [ttl_74h53](ttl_74xx/spec/chips/ttl_74h53.md) |
| Unknown* | 7454 | 2-2-2-2-input AND-OR-Invert gate | [ttl_7454](ttl_74xx/spec/chips/ttl_7454.md) |
| Unknown* | 74H54 | 3-2-2-2-input AND-OR-Invert gate | [ttl_74h54](ttl_74xx/spec/chips/ttl_74h54.md) |
| Unknown* | 74L54 | 3-3-2-2-input AND-OR-Invert gate | [ttl_74l54](ttl_74xx/spec/chips/ttl_74l54.md) |
| Unknown* | 74x55 | 4-4-input AND-OR-Invert gate, 74H55 is expandable | [ttl_74x55](ttl_74xx/spec/chips/ttl_74x55.md) |
| Unknown* | 74x56 | 50:1 frequency divider | [ttl_74x56](ttl_74xx/spec/chips/ttl_74x56.md) |
| Unknown* | 74x57 | 60:1 frequency divider | [ttl_74x57](ttl_74xx/spec/chips/ttl_74x57.md) |
| Unknown* | 74x58 | 3-3-input AND-OR gate and 2-2-input AND-OR gate | [ttl_74x58](ttl_74xx/spec/chips/ttl_74x58.md) |
| Unknown* | 74x59 | dual 3-2-input AND-OR-Invert gate | [ttl_74x59](ttl_74xx/spec/chips/ttl_74x59.md) |
| Unknown* | 74x60 | dual 4-input expander for 74x23, 74x50, 74x53, 74x55 | [ttl_74x60](ttl_74xx/spec/chips/ttl_74x60.md) |
| Unknown* | 74x61 | triple 3-input expander for 74x52 | [ttl_74x61](ttl_74xx/spec/chips/ttl_74x61.md) |
| Unknown* | 74x62 | 3-3-2-2-input AND-OR expander for 74x50, 74x53, 74x55 | [ttl_74x62](ttl_74xx/spec/chips/ttl_74x62.md) |
| Unknown* | 74x63 | hex current sensing interface gates | [ttl_74x63](ttl_74xx/spec/chips/ttl_74x63.md) |
| Unknown* | 74x64 | 4-3-2-2-input AND-OR-Invert gate | [ttl_74x64](ttl_74xx/spec/chips/ttl_74x64.md) |
| Unknown* | 74x65 | 4-3-2-2 input AND-OR-Invert gate | [ttl_74x65](ttl_74xx/spec/chips/ttl_74x65.md) |
| Unknown* | 74x67 | AND gated J-K master-slave flip-flop, asynchronous preset and clear (improved 74L72) | [ttl_74x67](ttl_74xx/spec/chips/ttl_74x67.md) |
| Unknown* | 74L68 | dual J-K flip-flop, asynchronous clear (improved 74L73) | [ttl_74l68](ttl_74xx/spec/chips/ttl_74l68.md) |
| Unknown* | 74LS68 | dual 4-bit decade counters | [ttl_74ls68](ttl_74xx/spec/chips/ttl_74ls68.md) |
| Unknown* | 74L69 | dual J-K flip-flop, asynchronous preset, shared clock and clear | [ttl_74l69](ttl_74xx/spec/chips/ttl_74l69.md) |
| Unknown* | 74LS69 | dual 4-bit binary counters | [ttl_74ls69](ttl_74xx/spec/chips/ttl_74ls69.md) |
| Unknown* | 74x70 | AND-gated positive-edge-triggered J-K flip-flop, asynchronous preset and clear | [ttl_74x70](ttl_74xx/spec/chips/ttl_74x70.md) |
| Unknown* | 74H71 | AND-OR-gated J-K master-slave flip-flop, preset | [ttl_74h71](ttl_74xx/spec/chips/ttl_74h71.md) |
| Unknown* | 74L71 | AND-gated R-S master-slave flip-flop, preset and clear | [ttl_74l71](ttl_74xx/spec/chips/ttl_74l71.md) |
| Unknown* | 74x72 | AND gated J-K master-slave flip-flop, asynchronous preset and clear | [ttl_74x72](ttl_74xx/spec/chips/ttl_74x72.md) |
| Unknown* | 74x73 | dual J-K flip-flop, asynchronous clear | [ttl_74x73](ttl_74xx/spec/chips/ttl_74x73.md) |
| Unknown* | 74x74 | dual D positive-edge-triggered flip-flop, asynchronous clear & preset, Q & /Q outputs | [ttl_74x74](ttl_74xx/spec/chips/ttl_74x74.md) |
| Unknown* | 74x75 | 4-bit bistable latch, complementary outputs | [ttl_74x75](ttl_74xx/spec/chips/ttl_74x75.md) |
| Unknown* | 74x76 | dual J-K flip-flop, asynchronous preset and clear | [ttl_74x76](ttl_74xx/spec/chips/ttl_74x76.md) |
| Unknown* | 74x77 | 4-bit bistable latch | [ttl_74x77](ttl_74xx/spec/chips/ttl_74x77.md) |
| Unknown* | 74H78 | dual positive-pulse-triggered J-K flip-flop, preset, shared clock and clear | [ttl_74h78](ttl_74xx/spec/chips/ttl_74h78.md) |
| Unknown* | 74L78 | dual positive-pulse-triggered J-K flip-flop, preset, shared clock and clear | [ttl_74l78](ttl_74xx/spec/chips/ttl_74l78.md) |
| Unknown* | 74LS78 | dual negative-edge-triggered J-K flip-flop, preset, shared clock and clear | [ttl_74ls78](ttl_74xx/spec/chips/ttl_74ls78.md) |
| Unknown* | 74x79 | dual D positive-edge-triggered flip-flop, asynchronous preset and clear | [ttl_74x79](ttl_74xx/spec/chips/ttl_74x79.md) |
| Unknown* | 74x80 | gated full adder | [ttl_74x80](ttl_74xx/spec/chips/ttl_74x80.md) |
| Unknown* | 74x81 | 16-bit RAM | [ttl_74x81](ttl_74xx/spec/chips/ttl_74x81.md) |
| Unknown* | 74x82 | 2-bit binary full adder | [ttl_74x82](ttl_74xx/spec/chips/ttl_74x82.md) |
| Unknown* | 74x83 | 4-bit binary full adder | [ttl_74x83](ttl_74xx/spec/chips/ttl_74x83.md) |
| Unknown* | 74x84 | 16-bit RAM | [ttl_74x84](ttl_74xx/spec/chips/ttl_74x84.md) |
| Unknown* | 74x85 | 4-bit magnitude comparator | [ttl_74x85](ttl_74xx/spec/chips/ttl_74x85.md) |
| Unknown* | 74x86 | quad 2-input XOR gate | [ttl_74x86](ttl_74xx/spec/chips/ttl_74x86.md) |
| Unknown* | 74x87 | 4-bit true/complement/zero/one element | [ttl_74x87](ttl_74xx/spec/chips/ttl_74x87.md) |
| Unknown* | 74x88 | 256-bit ROM (32x8) | [ttl_74x88](ttl_74xx/spec/chips/ttl_74x88.md) |
| Unknown* | 74x89 | 64-bit RAM (16x4), 4 data inputs, 4 inverted data outputs | [ttl_74x89](ttl_74xx/spec/chips/ttl_74x89.md) |
| Unknown* | 74x90 | decade counter (separate divide-by-2 and divide-by-5 sections) | [ttl_74x90](ttl_74xx/spec/chips/ttl_74x90.md) |
| Unknown* | 74x91 | 8-bit shift register, serial in, serial out, gated input | [ttl_74x91](ttl_74xx/spec/chips/ttl_74x91.md) |
| Unknown* | 74x92 | divide-by-12 counter (separate divide-by-2 and divide-by-6 sections) | [ttl_74x92](ttl_74xx/spec/chips/ttl_74x92.md) |
| Unknown* | 74x93 | 4-bit binary counter (separate divide-by-2 and divide-by-8 sections); different pinout for 74L93 | [ttl_74x93](ttl_74xx/spec/chips/ttl_74x93.md) |
| Unknown* | 74x94 | 4-bit shift register, dual asynchronous presets | [ttl_74x94](ttl_74xx/spec/chips/ttl_74x94.md) |
| Unknown* | 74x95 | 4-bit shift register, parallel in, parallel out, serial input; different pinout for 74L95 | [ttl_74x95](ttl_74xx/spec/chips/ttl_74x95.md) |
| Unknown* | 74x96 | 5-bit parallel-in/parallel-out shift register, asynchronous preset | [ttl_74x96](ttl_74xx/spec/chips/ttl_74x96.md) |
| Unknown* | 74x97 | synchronous 6-bit binary rate multiplier | [ttl_74x97](ttl_74xx/spec/chips/ttl_74x97.md) |
| Unknown* | 74x98 | 4-bit data selector/storage register | [ttl_74x98](ttl_74xx/spec/chips/ttl_74x98.md) |
| Unknown* | 74x99 | 4-bit bidirectional universal shift register | [ttl_74x99](ttl_74xx/spec/chips/ttl_74x99.md) |
| Unknown* | 74x100 | dual 4-bit bistable latch | [ttl_74x100](ttl_74xx/spec/chips/ttl_74x100.md) |
| Unknown* | 74x101 | AND-OR-gated J-K negative-edge-triggered flip-flop, preset | [ttl_74x101](ttl_74xx/spec/chips/ttl_74x101.md) |
| Unknown* | 74x102 | AND-gated J-K negative-edge-triggered flip-flop, preset and clear | [ttl_74x102](ttl_74xx/spec/chips/ttl_74x102.md) |
| Unknown* | 74x103 | dual J-K negative-edge-triggered flip-flop, clear | [ttl_74x103](ttl_74xx/spec/chips/ttl_74x103.md) |
| Unknown* | 74x104 | J-K master-slave flip-flop | [ttl_74x104](ttl_74xx/spec/chips/ttl_74x104.md) |
| Unknown* | 74x105 | J-K master-slave flip-flop, J2 and K2 inverted | [ttl_74x105](ttl_74xx/spec/chips/ttl_74x105.md) |
| Unknown* | 74x106 | dual J-K negative-edge-triggered flip-flop, preset and clear | [ttl_74x106](ttl_74xx/spec/chips/ttl_74x106.md) |
| Unknown* | 74x107 | dual J-K flip-flop, clear | [ttl_74x107](ttl_74xx/spec/chips/ttl_74x107.md) |
| Unknown* | 74x108 | dual J-K negative-edge-triggered flip-flop, preset, shared clock and clear | [ttl_74x108](ttl_74xx/spec/chips/ttl_74x108.md) |
| Unknown* | 74x109 | dual J-NotK positive-edge-triggered flip-flop, clear and preset | [ttl_74x109](ttl_74xx/spec/chips/ttl_74x109.md) |
| Unknown* | 74x110 | AND-gated J-K master-slave flip-flop, data lockout | [ttl_74x110](ttl_74xx/spec/chips/ttl_74x110.md) |
| Unknown* | 74x111 | dual J-K master-slave flip-flop, data lockout, reset, set | [ttl_74x111](ttl_74xx/spec/chips/ttl_74x111.md) |
| Unknown* | 74x112 | dual J-K negative-edge-triggered flip-flop, clear & preset, Q & /Q outputs | [ttl_74x112](ttl_74xx/spec/chips/ttl_74x112.md) |
| Unknown* | 74x113 | dual J-K negative-edge-triggered flip-flop, preset | [ttl_74x113](ttl_74xx/spec/chips/ttl_74x113.md) |
| Unknown* | 74x114 | dual J-K negative-edge-triggered flip-flop, preset, shared clock and clear | [ttl_74x114](ttl_74xx/spec/chips/ttl_74x114.md) |
| Unknown* | 74x115 | dual J-K master-slave flip-flop, data lockout, reset | [ttl_74x115](ttl_74xx/spec/chips/ttl_74x115.md) |
| Unknown* | 74116 | dual 4-bit latch, clear | [ttl_74116](ttl_74xx/spec/chips/ttl_74116.md) |
| Unknown* | 74H116 | AND-gated J-K flip flop | [ttl_74h116](ttl_74xx/spec/chips/ttl_74h116.md) |
| Unknown* | 74x117 | AND-gated J-K flip flop, one J and K input inverted | [ttl_74x117](ttl_74xx/spec/chips/ttl_74x117.md) |
| Unknown* | 74x118 | hex set/reset latch, shared reset | [ttl_74x118](ttl_74xx/spec/chips/ttl_74x118.md) |
| Unknown* | 74119 | hex set/reset latch | [ttl_74119](ttl_74xx/spec/chips/ttl_74119.md) |
| Unknown* | 74H119 | dual J-K flip-flop, shared clock and clear | [ttl_74h119](ttl_74xx/spec/chips/ttl_74h119.md) |
| Unknown* | 74120 | dual pulse synchronizer/drivers | [ttl_74120](ttl_74xx/spec/chips/ttl_74120.md) |
| Unknown* | 74H120 | dual J-K flip-flop, separate clock inputs | [ttl_74h120](ttl_74xx/spec/chips/ttl_74h120.md) |
| Unknown* | 74x125 | quad bus buffer, negative enable | [ttl_74x125](ttl_74xx/spec/chips/ttl_74x125.md) |
| Unknown* | 74x126 | quad bus buffer, positive enable | [ttl_74x126](ttl_74xx/spec/chips/ttl_74x126.md) |
| Unknown* | 74x128 | quad 2-input NOR gate | [ttl_74x128](ttl_74xx/spec/chips/ttl_74x128.md) |
| Unknown* | 74131 | quad 2-input AND gate | [ttl_74131](ttl_74xx/spec/chips/ttl_74131.md) |
| Unknown* | 74x132 | quad 2-input NAND gate | [ttl_74x132](ttl_74xx/spec/chips/ttl_74x132.md) |
| Unknown* | 74x133 | single 13-input NAND gate | [ttl_74x133](ttl_74xx/spec/chips/ttl_74x133.md) |
| Unknown* | 74x134 | single 12-input NAND gate | [ttl_74x134](ttl_74xx/spec/chips/ttl_74x134.md) |
| Unknown* | 74x135 | quad XOR/XNOR gate, two inputs to select logic type | [ttl_74x135](ttl_74xx/spec/chips/ttl_74x135.md) |
| Unknown* | 74x136 | quad 2-input XOR gate | [ttl_74x136](ttl_74xx/spec/chips/ttl_74x136.md) |
| Unknown* | 74x137 | 3-to-8 line decoder/demultiplexer, address latch, inverting outputs | [ttl_74x137](ttl_74xx/spec/chips/ttl_74x137.md) |
| Unknown* | 74x138 | 3-to-8 line decoder/demultiplexer, inverting outputs | [ttl_74x138](ttl_74xx/spec/chips/ttl_74x138.md) |
| Unknown* | 74x139 | dual 2-to-4 line decoder/demultiplexer, inverting outputs | [ttl_74x139](ttl_74xx/spec/chips/ttl_74x139.md) |
| Unknown* | 74x140 | dual 4-input NAND gate | [ttl_74x140](ttl_74xx/spec/chips/ttl_74x140.md) |
| Unknown* | 74x141 | BCD to decimal decoder/driver for cold-cathode indicator / Nixie tube | [ttl_74x141](ttl_74xx/spec/chips/ttl_74x141.md) |
| Unknown* | 74x142 | decade counter/latch/decoder/driver for Nixie tubes | [ttl_74x142](ttl_74xx/spec/chips/ttl_74x142.md) |
| Unknown* | 74x143 | decade counter/latch/decoder/7-segment driver | [ttl_74x143](ttl_74xx/spec/chips/ttl_74x143.md) |
| Unknown* | 74x144 | decade counter/latch/decoder/7-segment driver | [ttl_74x144](ttl_74xx/spec/chips/ttl_74x144.md) |
| Unknown* | 74x145 | BCD to decimal decoder/driver | [ttl_74x145](ttl_74xx/spec/chips/ttl_74x145.md) |
| Unknown* | 74x146 | 3-to-8 line decoder | [ttl_74x146](ttl_74xx/spec/chips/ttl_74x146.md) |
| Unknown* | 74x147 | 10-line to 4-line priority encoder | [ttl_74x147](ttl_74xx/spec/chips/ttl_74x147.md) |
| Unknown* | 74x148 | 8-line to 3-line priority encoder | [ttl_74x148](ttl_74xx/spec/chips/ttl_74x148.md) |
| Unknown* | 74x149 | 8-line to 8-line priority encoder | [ttl_74x149](ttl_74xx/spec/chips/ttl_74x149.md) |
| Unknown* | 74x150 | 16-line to 1-line data selector/multiplexer | [ttl_74x150](ttl_74xx/spec/chips/ttl_74x150.md) |
| Unknown* | 74x151 | 8-line to 1-line data selector/multiplexer | [ttl_74x151](ttl_74xx/spec/chips/ttl_74x151.md) |
| Unknown* | 74x152 | 8-line to 1-line data selector/multiplexer, inverting output | [ttl_74x152](ttl_74xx/spec/chips/ttl_74x152.md) |
| Unknown* | 74x153 | dual 4-line to 1-line data selector/multiplexer, non-inverting outputs | [ttl_74x153](ttl_74xx/spec/chips/ttl_74x153.md) |
| Unknown* | 74x154 | 4-to-16 line decoder/demultiplexer, inverting outputs | [ttl_74x154](ttl_74xx/spec/chips/ttl_74x154.md) |
| Unknown* | 74x155 | dual 2-to-4 line decoder/demultiplexer, inverting outputs | [ttl_74x155](ttl_74xx/spec/chips/ttl_74x155.md) |
| Unknown* | 74x156 | dual 2-to-4 line decoder/demultiplexer, inverting outputs | [ttl_74x156](ttl_74xx/spec/chips/ttl_74x156.md) |
| Unknown* | 74x157 | quad 2-line to 1-line data selector/multiplexer, non-inverting outputs | [ttl_74x157](ttl_74xx/spec/chips/ttl_74x157.md) |
| Unknown* | 74x158 | quad 2-line to 1-line data selector/multiplexer, inverting outputs | [ttl_74x158](ttl_74xx/spec/chips/ttl_74x158.md) |
| Unknown* | 74x159 | 4-to-16 line decoder/demultiplexer | [ttl_74x159](ttl_74xx/spec/chips/ttl_74x159.md) |
| Unknown* | 74x160 | synchronous presettable 4-bit decade counter, asynchronous clear | [ttl_74x160](ttl_74xx/spec/chips/ttl_74x160.md) |
| Unknown* | 74x161 | synchronous presettable 4-bit binary counter, asynchronous clear | [ttl_74x161](ttl_74xx/spec/chips/ttl_74x161.md) |
| Unknown* | 74x162 | synchronous presettable 4-bit decade counter, synchronous clear | [ttl_74x162](ttl_74xx/spec/chips/ttl_74x162.md) |
| Unknown* | 74x163 | synchronous presettable 4-bit binary counter, synchronous clear | [ttl_74x163](ttl_74xx/spec/chips/ttl_74x163.md) |
| Unknown* | 74x164 | 8-bit serial-in parallel-out (SIPO) shift register, asynchronous clear, not output latch | [ttl_74x164](ttl_74xx/spec/chips/ttl_74x164.md) |
| Unknown* | 74x165 | 8-bit parallel-in serial-out (PISO) shift register, parallel load, complementary outputs | [ttl_74x165](ttl_74xx/spec/chips/ttl_74x165.md) |
| Unknown* | 74x166 | parallel-load 8-bit shift register | [ttl_74x166](ttl_74xx/spec/chips/ttl_74x166.md) |
| Unknown* | 74x167 | synchronous decade rate multiplier | [ttl_74x167](ttl_74xx/spec/chips/ttl_74x167.md) |
| Unknown* | 74x168 | synchronous presettable 4-bit up/down decade counter | [ttl_74x168](ttl_74xx/spec/chips/ttl_74x168.md) |
| Unknown* | 74x169 | synchronous presettable 4-bit up/down binary counter | [ttl_74x169](ttl_74xx/spec/chips/ttl_74x169.md) |
| Unknown* | 74x170 | 16-bit register file (4x4) | [ttl_74x170](ttl_74xx/spec/chips/ttl_74x170.md) |
| Unknown* | 74x171 | quad D flip-flops, shared clock and clear | [ttl_74x171](ttl_74xx/spec/chips/ttl_74x171.md) |
| Unknown* | 74x172 | 16-bit multiple port register file (8x2) | [ttl_74x172](ttl_74xx/spec/chips/ttl_74x172.md) |
| Unknown* | 74x173 | quad D flip-flop, shared clock and asynchronous clear and enable, Q & /Q outputs | [ttl_74x173](ttl_74xx/spec/chips/ttl_74x173.md) |
| Unknown* | 74x174 | hex D flip-flop, shared clock and asynchronous clear, Q outputs | [ttl_74x174](ttl_74xx/spec/chips/ttl_74x174.md) |
| Unknown* | 74x175 | quad D edge-triggered flip-flop, shared clock and asynchronous clear, Q & /Q outputs | [ttl_74x175](ttl_74xx/spec/chips/ttl_74x175.md) |
| Unknown* | 74x176 | presettable decade (bi-quinary) counter/latch | [ttl_74x176](ttl_74xx/spec/chips/ttl_74x176.md) |
| Unknown* | 74x177 | presettable binary counter/latch | [ttl_74x177](ttl_74xx/spec/chips/ttl_74x177.md) |
| Unknown* | 74x178 | 4-bit parallel-access shift register | [ttl_74x178](ttl_74xx/spec/chips/ttl_74x178.md) |
| Unknown* | 74x179 | 4-bit parallel-access shift register, asynchronous clear input, complementary Q output | [ttl_74x179](ttl_74xx/spec/chips/ttl_74x179.md) |
| Unknown* | 74x180 | 9-bit odd/even parity bit generator and checker | [ttl_74x180](ttl_74xx/spec/chips/ttl_74x180.md) |
| Unknown* | 74x182 | lookahead carry generator | [ttl_74x182](ttl_74xx/spec/chips/ttl_74x182.md) |
| Unknown* | 74x183 | dual carry-save full adder | [ttl_74x183](ttl_74xx/spec/chips/ttl_74x183.md) |
| Unknown* | 74x184 | BCD to binary converter | [ttl_74x184](ttl_74xx/spec/chips/ttl_74x184.md) |
| Unknown* | 74x185 | 6-bit binary to BCD converter | [ttl_74x185](ttl_74xx/spec/chips/ttl_74x185.md) |
| Unknown* | 74x186 | 512-bit ROM (64x8) | [ttl_74x186](ttl_74xx/spec/chips/ttl_74x186.md) |
| Unknown* | 74x187 | 1024-bit ROM (256x4) | [ttl_74x187](ttl_74xx/spec/chips/ttl_74x187.md) |
| Unknown* | 74x188 | 256-bit PROM (32x8) | [ttl_74x188](ttl_74xx/spec/chips/ttl_74x188.md) |
| Unknown* | 74x189 | 64-bit RAM (16x4), 4 data inputs, 4 inverted data outputs | [ttl_74x189](ttl_74xx/spec/chips/ttl_74x189.md) |
| Unknown* | 74x190 | synchronous presettable up/down 4-bit decade counter | [ttl_74x190](ttl_74xx/spec/chips/ttl_74x190.md) |
| Unknown* | 74x191 | synchronous presettable up/down 4-bit binary counter | [ttl_74x191](ttl_74xx/spec/chips/ttl_74x191.md) |
| Unknown* | 74x192 | synchronous presettable up/down 4-bit decade counter, clear | [ttl_74x192](ttl_74xx/spec/chips/ttl_74x192.md) |
| Unknown* | 74x193 | synchronous presettable up/down 4-bit binary counter, clear | [ttl_74x193](ttl_74xx/spec/chips/ttl_74x193.md) |
| Unknown* | 74x194 | 4-bit bidirectional universal shift register | [ttl_74x194](ttl_74xx/spec/chips/ttl_74x194.md) |
| Unknown* | 74x195 | 4-bit parallel-access shift register | [ttl_74x195](ttl_74xx/spec/chips/ttl_74x195.md) |
| Unknown* | 74x196 | presettable 4-bit decade counter/latch | [ttl_74x196](ttl_74xx/spec/chips/ttl_74x196.md) |
| Unknown* | 74x197 | presettable 4-bit binary counter/latch | [ttl_74x197](ttl_74xx/spec/chips/ttl_74x197.md) |
| Unknown* | 74x198 | 8-bit bidirectional universal shift register | [ttl_74x198](ttl_74xx/spec/chips/ttl_74x198.md) |
| Unknown* | 74x199 | 8-bit universal shift register, J-NotK serial inputs | [ttl_74x199](ttl_74xx/spec/chips/ttl_74x199.md) |
| Unknown* | 74x200 | 256-bit RAM (256x1) | [ttl_74x200](ttl_74xx/spec/chips/ttl_74x200.md) |
| Unknown* | 74x201 | 256-bit RAM (256x1) | [ttl_74x201](ttl_74xx/spec/chips/ttl_74x201.md) |
| Unknown* | 74x202 | 256-bit RAM (256x1) with power down | [ttl_74x202](ttl_74xx/spec/chips/ttl_74x202.md) |
| Unknown* | 74x206 | 256-bit RAM (256x1) | [ttl_74x206](ttl_74xx/spec/chips/ttl_74x206.md) |
| Unknown* | 74x207 | 1024-bit RAM (256x4) | [ttl_74x207](ttl_74xx/spec/chips/ttl_74x207.md) |
| Unknown* | 74x208 | 1024-bit RAM (256x4), separate data in- and outputs | [ttl_74x208](ttl_74xx/spec/chips/ttl_74x208.md) |
| Unknown* | 74x209 | 1024-bit RAM (1024x1) | [ttl_74x209](ttl_74xx/spec/chips/ttl_74x209.md) |
| Unknown* | 74x210 | octal buffer, inverting | [ttl_74x210](ttl_74xx/spec/chips/ttl_74x210.md) |
| Unknown* | 74x211 | 144-bit RAM (16x9) with output latch | [ttl_74x211](ttl_74xx/spec/chips/ttl_74x211.md) |
| Unknown* | 74x212 | 144-bit RAM (16x9) | [ttl_74x212](ttl_74xx/spec/chips/ttl_74x212.md) |
| Unknown* | 74x213 | 192-bit RAM (16x12) | [ttl_74x213](ttl_74xx/spec/chips/ttl_74x213.md) |
| Unknown* | 74x214 | 1024-bit RAM (1024x1) | [ttl_74x214](ttl_74xx/spec/chips/ttl_74x214.md) |
| Unknown* | 74x215 | 1024-bit RAM (1024x1) with power-down mode | [ttl_74x215](ttl_74xx/spec/chips/ttl_74x215.md) |
| Unknown* | 74x216 | 256-bit RAM (64x4), common I/O | [ttl_74x216](ttl_74xx/spec/chips/ttl_74x216.md) |
| Unknown* | 74x217 | 256-bit RAM (64x4) | [ttl_74x217](ttl_74xx/spec/chips/ttl_74x217.md) |
| Unknown* | 74x218 | 256-bit RAM (32x8) | [ttl_74x218](ttl_74xx/spec/chips/ttl_74x218.md) |
| Unknown* | 74x219 | 64-bit RAM (16x4), non-inverting outputs | [ttl_74x219](ttl_74xx/spec/chips/ttl_74x219.md) |
| Unknown* | 74x222 | 64-bit FIFO memory (16x4), synchronous, input/output ready enable | [ttl_74x222](ttl_74xx/spec/chips/ttl_74x222.md) |
| Unknown* | 74x224 | 64-bit FIFO memory (16x4), synchronous | [ttl_74x224](ttl_74xx/spec/chips/ttl_74x224.md) |
| Unknown* | 74x225 | 80-bit FIFO memory (16x5), asynchronous | [ttl_74x225](ttl_74xx/spec/chips/ttl_74x225.md) |
| Unknown* | 74x226 | 4-bit parallel latched bus transceiver | [ttl_74x226](ttl_74xx/spec/chips/ttl_74x226.md) |
| Unknown* | 74x227 | 64-bit FIFO memory (16x4), synchronous, input/output ready enable | [ttl_74x227](ttl_74xx/spec/chips/ttl_74x227.md) |
| Unknown* | 74x228 | 64-bit FIFO memory (16x4), synchronous | [ttl_74x228](ttl_74xx/spec/chips/ttl_74x228.md) |
| Unknown* | 74x229 | 80-bit FIFO memory (16x5), asynchronous | [ttl_74x229](ttl_74xx/spec/chips/ttl_74x229.md) |
| Unknown* | 74x230 | dual 4-bit buffer/driver, one inverted, one non-inverted; negative enable | [ttl_74x230](ttl_74xx/spec/chips/ttl_74x230.md) |
| Unknown* | 74x231 | dual 4-bit buffer/driver, both inverted; one positive and one negative enable | [ttl_74x231](ttl_74xx/spec/chips/ttl_74x231.md) |
| Unknown* | 74x232 | 64-bit FIFO memory (16x4), asynchronous | [ttl_74x232](ttl_74xx/spec/chips/ttl_74x232.md) |
| Unknown* | 74x233 | 80-bit FIFO memory (16x5), asynchronous | [ttl_74x233](ttl_74xx/spec/chips/ttl_74x233.md) |
| Unknown* | 74x234 | 256-bit FIFO memory (64x4), asynchronous | [ttl_74x234](ttl_74xx/spec/chips/ttl_74x234.md) |
| Unknown* | 74x235 | 320-bit FIFO memory (64x5), asynchronous | [ttl_74x235](ttl_74xx/spec/chips/ttl_74x235.md) |
| Unknown* | 74x236 | 256-bit FIFO memory (64x4), asynchronous | [ttl_74x236](ttl_74xx/spec/chips/ttl_74x236.md) |
| Unknown* | 74x237 | 3-to-8 line decoder/demultiplexer, address latch, active high outputs | [ttl_74x237](ttl_74xx/spec/chips/ttl_74x237.md) |
| Unknown* | 74x238 | 3-to-8 line decoder/demultiplexer, active high outputs | [ttl_74x238](ttl_74xx/spec/chips/ttl_74x238.md) |
| Unknown* | 74x239 | dual 2-to-4 line decoder/demultiplexer, active high outputs | [ttl_74x239](ttl_74xx/spec/chips/ttl_74x239.md) |
| Unknown* | 74x240 | octal buffer, inverting outputs | [ttl_74x240](ttl_74xx/spec/chips/ttl_74x240.md) |
| Unknown* | 74x241 | octal buffer, non-inverting outputs | [ttl_74x241](ttl_74xx/spec/chips/ttl_74x241.md) |
| Unknown* | 74x242 | quad bus transceiver, inverting outputs | [ttl_74x242](ttl_74xx/spec/chips/ttl_74x242.md) |
| Unknown* | 74x243 | quad bus transceiver, non-inverting outputs | [ttl_74x243](ttl_74xx/spec/chips/ttl_74x243.md) |
| Unknown* | 74x244 | octal buffer, non-inverting outputs | [ttl_74x244](ttl_74xx/spec/chips/ttl_74x244.md) |
| Unknown* | 74x245 | octal bus transceiver, non-inverting outputs | [ttl_74x245](ttl_74xx/spec/chips/ttl_74x245.md) |
| Unknown* | 74x246 | BCD to 7-segment decoder/driver | [ttl_74x246](ttl_74xx/spec/chips/ttl_74x246.md) |
| Unknown* | 74x247 | BCD to 7-segment decoder/driver | [ttl_74x247](ttl_74xx/spec/chips/ttl_74x247.md) |
| Unknown* | 74x248 | BCD to 7-segment decoder/driver | [ttl_74x248](ttl_74xx/spec/chips/ttl_74x248.md) |
| Unknown* | 74x249 | BCD to 7-segment decoder/driver | [ttl_74x249](ttl_74xx/spec/chips/ttl_74x249.md) |
| Unknown* | 74x250 | 1 of 16 data selector/multiplexer | [ttl_74x250](ttl_74xx/spec/chips/ttl_74x250.md) |
| Unknown* | 74x251 | 8-line to 1-line data selector/multiplexer, complementary outputs | [ttl_74x251](ttl_74xx/spec/chips/ttl_74x251.md) |
| Unknown* | 74x253 | dual 4-line to 1-line data selector/multiplexer | [ttl_74x253](ttl_74xx/spec/chips/ttl_74x253.md) |
| Unknown* | 74x255 | dual 2-to-4 line decoder/demultiplexer, inverting outputs | [ttl_74x255](ttl_74xx/spec/chips/ttl_74x255.md) |
| Unknown* | 74x256 | dual 4-bit addressable latch | [ttl_74x256](ttl_74xx/spec/chips/ttl_74x256.md) |
| Unknown* | 74x257 | quad 2-line to 1-line data selector/multiplexer, non-inverting outputs | [ttl_74x257](ttl_74xx/spec/chips/ttl_74x257.md) |
| Unknown* | 74x258 | quad 2-line to 1-line data selector/multiplexer, inverting outputs | [ttl_74x258](ttl_74xx/spec/chips/ttl_74x258.md) |
| Unknown* | 74x259 | 8-bit bit addressable input latch with clr | [ttl_74x259](ttl_74xx/spec/chips/ttl_74x259.md) |
| Unknown* | 74x260 | dual 5-input NOR gate | [ttl_74x260](ttl_74xx/spec/chips/ttl_74x260.md) |
| Unknown* | 74x261 | 2-bit by 4-bit parallel binary multiplier | [ttl_74x261](ttl_74xx/spec/chips/ttl_74x261.md) |
| Unknown* | 74x262 | 5760-bit read-only character memory (128 by 45-bit bitmaps) | [ttl_74x262](ttl_74xx/spec/chips/ttl_74x262.md) |
| Unknown* | 74x264 | look ahead carry generator | [ttl_74x264](ttl_74xx/spec/chips/ttl_74x264.md) |
| Unknown* | 74x265 | quad complementary output elements | [ttl_74x265](ttl_74xx/spec/chips/ttl_74x265.md) |
| Unknown* | 74x266 | quad 2-input XNOR gate | [ttl_74x266](ttl_74xx/spec/chips/ttl_74x266.md) |
| Unknown* | 74x268 | hex D-type latches, shared enable and output control | [ttl_74x268](ttl_74xx/spec/chips/ttl_74x268.md) |
| Unknown* | 74x269 | 8-bit bidirectional binary counter | [ttl_74x269](ttl_74xx/spec/chips/ttl_74x269.md) |
| Unknown* | 74x270 | 2048-bit ROM (512x4) | [ttl_74x270](ttl_74xx/spec/chips/ttl_74x270.md) |
| Unknown* | 74x271 | 2048-bit ROM (256x8) | [ttl_74x271](ttl_74xx/spec/chips/ttl_74x271.md) |
| Unknown* | 74x273 | 8-bit register, asynchronous clear | [ttl_74x273](ttl_74xx/spec/chips/ttl_74x273.md) |
| Unknown* | 74x274 | 4-bit by 4-bit binary multiplier | [ttl_74x274](ttl_74xx/spec/chips/ttl_74x274.md) |
| Unknown* | 74x275 | 7-bit slice Wallace tree | [ttl_74x275](ttl_74xx/spec/chips/ttl_74x275.md) |
| Unknown* | 74x276 | quad J-NotK edge-triggered flip-flops, separate clocks, shared preset and clear | [ttl_74x276](ttl_74xx/spec/chips/ttl_74x276.md) |
| Unknown* | 74x278 | 4-bit cascadeable priority registers, latched data inputs | [ttl_74x278](ttl_74xx/spec/chips/ttl_74x278.md) |
| Unknown* | 74x279 | quad set-reset latch | [ttl_74x279](ttl_74xx/spec/chips/ttl_74x279.md) |
| Unknown* | 74x280 | 9-bit odd/even parity bit generator/checker | [ttl_74x280](ttl_74xx/spec/chips/ttl_74x280.md) |
| Unknown* | 74x281 | 4-bit parallel binary accumulator | [ttl_74x281](ttl_74xx/spec/chips/ttl_74x281.md) |
| Unknown* | 74x282 | look-ahead carry generator, selectable carry inputs | [ttl_74x282](ttl_74xx/spec/chips/ttl_74x282.md) |
| Unknown* | 74x283 | 4-bit binary full adder (has carry in function) | [ttl_74x283](ttl_74xx/spec/chips/ttl_74x283.md) |
| Unknown* | 74x284 | 4-bit by 4-bit parallel binary multiplier (high order 4 bits of product) | [ttl_74x284](ttl_74xx/spec/chips/ttl_74x284.md) |
| Unknown* | 74x285 | 4-bit by 4-bit parallel binary multiplier (low order 4 bits of product) | [ttl_74x285](ttl_74xx/spec/chips/ttl_74x285.md) |
| Unknown* | 74x286 | 9-bit parity generator/checker, bus driver parity I/O port | [ttl_74x286](ttl_74xx/spec/chips/ttl_74x286.md) |
| Unknown* | 74x287 | 1024-bit PROM (256x4) | [ttl_74x287](ttl_74xx/spec/chips/ttl_74x287.md) |
| Unknown* | 74x288 | 256-bit PROM (32x8) | [ttl_74x288](ttl_74xx/spec/chips/ttl_74x288.md) |
| Unknown* | 74x289 | 64-bit RAM (16x4), 4 data inputs, 4 inverted data outputs | [ttl_74x289](ttl_74xx/spec/chips/ttl_74x289.md) |
| Unknown* | 74x290 | decade counter (separate divide-by-2 and divide-by-5 sections) | [ttl_74x290](ttl_74xx/spec/chips/ttl_74x290.md) |
| Unknown* | 74x292 | programmable frequency divider/digital timer | [ttl_74x292](ttl_74xx/spec/chips/ttl_74x292.md) |
| Unknown* | 74x293 | 4-bit binary counter (separate divide-by-2 and divide-by-8 sections) | [ttl_74x293](ttl_74xx/spec/chips/ttl_74x293.md) |
| Unknown* | 74x294 | programmable frequency divider/digital timer | [ttl_74x294](ttl_74xx/spec/chips/ttl_74x294.md) |
| Unknown* | 74x295 | 4-bit bidirectional shift register | [ttl_74x295](ttl_74xx/spec/chips/ttl_74x295.md) |
| Unknown* | 74x297 | digital phase-locked loop filter | [ttl_74x297](ttl_74xx/spec/chips/ttl_74x297.md) |
| Unknown* | 74x298 | quad 2-input multiplexer, storage | [ttl_74x298](ttl_74xx/spec/chips/ttl_74x298.md) |
| Unknown* | 74x299 | 8-bit bidirectional universal shift/storage register | [ttl_74x299](ttl_74xx/spec/chips/ttl_74x299.md) |

## Extended numbered 74-series catalog

All entries are in the shared [ttl_74xx](ttl_74xx/) folder. These additional
entries preserve unknown first-introduced years explicitly; each specification
links its manufacturer source and implementation status.

| Year | Chip | Function | Design / status |
|---|---|---|---|
| Unknown | 74x300 | 256-bit RAM (256x1) | [implemented](ttl_74xx/spec/chips/ttl_74x300.md) |
| Unknown | 74x301 | 256-bit RAM (256x1) | [implemented](ttl_74xx/spec/chips/ttl_74x301.md) |
| Unknown | 74x302 | 256-bit RAM (256x1) | [implemented](ttl_74xx/spec/chips/ttl_74x302.md) |
| Unknown | 74x303 | octal divide-by-2 clock driver, 2 outputs inverted | [implemented](ttl_74xx/spec/chips/ttl_74x303.md) |
| Unknown | 74x304 | octal divide-by-2 clock driver | [implemented](ttl_74xx/spec/chips/ttl_74x304.md) |
| Unknown | 74x305 | octal divide-by-2 clock driver, 4 outputs inverted | [implemented](ttl_74xx/spec/chips/ttl_74x305.md) |
| Unknown | 74x306 | 8-bit LV-TTL to GTL+ bus transceiver | [implemented](ttl_74xx/spec/chips/ttl_74x306.md) |
| Unknown | 74x309 | 1024-bit RAM (1024x1) | [implemented](ttl_74xx/spec/chips/ttl_74x309.md) |
| Unknown | 74x310 | octal buffer, inverting | [implemented](ttl_74xx/spec/chips/ttl_74x310.md) |
| Unknown | 74x311 | 144-bit RAM (16x9) with output latch | [implemented](ttl_74xx/spec/chips/ttl_74x311.md) |
| Unknown | 74x312 | 144-bit RAM (16x9) | [implemented](ttl_74xx/spec/chips/ttl_74x312.md) |
| Unknown | 74x313 | 192-bit RAM (16x12) | [implemented](ttl_74xx/spec/chips/ttl_74x313.md) |
| Unknown | 74x314 | 1024-bit RAM (1024x1) | [implemented](ttl_74xx/spec/chips/ttl_74x314.md) |
| Unknown | 74x315 | 1024-bit RAM (1024x1) with power-down mode | [implemented](ttl_74xx/spec/chips/ttl_74x315.md) |
| Unknown | 74x316 | 256-bit RAM (64x4), common I/O | [implemented](ttl_74xx/spec/chips/ttl_74x316.md) |
| Unknown | 74x317 | 256-bit RAM (64x4) | [implemented](ttl_74xx/spec/chips/ttl_74x317.md) |
| Unknown | 74x318 | 256-bit RAM (32x8) | [implemented](ttl_74xx/spec/chips/ttl_74x318.md) |
| Unknown | 74x319 | 64-bit RAM (16x4) | [implemented](ttl_74xx/spec/chips/ttl_74x319.md) |
| Unknown | 74x320 | crystal-controlled oscillator | [excluded](ttl_74xx/spec/chips/ttl_74x320.md) |
| Unknown | 74x321 | crystal-controlled oscillators, F/2 and F/4 count-down outputs | [excluded](ttl_74xx/spec/chips/ttl_74x321.md) |
| Unknown | 74x322 | 8-bit shift register, sign extend | [implemented](ttl_74xx/spec/chips/ttl_74x322.md) |
| Unknown | 74x323 | 8-bit bidirectional universal shift/storage register, synchronous clear | [implemented](ttl_74xx/spec/chips/ttl_74x323.md) |
| Unknown | 74x324 | voltage-controlled oscillator (or crystal controlled), enable input, complementary outputs | [excluded](ttl_74xx/spec/chips/ttl_74x324.md) |
| Unknown | 74x325 | dual voltage-controlled oscillator (or crystal controlled), complementary outputs | [excluded](ttl_74xx/spec/chips/ttl_74x325.md) |
| Unknown | 74x326 | dual voltage-controlled oscillator (or crystal controlled), enable input, complementary outputs | [excluded](ttl_74xx/spec/chips/ttl_74x326.md) |
| Unknown | 74x327 | dual voltage-controlled oscillator (or crystal controlled) | [excluded](ttl_74xx/spec/chips/ttl_74x327.md) |
| Unknown | 74x330 | PLA (12 inputs, 50 terms, 6 outputs) | [implemented](ttl_74xx/spec/chips/ttl_74x330.md) |
| Unknown | 74x331 | PLA (12 inputs, 50 terms, 6 outputs) | [implemented](ttl_74xx/spec/chips/ttl_74x331.md) |
| Unknown | 74x333 | PLA (12 inputs, 32 terms, 6 outputs, 4 state registers) | [implemented](ttl_74xx/spec/chips/ttl_74x333.md) |
| Unknown | 74x334 | PLA (12 inputs, 32 terms, 6 outputs) | [implemented](ttl_74xx/spec/chips/ttl_74x334.md) |
| Unknown | 74x335 | PLA (12 inputs, 32 terms, 6 outputs, 4 state registers) | [implemented](ttl_74xx/spec/chips/ttl_74x335.md) |
| Unknown | 74x336 | PLA (12 inputs, 32 terms, 6 outputs) | [implemented](ttl_74xx/spec/chips/ttl_74x336.md) |
| Unknown | 74x337 | clock driver | [implemented](ttl_74xx/spec/chips/ttl_74x337.md) |
| Unknown | 74x340 | octal buffer, inverting outputs | [implemented](ttl_74xx/spec/chips/ttl_74x340.md) |
| Unknown | 74x341 | octal buffer, non-inverting outputs | [implemented](ttl_74xx/spec/chips/ttl_74x341.md) |
| Unknown | 74x344 | octal buffer, non-inverting outputs | [implemented](ttl_74xx/spec/chips/ttl_74x344.md) |
| Unknown | 74x347 | BCD to 7-segment decoders/drivers, low voltage version of 7447 | [implemented](ttl_74xx/spec/chips/ttl_74x347.md) |
| Unknown | 74x348 | 8 to 3-line priority encoder | [implemented](ttl_74xx/spec/chips/ttl_74x348.md) |
| Unknown | 74x350 | 4-bit shifter | [implemented](ttl_74xx/spec/chips/ttl_74x350.md) |
| Unknown | 74x351 | dual 8-line to 1-line data selectors/multiplexers, 4 common data inputs | [implemented](ttl_74xx/spec/chips/ttl_74x351.md) |
| Unknown | 74x352 | dual 4-line to 1-line data selectors/multiplexers, inverting outputs | [implemented](ttl_74xx/spec/chips/ttl_74x352.md) |
| Unknown | 74x353 | dual 4-line to 1-line data selectors/multiplexers, inverting outputs | [implemented](ttl_74xx/spec/chips/ttl_74x353.md) |
| Unknown | 74x354 | 8-line to 1-line data selector/multiplexer, transparent registers | [implemented](ttl_74xx/spec/chips/ttl_74x354.md) |
| Unknown | 74x355 | 8-line to 1-line data selector/multiplexer, transparent registers | [implemented](ttl_74xx/spec/chips/ttl_74x355.md) |
| Unknown | 74x356 | 8-line to 1-line data selector/multiplexer, edge-triggered registers | [implemented](ttl_74xx/spec/chips/ttl_74x356.md) |
| Unknown | 74x357 | 8-line to 1-line data selector/multiplexer, edge-triggered registers | [implemented](ttl_74xx/spec/chips/ttl_74x357.md) |
| Unknown | 74x361 | bubble memory function timing generator | [pending](ttl_74xx/spec/chips/ttl_74x361.md) |
| Unknown | 74x362 | four-phase clock generator/driver for Texas Instruments TMS9900 | [implemented](ttl_74xx/spec/chips/ttl_74x362.md) |
| Unknown | 74x363 | octal transparent latch | [implemented](ttl_74xx/spec/chips/ttl_74x363.md) |
| Unknown | 74x364 | octal edge-triggered D-type register | [implemented](ttl_74xx/spec/chips/ttl_74x364.md) |
| Unknown | 74x365 | hex buffer, non-inverting outputs | [implemented](ttl_74xx/spec/chips/ttl_74x365.md) |
| Unknown | 74x366 | hex buffer, inverting outputs | [implemented](ttl_74xx/spec/chips/ttl_74x366.md) |
| Unknown | 74x367 | hex buffer, non-inverting outputs | [implemented](ttl_74xx/spec/chips/ttl_74x367.md) |
| Unknown | 74x368 | hex buffer, inverting outputs | [implemented](ttl_74xx/spec/chips/ttl_74x368.md) |
| Unknown | 74x370 | 2048-bit ROM (512x4) | [implemented](ttl_74xx/spec/chips/ttl_74x370.md) |
| Unknown | 74x371 | 2048-bit ROM (256x8) | [implemented](ttl_74xx/spec/chips/ttl_74x371.md) |
| Unknown | 74x373 | octal transparent latch | [implemented](ttl_74xx/spec/chips/ttl_74x373.md) |
| Unknown | 74x374 | octal register | [implemented](ttl_74xx/spec/chips/ttl_74x374.md) |
| Unknown | 74x375 | quad bistable latch | [implemented](ttl_74xx/spec/chips/ttl_74x375.md) |
| Unknown | 74x376 | quad J-NotK flip-flop, shared clock and clear | [implemented](ttl_74xx/spec/chips/ttl_74x376.md) |
| Unknown | 74x377 | 8-bit register, clock enable | [implemented](ttl_74xx/spec/chips/ttl_74x377.md) |
| Unknown | 74x378 | 6-bit register, clock enable | [implemented](ttl_74xx/spec/chips/ttl_74x378.md) |
| Unknown | 74x379 | 4-bit register, clock enable and complementary outputs | [implemented](ttl_74xx/spec/chips/ttl_74x379.md) |
| Unknown | 74x380 | 8-bit multifunction register (combines features of x374, x377, x273, x534 ICs) | [implemented](ttl_74xx/spec/chips/ttl_74x380.md) |
| Unknown | 74x381 | 4-bit arithmetic logic unit/function generator, generate and propagate outputs | [implemented](ttl_74xx/spec/chips/ttl_74x381.md) |
| Unknown | 74x382 | 4-bit arithmetic logic unit/function generator, ripple carry and overflow outputs | [implemented](ttl_74xx/spec/chips/ttl_74x382.md) |
| Unknown | 74x383 | 8-bit register | [implemented](ttl_74xx/spec/chips/ttl_74x383.md) |
| Unknown | 74x384 | 8-bit by 1-bit two's complement multipliers | [implemented](ttl_74xx/spec/chips/ttl_74x384.md) |
| Unknown | 74x385 | quad serial adder/subtractor | [implemented](ttl_74xx/spec/chips/ttl_74x385.md) |
| Unknown | 74x386 | quad 2-input XOR gate | [implemented](ttl_74xx/spec/chips/ttl_74x386.md) |
| Unknown | 74x387 | 1024-bit PROM (256x4) | [implemented](ttl_74xx/spec/chips/ttl_74x387.md) |
| Unknown | 74x388 | 4-bit D-type register | [implemented](ttl_74xx/spec/chips/ttl_74x388.md) |
| Unknown | 74x390 | dual 4-bit decade counter, asynchronous clear | [implemented](ttl_74xx/spec/chips/ttl_74x390.md) |
| Unknown | 74x393 | dual 4-bit binary counter, asynchronous clear | [implemented](ttl_74xx/spec/chips/ttl_74x393.md) |
| Unknown | 74x395 | 4-bit cascadable shift register | [implemented](ttl_74xx/spec/chips/ttl_74x395.md) |
| Unknown | 74x396 | octal storage registers, parallel access | [implemented](ttl_74xx/spec/chips/ttl_74x396.md) |
| Unknown | 74x398 | quad 2-input multiplexers, storage and complementary outputs | [implemented](ttl_74xx/spec/chips/ttl_74x398.md) |
| Unknown | 74x399 | quad 2-input multiplexer, storage | [implemented](ttl_74xx/spec/chips/ttl_74x399.md) |
| Unknown | 74x401 | CRC generator/checker | [implemented](ttl_74xx/spec/chips/ttl_74x401.md) |
| Unknown | 74x402 | serial data polynomial generator/checker | [implemented](ttl_74xx/spec/chips/ttl_74x402.md) |
| Unknown | 74x403 | 64-bit FIFO memory (16x4) | [implemented](ttl_74xx/spec/chips/ttl_74x403.md) |
| Unknown | 74x405 | 3-to-8 line decoder (equivalent to Intel 8205) | [implemented](ttl_74xx/spec/chips/ttl_74x405.md) |
| Unknown | 74406 | 3-to-8 line decoder | [implemented](ttl_74xx/spec/chips/ttl_74406.md) |
| Unknown | 74x407 | data access register | [implemented](ttl_74xx/spec/chips/ttl_74x407.md) |
| Unknown | 74408 | 8-bit parity tree | [implemented](ttl_74xx/spec/chips/ttl_74408.md) |
| Unknown | 74S408 | controller/driver for 16k/64k/256k dRAM | [pending](ttl_74xx/spec/chips/ttl_74s408.md) |
| Unknown | 74x409 | controller/driver for 16k/64k/256k dRAM | [implemented](ttl_74xx/spec/chips/ttl_74x409.md) |
| Unknown | 74x410 | 64-bit RAM (16x4) with output register | [implemented](ttl_74xx/spec/chips/ttl_74x410.md) |
| Unknown | 74x411 | FIFO RAM controller | [implemented](ttl_74xx/spec/chips/ttl_74x411.md) |
| Unknown | 74x412 | multi-mode buffered 8-bit latches (equivalent to Intel 3212/8212) | [implemented](ttl_74xx/spec/chips/ttl_74x412.md) |
| Unknown | 74x413 | 256-bit FIFO memory (64x4) | [implemented](ttl_74xx/spec/chips/ttl_74x413.md) |
| Unknown | 74x414 | interrupt priority controller for Intel 8080 (equivalent to Intel 8214) | [implemented](ttl_74xx/spec/chips/ttl_74x414.md) |
| Unknown | 74416 | modulo 10 counter, preload and clear inputs | [implemented](ttl_74xx/spec/chips/ttl_74416.md) |
| Unknown | 74S416 | 4-bit bidirectional bus transceiver, non-inverting (equivalent to Intel 8216) | [implemented](ttl_74xx/spec/chips/ttl_74s416.md) |
| Unknown | 74x417 | modulo 2 and modulo 5 counters, shared preload and clear inputs | [implemented](ttl_74xx/spec/chips/ttl_74x417.md) |
| Unknown | 74418 | modulo 16 counter, preload and clear inputs | [implemented](ttl_74xx/spec/chips/ttl_74418.md) |
| Unknown | 74419 | dual modulo 4 counters, shared preload and clear inputs | [implemented](ttl_74xx/spec/chips/ttl_74419.md) |
| Unknown | 74S419 | FIFO RAM controller | [implemented](ttl_74xx/spec/chips/ttl_74s419.md) |
| Unknown | 74x420 | 32-bit check bit / syndrome bit generator | [implemented](ttl_74xx/spec/chips/ttl_74x420.md) |
| Unknown | 74x422 | retriggerable monostable multivibrators, two inputs | [excluded](ttl_74xx/spec/chips/ttl_74x422.md) |
| Unknown | 74x423 | dual retriggerable monostable multivibrator | [excluded](ttl_74xx/spec/chips/ttl_74x423.md) |
| Unknown | 74424 | dual voltage-controlled oscillator | [excluded](ttl_74xx/spec/chips/ttl_74424.md) |
| Unknown | 74LS424 | two-phase clock generator/driver for Intel 8080 (equivalent to Intel 8224) | [implemented](ttl_74xx/spec/chips/ttl_74ls424.md) |
| Unknown | 74x425 | quad bus buffers, active low enables | [implemented](ttl_74xx/spec/chips/ttl_74x425.md) |
| Unknown | 74x426 | quad bus buffers, active high enables | [implemented](ttl_74xx/spec/chips/ttl_74x426.md) |
| Unknown | 74x428 | system controller for Intel 8080A (equivalent to Intel 8228) | [implemented](ttl_74xx/spec/chips/ttl_74x428.md) |
| Unknown | 74x429 | FIFO RAM controller | [implemented](ttl_74xx/spec/chips/ttl_74x429.md) |
| Unknown | 74x430 | cyclic redundancy checker/corrector | [pending](ttl_74xx/spec/chips/ttl_74x430.md) |
| Unknown | 74x432 | 8-bit multi-mode buffered latch | [implemented](ttl_74xx/spec/chips/ttl_74x432.md) |
| Unknown | 74x433 | 256-bit FIFO memory (64x4) | [implemented](ttl_74xx/spec/chips/ttl_74x433.md) |
| Unknown | 74x436 | line driver/memory driver circuits - MOS memory interface, damping output resistor | [implemented](ttl_74xx/spec/chips/ttl_74x436.md) |
| Unknown | 74x437 | line driver/memory driver circuits - MOS memory interface | [implemented](ttl_74xx/spec/chips/ttl_74x437.md) |
| Unknown | 74x438 | system controller for Intel 8080A (equivalent to Intel 8238) | [implemented](ttl_74xx/spec/chips/ttl_74x438.md) |
| Unknown | 74x440 | quad tridirectional bus transceiver, non-inverting outputs | [implemented](ttl_74xx/spec/chips/ttl_74x440.md) |
| Unknown | 74x441 | quad tridirectional bus transceiver, inverting outputs | [implemented](ttl_74xx/spec/chips/ttl_74x441.md) |
| Unknown | 74x442 | quad tridirectional bus transceiver, non-inverting outputs | [implemented](ttl_74xx/spec/chips/ttl_74x442.md) |
| Unknown | 74x443 | quad tridirectional bus transceiver, inverting outputs | [implemented](ttl_74xx/spec/chips/ttl_74x443.md) |
| Unknown | 74x444 | quad tridirectional bus transceiver, inverting and non-inverting outputs | [implemented](ttl_74xx/spec/chips/ttl_74x444.md) |
| Unknown | 74x445 | BCD to decimal decoders/drivers | [implemented](ttl_74xx/spec/chips/ttl_74x445.md) |
| Unknown | 74x446 | quad bus transceivers, direction controls, inverting outputs | [implemented](ttl_74xx/spec/chips/ttl_74x446.md) |
| Unknown | 74x447 | BCD to 7-segment decoders/drivers, low voltage version of 74247 | [implemented](ttl_74xx/spec/chips/ttl_74x447.md) |
| Unknown | 74x448 | quad tridirectional bus transceiver, inverting and non-inverting outputs | [implemented](ttl_74xx/spec/chips/ttl_74x448.md) |
| Unknown | 74x449 | quad bus transceivers, direction controls, non-inverting outputs | [implemented](ttl_74xx/spec/chips/ttl_74x449.md) |
| Unknown | 74450 | counter, latch, 7-segment decoder | [implemented](ttl_74xx/spec/chips/ttl_74450.md) |
| Unknown | 74S450 | 8192-bit PROM (1024x8) with power-down | [implemented](ttl_74xx/spec/chips/ttl_74s450.md) |
| Unknown | 74LS450 | 16-to-1 multiplexer, complementary outputs | [implemented](ttl_74xx/spec/chips/ttl_74ls450.md) |
| Unknown | 74S451 | 8192-bit PROM (1024x8) with power-down | [implemented](ttl_74xx/spec/chips/ttl_74s451.md) |
| Unknown | 74LS451 | dual 8-to-1 multiplexer | [implemented](ttl_74xx/spec/chips/ttl_74ls451.md) |
| Unknown | 74x452 | dual decade counter, synchronous | [implemented](ttl_74xx/spec/chips/ttl_74x452.md) |
| Unknown | 74453 | dual binary counter, synchronous | [implemented](ttl_74xx/spec/chips/ttl_74453.md) |
| Unknown | 74LS453 | quad 4-to-1 multiplexer | [implemented](ttl_74xx/spec/chips/ttl_74ls453.md) |
| Unknown | 74x454 | dual decade up/down counter, synchronous, preset input | [implemented](ttl_74xx/spec/chips/ttl_74x454.md) |
| Unknown | 74455 | dual binary up/down counter, synchronous, preset input | [implemented](ttl_74xx/spec/chips/ttl_74455.md) |
| Unknown | 74456 | 4-bit NBCD full adder | [implemented](ttl_74xx/spec/chips/ttl_74456.md) |
| Unknown | 74x458 | nines complement / zero element | [implemented](ttl_74xx/spec/chips/ttl_74x458.md) |
| Unknown | 74460 | 4-bit bus transfer switch | [implemented](ttl_74xx/spec/chips/ttl_74460.md) |
| Unknown | 74LS460 | 10-bit comparator | [implemented](ttl_74xx/spec/chips/ttl_74ls460.md) |
| Unknown | 74x461 | 8-bit presettable binary counter | [implemented](ttl_74xx/spec/chips/ttl_74x461.md) |
| Unknown | 74x462 | fiber-optic data-link transmitter | [excluded](ttl_74xx/spec/chips/ttl_74x462.md) |
| Unknown | 74x463 | fiber-optic data-link receiver | [excluded](ttl_74xx/spec/chips/ttl_74x463.md) |
| Unknown | 74x465 | octal buffer, non-inverting outputs | [implemented](ttl_74xx/spec/chips/ttl_74x465.md) |
| Unknown | 74x466 | octal buffers, inverting outputs | [implemented](ttl_74xx/spec/chips/ttl_74x466.md) |
| Unknown | 74x467 | octal buffers, non-inverting outputs | [implemented](ttl_74xx/spec/chips/ttl_74x467.md) |
| Unknown | 74x468 | octal buffers, inverting outputs | [implemented](ttl_74xx/spec/chips/ttl_74x468.md) |
| Unknown | 74x469 | 8-bit synchronous up/down counter, parallel load and hold capability | [implemented](ttl_74xx/spec/chips/ttl_74x469.md) |
| Unknown | 74x470 | 2048-bit PROM (256x8) | [implemented](ttl_74xx/spec/chips/ttl_74x470.md) |
| Unknown | 74x471 | 2048-bit PROM (256x8) | [implemented](ttl_74xx/spec/chips/ttl_74x471.md) |
| Unknown | 74x472 | 4096-bit PROM (512x8) | [implemented](ttl_74xx/spec/chips/ttl_74x472.md) |
| Unknown | 74x473 | 4096-bit PROM (512x8) | [implemented](ttl_74xx/spec/chips/ttl_74x473.md) |
| Unknown | 74x474 | 4096-bit PROM (512x8) | [implemented](ttl_74xx/spec/chips/ttl_74x474.md) |
| Unknown | 74x475 | 4096-bit PROM (512x8) | [implemented](ttl_74xx/spec/chips/ttl_74x475.md) |
| Unknown | 74x476 | 4096-bit PROM (1024x4) | [implemented](ttl_74xx/spec/chips/ttl_74x476.md) |
| Unknown | 74x477 | 4096-bit PROM (1024x4) | [implemented](ttl_74xx/spec/chips/ttl_74x477.md) |
| Unknown | 74x478 | 8192-bit PROM (1024x8) | [implemented](ttl_74xx/spec/chips/ttl_74x478.md) |
| Unknown | 74x479 | 8192-bit PROM (1024x8) | [implemented](ttl_74xx/spec/chips/ttl_74x479.md) |
| Unknown | 74x480 | single burst error recovery circuit | [implemented](ttl_74xx/spec/chips/ttl_74x480.md) |
| Unknown | 74x481 | 4-bit slice cascadable processor elements | [implemented](ttl_74xx/spec/chips/ttl_74x481.md) |
| Unknown | 74x482 | 4-bit slice expandable control elements | [implemented](ttl_74xx/spec/chips/ttl_74x482.md) |
| Unknown | 74x484 | BCD-to-binary converter | [implemented](ttl_74xx/spec/chips/ttl_74x484.md) |
| Unknown | 74x485 | binary-to-BCD converter | [implemented](ttl_74xx/spec/chips/ttl_74x485.md) |
| Unknown | 74x488 | IEEE-488 bus interface | [implemented](ttl_74xx/spec/chips/ttl_74x488.md) |
| Unknown | 74x490 | dual decade counter | [implemented](ttl_74xx/spec/chips/ttl_74x490.md) |
| Unknown | 74x491 | 10-bit binary up/down counter, limited preset | [implemented](ttl_74xx/spec/chips/ttl_74x491.md) |
| Unknown | 74x498 | 8-bit bidirectional shift register, parallel inputs | [implemented](ttl_74xx/spec/chips/ttl_74x498.md) |
| Unknown | 74x500 | 6-bit flash analog-to-digital converter (ADC) | [excluded](ttl_74xx/spec/chips/ttl_74x500.md) |
| Unknown | 74x502 | 8-bit successive approximation register | [implemented](ttl_74xx/spec/chips/ttl_74x502.md) |
| Unknown | 74x503 | 8-bit successive approximation register with expansion control | [implemented](ttl_74xx/spec/chips/ttl_74x503.md) |
| Unknown | 74x504 | 12-bit successive approximation register with expansion control | [implemented](ttl_74xx/spec/chips/ttl_74x504.md) |
| Unknown | 74x505 | 8-bit successive approximation ADC | [excluded](ttl_74xx/spec/chips/ttl_74x505.md) |
| Unknown | 74x508 | 8-bit multiplier/divider | [implemented](ttl_74xx/spec/chips/ttl_74x508.md) |
| Unknown | 74x515 | programmable mapping decoder (2-to-4 line decoder with 9 programmable enable inputs) | [implemented](ttl_74xx/spec/chips/ttl_74x515.md) |
| Unknown | 74x516 | 16-bit multiplier/divider | [implemented](ttl_74xx/spec/chips/ttl_74x516.md) |
| Unknown | 74x518 | 8-bit comparator | [implemented](ttl_74xx/spec/chips/ttl_74x518.md) |
| Unknown | 74x519 | 8-bit comparator | [implemented](ttl_74xx/spec/chips/ttl_74x519.md) |
| Unknown | 74x520 | 8-bit comparator, inverting output | [implemented](ttl_74xx/spec/chips/ttl_74x520.md) |
| Unknown | 74x521 | 8-bit comparator, inverting output | [implemented](ttl_74xx/spec/chips/ttl_74x521.md) |
| Unknown | 74x522 | 8-bit comparator, inverting output | [implemented](ttl_74xx/spec/chips/ttl_74x522.md) |
| Unknown | 74x524 | 8-bit registered comparator | [implemented](ttl_74xx/spec/chips/ttl_74x524.md) |
| Unknown | 74x525 | 16-bit programmable counter | [implemented](ttl_74xx/spec/chips/ttl_74x525.md) |
| Unknown | 74x526 | fuse programmable identity comparator, 16-bit | [implemented](ttl_74xx/spec/chips/ttl_74x526.md) |
| Unknown | 74x527 | fuse programmable identity comparator, 8-bit + 4-bit conventional Identity comparator | [implemented](ttl_74xx/spec/chips/ttl_74x527.md) |
| Unknown | 74x528 | fuse programmable Identity comparator, 12-bit | [implemented](ttl_74xx/spec/chips/ttl_74x528.md) |
| Unknown | 74x531 | octal transparent latch | [implemented](ttl_74xx/spec/chips/ttl_74x531.md) |
| Unknown | 74x532 | octal register | [implemented](ttl_74xx/spec/chips/ttl_74x532.md) |
| Unknown | 74x533 | octal D-type transparent latch, inverting outputs | [implemented](ttl_74xx/spec/chips/ttl_74x533.md) |
| Unknown | 74x534 | octal D-type edge-triggered flip-flop, inverting outputs, shared clock and output enable | [implemented](ttl_74xx/spec/chips/ttl_74x534.md) |
| Unknown | 74x535 | octal transparent latch, inverting outputs | [implemented](ttl_74xx/spec/chips/ttl_74x535.md) |
| Unknown | 74x536 | octal register, inverting outputs | [implemented](ttl_74xx/spec/chips/ttl_74x536.md) |
| Unknown | 74x537 | BCD to decimal decoder | [implemented](ttl_74xx/spec/chips/ttl_74x537.md) |
| Unknown | 74x538 | 3-to-8 line decoder/demultiplexer | [implemented](ttl_74xx/spec/chips/ttl_74x538.md) |
| Unknown | 74x539 | dual 2-to-4 line decoder/demultiplexer | [implemented](ttl_74xx/spec/chips/ttl_74x539.md) |
| Unknown | 74x540 | octal buffer, inverting outputs | [implemented](ttl_74xx/spec/chips/ttl_74x540.md) |
| Unknown | 74x541 | octal buffer, non-inverting outputs | [implemented](ttl_74xx/spec/chips/ttl_74x541.md) |
| Unknown | 74x543 | octal registered transceiver, non-inverting | [implemented](ttl_74xx/spec/chips/ttl_74x543.md) |
| Unknown | 74x544 | octal registered transceiver, inverting | [implemented](ttl_74xx/spec/chips/ttl_74x544.md) |
| Unknown | 74x545 | octal bidirectional transceiver, non-inverting | [implemented](ttl_74xx/spec/chips/ttl_74x545.md) |
| Unknown | 74x546 | 8-bit bidirectional registered transceiver, non-inverting | [implemented](ttl_74xx/spec/chips/ttl_74x546.md) |
| Unknown | 74LS547 | 8-bit bidirectional latched transceiver, non-inverting | [implemented](ttl_74xx/spec/chips/ttl_74ls547.md) |
| Unknown | 74LS548 | 8-bit two-stage pipelined register | [implemented](ttl_74xx/spec/chips/ttl_74ls548.md) |
| Unknown | 74x549 | 8-bit two-stage pipelined latch | [implemented](ttl_74xx/spec/chips/ttl_74x549.md) |
| Unknown | 74x550 | octal registered transceiver with status flags, non-inverting | [implemented](ttl_74xx/spec/chips/ttl_74x550.md) |
| Unknown | 74x551 | octal registered transceiver with status flags, inverting | [implemented](ttl_74xx/spec/chips/ttl_74x551.md) |
| Unknown | 74x552 | octal registered transceiver with parity and flags | [implemented](ttl_74xx/spec/chips/ttl_74x552.md) |
| Unknown | 74x556 | 16x16-bit multiplier slice | [implemented](ttl_74xx/spec/chips/ttl_74x556.md) |
| Unknown | 74x557 | 8-bit by 8-bit multiplier | [implemented](ttl_74xx/spec/chips/ttl_74x557.md) |
| Unknown | 74x558 | 8-bit by 8-bit multiplier | [implemented](ttl_74xx/spec/chips/ttl_74x558.md) |
| Unknown | 74x559 | 8-bit expandable two's complement multiplier/divider | [implemented](ttl_74xx/spec/chips/ttl_74x559.md) |
| Unknown | 74x560 | 4-bit decade counter | [implemented](ttl_74xx/spec/chips/ttl_74x560.md) |
| Unknown | 74x561 | synchronous 4-bit binary counter | [implemented](ttl_74xx/spec/chips/ttl_74x561.md) |
| Unknown | 74x563 | octal D-type transparent latch, inverting outputs | [implemented](ttl_74xx/spec/chips/ttl_74x563.md) |
| Unknown | 74x564 | octal D-type edge-triggered flip-flop, inverting outputs, shared clock and output enable | [implemented](ttl_74xx/spec/chips/ttl_74x564.md) |
| Unknown | 74x566 | 8-bit bidirectional registered transceiver, inverting | [implemented](ttl_74xx/spec/chips/ttl_74x566.md) |
| Unknown | 74x567 | 8-bit bidirectional latched transceiver, inverting | [implemented](ttl_74xx/spec/chips/ttl_74x567.md) |
| Unknown | 74x568 | decade up/down counter | [implemented](ttl_74xx/spec/chips/ttl_74x568.md) |
| Unknown | 74x569 | binary up/down counter | [implemented](ttl_74xx/spec/chips/ttl_74x569.md) |
| Unknown | 74x570 | 2048-bit PROM (512x4) | [implemented](ttl_74xx/spec/chips/ttl_74x570.md) |
| Unknown | 74x571 | 2048-bit PROM (512x4) | [implemented](ttl_74xx/spec/chips/ttl_74x571.md) |
| Unknown | 74x572 | 4096-bit PROM (1024x4) | [implemented](ttl_74xx/spec/chips/ttl_74x572.md) |
| Unknown | 74x573 | octal D-type transparent latch | [implemented](ttl_74xx/spec/chips/ttl_74x573.md) |
| Unknown | 74x574 | octal D-type edge-triggered flip-flop | [implemented](ttl_74xx/spec/chips/ttl_74x574.md) |
| Unknown | 74x575 | octal D-type edge-triggered flip-flop, synchronous clear | [implemented](ttl_74xx/spec/chips/ttl_74x575.md) |
| Unknown | 74x576 | octal D-type edge-triggered flip-flop, inverting outputs | [implemented](ttl_74xx/spec/chips/ttl_74x576.md) |
| Unknown | 74x577 | octal D-type edge-triggered flip-flop, synchronous clear, inverting outputs | [implemented](ttl_74xx/spec/chips/ttl_74x577.md) |
| Unknown | 74x579 | 8-bit bidirectional binary counter | [implemented](ttl_74xx/spec/chips/ttl_74x579.md) |
| Unknown | 74x580 | octal D-type transparent latch, inverting outputs | [implemented](ttl_74xx/spec/chips/ttl_74x580.md) |
| Unknown | 74x582 | 4-bit BCD arithmetic logic unit | [implemented](ttl_74xx/spec/chips/ttl_74x582.md) |
| Unknown | 74x583 | 4-bit BCD adder | [implemented](ttl_74xx/spec/chips/ttl_74x583.md) |
| Unknown | 74x588 | octal bidirectional transceiver with IEEE-488 termination resistors | [implemented](ttl_74xx/spec/chips/ttl_74x588.md) |
| Unknown | 74x589 | 8-bit shift register, input latch | [implemented](ttl_74xx/spec/chips/ttl_74x589.md) |
| Unknown | 74x590 | 8-bit binary counter, output registers | [implemented](ttl_74xx/spec/chips/ttl_74x590.md) |
| Unknown | 74x591 | 8-bit binary counter, output registers | [implemented](ttl_74xx/spec/chips/ttl_74x591.md) |
| Unknown | 74x592 | 8-bit binary counter, input registers | [implemented](ttl_74xx/spec/chips/ttl_74x592.md) |
| Unknown | 74x593 | 8-bit binary counter, input registers | [implemented](ttl_74xx/spec/chips/ttl_74x593.md) |
| Unknown | 74x594 | 8-bit shift registers, serial-in, parallel-out, output latches | [implemented](ttl_74xx/spec/chips/ttl_74x594.md) |
| Unknown | 74x595 | 8-bit shift registers, serial-in, parallel-out, output latches, output enable | [implemented](ttl_74xx/spec/chips/ttl_74x595.md) |
| Unknown | 74x596 | 8-bit shift registers, serial-in, parallel-out, output latches, output enable | [implemented](ttl_74xx/spec/chips/ttl_74x596.md) |
| Unknown | 74x597 | 8-bit shift registers, parallel-in, serial-out, input latches | [implemented](ttl_74xx/spec/chips/ttl_74x597.md) |
| Unknown | 74x598 | 8-bit shift register, selectable parallel-in/out input latches | [implemented](ttl_74xx/spec/chips/ttl_74x598.md) |
| Unknown | 74x599 | 8-bit shift registers, serial-in, parallel-out, output latches | [implemented](ttl_74xx/spec/chips/ttl_74x599.md) |
| Unknown | 74x600 | dynamic memory refresh controller, transparent and burst modes, for 4K or 16K dRAM | [implemented](ttl_74xx/spec/chips/ttl_74x600.md) |
| Unknown | 74x601 | dynamic memory refresh controller, transparent and burst modes, for 64K dRAM | [implemented](ttl_74xx/spec/chips/ttl_74x601.md) |
| Unknown | 74x602 | dynamic memory refresh controller, cycle steal and burst modes, for 4K or 16K dRAM | [implemented](ttl_74xx/spec/chips/ttl_74x602.md) |
| Unknown | 74x603 | dynamic memory refresh controller, cycle steal and burst modes, for 64K dRAM | [implemented](ttl_74xx/spec/chips/ttl_74x603.md) |
| Unknown | 74x604 | octal 2-input multiplexer, latch, high-speed | [implemented](ttl_74xx/spec/chips/ttl_74x604.md) |
| Unknown | 74x605 | octal 2-input multiplexer, latch, high-speed | [implemented](ttl_74xx/spec/chips/ttl_74x605.md) |
| Unknown | 74x606 | octal 2-input multiplexer, latch, glitch-free | [implemented](ttl_74xx/spec/chips/ttl_74x606.md) |
| Unknown | 74x607 | octal 2-input multiplexer, latch, glitch-free | [implemented](ttl_74xx/spec/chips/ttl_74x607.md) |
| Unknown | 74x608 | memory cycle controller | [implemented](ttl_74xx/spec/chips/ttl_74x608.md) |
| Unknown | 74x610 | memory mapper, latched | [implemented](ttl_74xx/spec/chips/ttl_74x610.md) |
| Unknown | 74x611 | memory mapper, latched | [implemented](ttl_74xx/spec/chips/ttl_74x611.md) |
| Unknown | 74x612 | memory mapper | [implemented](ttl_74xx/spec/chips/ttl_74x612.md) |
| Unknown | 74x613 | memory mapper | [implemented](ttl_74xx/spec/chips/ttl_74x613.md) |
| Unknown | 74x614 | octal bus transceiver and register, inverting | [implemented](ttl_74xx/spec/chips/ttl_74x614.md) |
| Unknown | 74x615 | octal bus transceiver and register, non-inverting | [implemented](ttl_74xx/spec/chips/ttl_74x615.md) |
| Unknown | 74x616 | 16-bit parallel error detection and correction | [implemented](ttl_74xx/spec/chips/ttl_74x616.md) |
| Unknown | 74x617 | 16-bit parallel error detection and correction | [implemented](ttl_74xx/spec/chips/ttl_74x617.md) |
| Unknown | 74x620 | octal bus transceiver, inverting | [implemented](ttl_74xx/spec/chips/ttl_74x620.md) |
| Unknown | 74x621 | octal bus transceiver, non-inverting | [implemented](ttl_74xx/spec/chips/ttl_74x621.md) |
| Unknown | 74x622 | octal bus transceiver, inverting | [implemented](ttl_74xx/spec/chips/ttl_74x622.md) |
| Unknown | 74x623 | octal bus transceiver, non-inverting | [implemented](ttl_74xx/spec/chips/ttl_74x623.md) |
| Unknown | 74x624 | voltage-controlled oscillator, enable control, range control, two-phase outputs | [excluded](ttl_74xx/spec/chips/ttl_74x624.md) |
| Unknown | 74x625 | dual voltage-controlled oscillator, two-phase outputs | [excluded](ttl_74xx/spec/chips/ttl_74x625.md) |
| Unknown | 74x626 | dual voltage-controlled oscillator, enable control, two-phase outputs | [excluded](ttl_74xx/spec/chips/ttl_74x626.md) |
| Unknown | 74x627 | dual voltage-controlled oscillator | [excluded](ttl_74xx/spec/chips/ttl_74x627.md) |
| Unknown | 74x628 | voltage-controlled oscillator, enable control, range control, external temperature compensation, two-phase outputs | [excluded](ttl_74xx/spec/chips/ttl_74x628.md) |
| Unknown | 74x629 | dual voltage-controlled oscillator, enable control, range control | [excluded](ttl_74xx/spec/chips/ttl_74x629.md) |
| Unknown | 74x630 | 16-bit error detection and correction (EDAC) | [implemented](ttl_74xx/spec/chips/ttl_74x630.md) |
| Unknown | 74x631 | 16-bit error detection and correction | [implemented](ttl_74xx/spec/chips/ttl_74x631.md) |
| Unknown | 74x632 | 32-bit parallel error detection and correction, byte-write | [implemented](ttl_74xx/spec/chips/ttl_74x632.md) |
| Unknown | 74x633 | 32-bit parallel error detection and correction, byte-write | [implemented](ttl_74xx/spec/chips/ttl_74x633.md) |
| Unknown | 74x634 | 32-bit parallel error detection and correction | [implemented](ttl_74xx/spec/chips/ttl_74x634.md) |
| Unknown | 74x635 | 32-bit parallel error detection and correction | [implemented](ttl_74xx/spec/chips/ttl_74x635.md) |
| Unknown | 74x636 | 8-bit parallel error detection and correction | [implemented](ttl_74xx/spec/chips/ttl_74x636.md) |
| Unknown | 74x637 | 8-bit parallel error detection and correction | [implemented](ttl_74xx/spec/chips/ttl_74x637.md) |
| Unknown | 74x638 | octal bus transceiver, inverting outputs | [implemented](ttl_74xx/spec/chips/ttl_74x638.md) |
| Unknown | 74x639 | octal bus transceiver, non-inverting outputs | [implemented](ttl_74xx/spec/chips/ttl_74x639.md) |
| Unknown | 74x640 | octal bus transceiver, inverting outputs | [implemented](ttl_74xx/spec/chips/ttl_74x640.md) |
| Unknown | 74x641 | octal bus transceiver, non-inverting outputs | [implemented](ttl_74xx/spec/chips/ttl_74x641.md) |
| Unknown | 74x642 | octal bus transceiver, inverting outputs | [implemented](ttl_74xx/spec/chips/ttl_74x642.md) |
| Unknown | 74x643 | octal bus transceiver, mix of inverting and non-inverting outputs | [implemented](ttl_74xx/spec/chips/ttl_74x643.md) |
| Unknown | 74x644 | octal bus transceiver, mix of inverting and non-inverting outputs | [implemented](ttl_74xx/spec/chips/ttl_74x644.md) |
| Unknown | 74x645 | octal bus transceiver, non-inverting outputs | [implemented](ttl_74xx/spec/chips/ttl_74x645.md) |
| Unknown | 74x646 | octal bus transceiver/latch/multiplexer, non-inverting outputs | [implemented](ttl_74xx/spec/chips/ttl_74x646.md) |
| Unknown | 74x647 | octal bus transceiver/latch/multiplexer, non-inverting outputs | [implemented](ttl_74xx/spec/chips/ttl_74x647.md) |
| Unknown | 74x648 | octal bus transceiver/latch/multiplexer, inverting outputs | [implemented](ttl_74xx/spec/chips/ttl_74x648.md) |
| Unknown | 74x649 | octal bus transceiver/latch/multiplexer, inverting outputs | [implemented](ttl_74xx/spec/chips/ttl_74x649.md) |
| Unknown | 74x651 | octal bus transceiver/register, inverting outputs | [implemented](ttl_74xx/spec/chips/ttl_74x651.md) |
| Unknown | 74x652 | octal bus transceiver/register, non-inverting outputs | [implemented](ttl_74xx/spec/chips/ttl_74x652.md) |
| Unknown | 74x653 | octal bus transceiver/register, inverting outputs | [implemented](ttl_74xx/spec/chips/ttl_74x653.md) |
| Unknown | 74x654 | octal bus transceiver/register, non-inverting outputs | [implemented](ttl_74xx/spec/chips/ttl_74x654.md) |
| Unknown | 74x655 | octal buffer / line driver with parity, inverting | [implemented](ttl_74xx/spec/chips/ttl_74x655.md) |
| Unknown | 74x656 | octal buffer / line driver with parity, non-inverting | [implemented](ttl_74xx/spec/chips/ttl_74x656.md) |
| Unknown | 74x657 | octal bidirectional transceiver with 8-bit parity generator/checker | [implemented](ttl_74xx/spec/chips/ttl_74x657.md) |
| Unknown | 74x658 | octal bus transceiver, parity, inverting | [implemented](ttl_74xx/spec/chips/ttl_74x658.md) |
| Unknown | 74x659 | octal bus transceiver, parity, non-inverting | [implemented](ttl_74xx/spec/chips/ttl_74x659.md) |
| Unknown | 74x664 | octal bus transceiver, parity, inverting | [implemented](ttl_74xx/spec/chips/ttl_74x664.md) |
| Unknown | 74x665 | octal bus transceiver, parity, non-inverting | [implemented](ttl_74xx/spec/chips/ttl_74x665.md) |
| Unknown | 74x666 | 8-bit D-type transparent read-back latch, non-inverting | [implemented](ttl_74xx/spec/chips/ttl_74x666.md) |
| Unknown | 74x667 | 8-bit D-type transparent read-back latch, inverting | [implemented](ttl_74xx/spec/chips/ttl_74x667.md) |
| Unknown | 74x668 | synchronous 4-bit decade up/down counter | [implemented](ttl_74xx/spec/chips/ttl_74x668.md) |
| Unknown | 74x669 | synchronous 4-bit binary up/down counter | [implemented](ttl_74xx/spec/chips/ttl_74x669.md) |
| Unknown | 74x670 | 16-bit register file (4x4) | [implemented](ttl_74xx/spec/chips/ttl_74x670.md) |
| Unknown | 74x671 | 4-bit bidirectional shift register/latch/multiplexer, direct clear | [implemented](ttl_74xx/spec/chips/ttl_74x671.md) |
| Unknown | 74x672 | 4-bit bidirectional shift register/latch/multiplexer, synchronous clear | [implemented](ttl_74xx/spec/chips/ttl_74x672.md) |
| Unknown | 74x673 | 16-bit serial-in, serial/parallel-out shift register, output storage registers | [implemented](ttl_74xx/spec/chips/ttl_74x673.md) |
| Unknown | 74x674 | 16-bit parallel-in, serial-out shift register | [implemented](ttl_74xx/spec/chips/ttl_74x674.md) |
| Unknown | 74x675 | 16-bit serial-in, serial/parallel-out shift register | [implemented](ttl_74xx/spec/chips/ttl_74x675.md) |
| Unknown | 74x676 | 16-bit serial/parallel-in, serial-out shift register | [implemented](ttl_74xx/spec/chips/ttl_74x676.md) |
| Unknown | 74x677 | 16-bit address comparator, enable | [implemented](ttl_74xx/spec/chips/ttl_74x677.md) |
| Unknown | 74x678 | 16-bit address comparator, latch | [implemented](ttl_74xx/spec/chips/ttl_74x678.md) |
| Unknown | 74x679 | 12-bit address comparator, latch | [implemented](ttl_74xx/spec/chips/ttl_74x679.md) |
| Unknown | 74x680 | 12-bit address comparator, enable | [implemented](ttl_74xx/spec/chips/ttl_74x680.md) |
| Unknown | 74x681 | 4-bit parallel binary accumulator | [implemented](ttl_74xx/spec/chips/ttl_74x681.md) |
| Unknown | 74x682 | 8-bit magnitude comparator, P>Q output | [implemented](ttl_74xx/spec/chips/ttl_74x682.md) |
| Unknown | 74x683 | 8-bit magnitude comparator, P>Q output | [implemented](ttl_74xx/spec/chips/ttl_74x683.md) |
| Unknown | 74x684 | 8-bit magnitude comparator, P>Q output | [implemented](ttl_74xx/spec/chips/ttl_74x684.md) |
| Unknown | 74x685 | 8-bit magnitude comparator, P>Q output | [implemented](ttl_74xx/spec/chips/ttl_74x685.md) |
| Unknown | 74x686 | 8-bit magnitude comparator, P>Q output, enable | [implemented](ttl_74xx/spec/chips/ttl_74x686.md) |
| Unknown | 74x687 | 8-bit magnitude comparator, P>Q output, enable | [implemented](ttl_74xx/spec/chips/ttl_74x687.md) |
| Unknown | 74x688 | 8-bit magnitude comparator, enable | [implemented](ttl_74xx/spec/chips/ttl_74x688.md) |
| Unknown | 74x689 | 8-bit magnitude comparator, enable | [implemented](ttl_74xx/spec/chips/ttl_74x689.md) |
| Unknown | 74x690 | 4-bit decimal counter/latch/multiplexer, asynchronous clear | [implemented](ttl_74xx/spec/chips/ttl_74x690.md) |
| Unknown | 74x691 | 4-bit binary counter/latch/multiplexer, asynchronous clear | [implemented](ttl_74xx/spec/chips/ttl_74x691.md) |
| Unknown | 74x692 | 4-bit decimal counter/latch/multiplexer, synchronous clear | [implemented](ttl_74xx/spec/chips/ttl_74x692.md) |
| Unknown | 74x693 | 4-bit binary counter/latch/multiplexer, synchronous clear | [implemented](ttl_74xx/spec/chips/ttl_74x693.md) |
| Unknown | 74x694 | 4-bit decimal counter/latch/multiplexer, synchronous and asynchronous clears | [pending](ttl_74xx/spec/chips/ttl_74x694.md) |
| Unknown | 74x695 | 4-bit binary counter/latch/multiplexer, synchronous and asynchronous clears | [pending](ttl_74xx/spec/chips/ttl_74x695.md) |
| Unknown | 74x696 | 4-bit decimal counter/register/multiplexer, asynchronous clear | [implemented](ttl_74xx/spec/chips/ttl_74x696.md) |
| Unknown | 74x697 | 4-bit binary counter/register/multiplexer, asynchronous clear | [implemented](ttl_74xx/spec/chips/ttl_74x697.md) |
| Unknown | 74x698 | 4-bit decimal counter/register/multiplexer, synchronous clear | [implemented](ttl_74xx/spec/chips/ttl_74x698.md) |
| Unknown | 74x699 | 4-bit binary counter/register/multiplexer, synchronous clear | [implemented](ttl_74xx/spec/chips/ttl_74x699.md) |
| Unknown | 74x700 | octal dRAM driver, inverting | [implemented](ttl_74xx/spec/chips/ttl_74x700.md) |
| Unknown | 74x701 | 8-bit register/counter/comparator | [pending](ttl_74xx/spec/chips/ttl_74x701.md) |
| Unknown | 74x702 | 8-bit registered read-back transceiver | [pending](ttl_74xx/spec/chips/ttl_74x702.md) |
| Unknown | 74x705 | arithmetic logic unit for digital signal processing applications | [pending](ttl_74xx/spec/chips/ttl_74x705.md) |
| Unknown | 74x707 | 8-bit TTL-ECL shift register | [pending](ttl_74xx/spec/chips/ttl_74x707.md) |
| Unknown | 74x708 | 576-bit FIFO memory (64x9) | [implemented](ttl_74xx/spec/chips/ttl_74x708.md) |
| Unknown | 74x710 | 8-bit single-supply TTL-ECL shift register | [pending](ttl_74xx/spec/chips/ttl_74x710.md) |
| Unknown | 74x711 | quint 2-to-1 multiplexers | [implemented](ttl_74xx/spec/chips/ttl_74x711.md) |
| Unknown | 74x712 | quint 3-to-1 multiplexers | [implemented](ttl_74xx/spec/chips/ttl_74x712.md) |
| Unknown | 74x715 | programmable video sync generator | [pending](ttl_74xx/spec/chips/ttl_74x715.md) |
| Unknown | 74x716 | programmable decade counter | [implemented](ttl_74xx/spec/chips/ttl_74x716.md) |
| Unknown | 74x718 | programmable binary counter | [implemented](ttl_74xx/spec/chips/ttl_74x718.md) |
| Unknown | 74x723 | 576-bit FIFO memory (64x9) | [implemented](ttl_74xx/spec/chips/ttl_74x723.md) |
| Unknown | 74x724 | voltage-controlled multivibrator | [excluded](ttl_74xx/spec/chips/ttl_74x724.md) |
| Unknown | 74x725 | 4608-bit FIFO memory (512x9) | [implemented](ttl_74xx/spec/chips/ttl_74x725.md) |
| Unknown | 74x730 | octal dRAM driver, inverting | [implemented](ttl_74xx/spec/chips/ttl_74x730.md) |
| Unknown | 74x731 | octal dRAM driver, non-inverting | [implemented](ttl_74xx/spec/chips/ttl_74x731.md) |
| Unknown | 74x732 | 4-bit 3-bus multiplexer, inverting | [implemented](ttl_74xx/spec/chips/ttl_74x732.md) |
| Unknown | 74x733 | 4-bit 3-bus multiplexer, non-inverting | [implemented](ttl_74xx/spec/chips/ttl_74x733.md) |
| Unknown | 74x734 | octal dRAM driver, non-inverting | [implemented](ttl_74xx/spec/chips/ttl_74x734.md) |
| Unknown | 74x740 | dual 4-bit line driver, inverting | [implemented](ttl_74xx/spec/chips/ttl_74x740.md) |
| Unknown | 74x741 | dual 4-bit line driver, non-inverting, complementary enable inputs | [implemented](ttl_74xx/spec/chips/ttl_74x741.md) |
| Unknown | 74x742 | octal line driver, inverting | [implemented](ttl_74xx/spec/chips/ttl_74x742.md) |
| Unknown | 74x743 | octal line driver, non-inverting | [implemented](ttl_74xx/spec/chips/ttl_74x743.md) |
| Unknown | 74x744 | dual 4-bit line driver, non-inverting | [implemented](ttl_74xx/spec/chips/ttl_74x744.md) |
| Unknown | 74x746 | octal buffer / line driver, inverting | [implemented](ttl_74xx/spec/chips/ttl_74x746.md) |
| Unknown | 74x747 | octal buffer / line driver, non-inverting | [implemented](ttl_74xx/spec/chips/ttl_74x747.md) |
| Unknown | 74x748 | 8 to 3-line priority encoder (glitch-less) | [implemented](ttl_74xx/spec/chips/ttl_74x748.md) |
| Unknown | 74x756 | octal buffer/line driver, inverting outputs | [implemented](ttl_74xx/spec/chips/ttl_74x756.md) |
| Unknown | 74x757 | octal buffer/line driver, non-inverting outputs, complementary enable inputs | [implemented](ttl_74xx/spec/chips/ttl_74x757.md) |
| Unknown | 74x758 | quadruple bus transceivers, inverting outputs | [implemented](ttl_74xx/spec/chips/ttl_74x758.md) |
| Unknown | 74x759 | quadruple bus transceivers, non-inverting outputs | [implemented](ttl_74xx/spec/chips/ttl_74x759.md) |
| Unknown | 74x760 | octal buffer/line driver, non-inverting outputs | [implemented](ttl_74xx/spec/chips/ttl_74x760.md) |
| Unknown | 74x762 | octal buffer/line driver, inverting and non-inverting outputs | [implemented](ttl_74xx/spec/chips/ttl_74x762.md) |
| Unknown | 74x763 | octal buffer/line driver, inverting outputs, complementary enable inputs | [implemented](ttl_74xx/spec/chips/ttl_74x763.md) |
| Unknown | 74x764 | dual-port dRAM controller | [pending](ttl_74xx/spec/chips/ttl_74x764.md) |
| Unknown | 74x765 | dual-port dRAM controller with address latch | [pending](ttl_74xx/spec/chips/ttl_74x765.md) |
| Unknown | 74x776 | 8-bit latched transceiver for FutureBus | [pending](ttl_74xx/spec/chips/ttl_74x776.md) |
| Unknown | 74x777 | triple latched transceiver | [pending](ttl_74xx/spec/chips/ttl_74x777.md) |
| Unknown | 74x779 | 8-bit bidirectional binary counter | [implemented](ttl_74xx/spec/chips/ttl_74x779.md) |
| Unknown | 74x783 | synchronous address multiplexer for display systems | [pending](ttl_74xx/spec/chips/ttl_74x783.md) |
| Unknown | 74x784 | 8-bit serial/parallel multiplier with adder/subtractor | [pending](ttl_74xx/spec/chips/ttl_74x784.md) |
| Unknown | 74x785 | synchronous address multiplexer for display systems with 256-column refresh | [pending](ttl_74xx/spec/chips/ttl_74x785.md) |
| Unknown | 74x786 | 4-input asynchronous bus arbiter | [pending](ttl_74xx/spec/chips/ttl_74x786.md) |
| Unknown | 74x790 | error detection and correction (EDAC) | [pending](ttl_74xx/spec/chips/ttl_74x790.md) |
| Unknown | 74x793 | 8-bit latch, readback | [implemented](ttl_74xx/spec/chips/ttl_74x793.md) |
| Unknown | 74x794 | 8-bit register, readback | [implemented](ttl_74xx/spec/chips/ttl_74x794.md) |
| Unknown | 74x795 | octal buffer, non-inverting, shared enable | [implemented](ttl_74xx/spec/chips/ttl_74x795.md) |
| Unknown | 74x796 | octal buffer, inverting, shared enable | [implemented](ttl_74xx/spec/chips/ttl_74x796.md) |
| Unknown | 74x797 | octal buffer, non-inverting, enable for 4 buffers each | [implemented](ttl_74xx/spec/chips/ttl_74x797.md) |
| Unknown | 74x798 | octal buffer, inverting, enable for 4 buffers each | [implemented](ttl_74xx/spec/chips/ttl_74x798.md) |
| Unknown | 74x800 | triple 4-input AND/NAND drivers | [implemented](ttl_74xx/spec/chips/ttl_74x800.md) |
| Unknown | 74x802 | triple 4-input OR/NOR drivers | [implemented](ttl_74xx/spec/chips/ttl_74x802.md) |
| Unknown | 74x803 | quad D flip flops with matched propagation delays | [implemented](ttl_74xx/spec/chips/ttl_74x803.md) |
| Unknown | 74x804 | hex 2-input NAND drivers | [implemented](ttl_74xx/spec/chips/ttl_74x804.md) |
| Unknown | 74x805 | hex 2-input NOR drivers | [implemented](ttl_74xx/spec/chips/ttl_74x805.md) |
| Unknown | 74x807 | 1-to-10 clock driver | [implemented](ttl_74xx/spec/chips/ttl_74x807.md) |
| Unknown | 74x808 | hex 2-input AND drivers | [implemented](ttl_74xx/spec/chips/ttl_74x808.md) |
| Unknown | 74x810 | quad 2-input XNOR gates | [implemented](ttl_74xx/spec/chips/ttl_74x810.md) |
| Unknown | 74x811 | quad 2-input XNOR gates | [implemented](ttl_74xx/spec/chips/ttl_74x811.md) |
| Unknown | 74x817 | GTL+ to LV-TTL 1-to-6 fanout / LV-TTL to GTL+ 1-to-2 fanout driver | [implemented](ttl_74xx/spec/chips/ttl_74x817.md) |
| Unknown | 74x818 | 8-bit diagnostic register | [implemented](ttl_74xx/spec/chips/ttl_74x818.md) |
| Unknown | 74x819 | 8-bit diagnostic / pipeline register | [pending](ttl_74xx/spec/chips/ttl_74x819.md) |
| Unknown | 74x821 | 10-bit bus interface flip-flop | [implemented](ttl_74xx/spec/chips/ttl_74x821.md) |
| Unknown | 74x822 | 10-bit bus interface flip-flop, inverting inputs | [implemented](ttl_74xx/spec/chips/ttl_74x822.md) |
| Unknown | 74x823 | 9-bit D-type flip-flops, clear and clock enable inputs | [implemented](ttl_74xx/spec/chips/ttl_74x823.md) |
| Unknown | 74x824 | 9-bit D-type flip-flops, clear and clock enable inputs, inverting inputs | [implemented](ttl_74xx/spec/chips/ttl_74x824.md) |
| Unknown | 74x825 | 8-bit D-type flip-flop, clear and clock enable inputs | [implemented](ttl_74xx/spec/chips/ttl_74x825.md) |
| Unknown | 74x826 | 8-bit D-type flip-flop, clear and clock enable inputs, inverting inputs | [implemented](ttl_74xx/spec/chips/ttl_74x826.md) |
| Unknown | 74x827 | 10-bit buffer, non-inverting | [implemented](ttl_74xx/spec/chips/ttl_74x827.md) |
| Unknown | 74x828 | 10-bit buffer, inverting | [implemented](ttl_74xx/spec/chips/ttl_74x828.md) |
| Unknown | 74x832 | hex 2-input OR drivers | [implemented](ttl_74xx/spec/chips/ttl_74x832.md) |
| Unknown | 74x833 | 8-bit to 9-bit bus transceiver with parity register, non-inverting | [implemented](ttl_74xx/spec/chips/ttl_74x833.md) |
| Unknown | 74x834 | 8-bit to 9-bit bus transceiver with parity register, inverting | [implemented](ttl_74xx/spec/chips/ttl_74x834.md) |
| Unknown | 74x835 | 8-bit shift register with 2:1 input multiplexers, one input latched, serial output | [implemented](ttl_74xx/spec/chips/ttl_74x835.md) |
| Unknown | 74x839 | field-programmable logic array 14x32x6 | [pending](ttl_74xx/spec/chips/ttl_74x839.md) |
| Unknown | 74x840 | field-programmable logic array 14x32x6 | [pending](ttl_74xx/spec/chips/ttl_74x840.md) |
| Unknown | 74x841 | 10-bit D-type flip-flop | [implemented](ttl_74xx/spec/chips/ttl_74x841.md) |
| Unknown | 74x842 | 10-bit D-type flip-flop, inverting inputs | [implemented](ttl_74xx/spec/chips/ttl_74x842.md) |
| Unknown | 74x843 | 9-bit D flip-flops, clear and set inputs | [implemented](ttl_74xx/spec/chips/ttl_74x843.md) |
| Unknown | 74x844 | 9-bit D flip-flops, clear and set inputs, inverting inputs | [implemented](ttl_74xx/spec/chips/ttl_74x844.md) |
| Unknown | 74x845 | 8-bit D flip-flops, clear and set inputs | [implemented](ttl_74xx/spec/chips/ttl_74x845.md) |
| Unknown | 74x846 | 8-bit D flip-flops, clear and set inputs, inverting inputs | [implemented](ttl_74xx/spec/chips/ttl_74x846.md) |
| Unknown | 74x848 | 8 to 3-line priority encoder (glitch-less) | [pending](ttl_74xx/spec/chips/ttl_74x848.md) |
| Unknown | 74x850 | 1 of 16 data selector/multiplexer, clocked select | [implemented](ttl_74xx/spec/chips/ttl_74x850.md) |
| Unknown | 74x851 | 1 of 16 data selector/multiplexer | [implemented](ttl_74xx/spec/chips/ttl_74x851.md) |
| Unknown | 74x852 | 8-bit universal transceiver port controller | [pending](ttl_74xx/spec/chips/ttl_74x852.md) |
| Unknown | 74x853 | 8-bit to 9-bit bus transceiver with parity latch, non-inverting | [pending](ttl_74xx/spec/chips/ttl_74x853.md) |
| Unknown | 74x854 | 8-bit to 9-bit bus transceiver with parity latch, inverting | [pending](ttl_74xx/spec/chips/ttl_74x854.md) |
| Unknown | 74x856 | 8-bit universal transceiver port controller | [pending](ttl_74xx/spec/chips/ttl_74x856.md) |
| Unknown | 74x857 | hex 2-line to 1-line multiplexer | [implemented](ttl_74xx/spec/chips/ttl_74x857.md) |
| Unknown | 74x861 | 10-bit bus transceiver, non-inverting | [implemented](ttl_74xx/spec/chips/ttl_74x861.md) |
| Unknown | 74x862 | 10-bit bus transceiver, inverting | [implemented](ttl_74xx/spec/chips/ttl_74x862.md) |
| Unknown | 74x863 | 9-bit bus transceiver, non-inverting | [implemented](ttl_74xx/spec/chips/ttl_74x863.md) |
| Unknown | 74x864 | 9-bit bus transceiver, inverting | [implemented](ttl_74xx/spec/chips/ttl_74x864.md) |
| Unknown | 74x866 | 8-bit magnitude comparator with latches | [implemented](ttl_74xx/spec/chips/ttl_74x866.md) |
| Unknown | 74x867 | synchronous 8-bit up/down counter, asynchronous clear | [implemented](ttl_74xx/spec/chips/ttl_74x867.md) |
| Unknown | 74x869 | synchronous 8-bit up/down counter, synchronous clear | [implemented](ttl_74xx/spec/chips/ttl_74x869.md) |
| Unknown | 74x870 | dual 16x4 register files | [implemented](ttl_74xx/spec/chips/ttl_74x870.md) |
| Unknown | 74x871 | dual 16x4 register files | [implemented](ttl_74xx/spec/chips/ttl_74x871.md) |
| Unknown | 74x873 | dual 4-bit transparent latch with clear | [implemented](ttl_74xx/spec/chips/ttl_74x873.md) |
| Unknown | 74x874 | dual 4-bit edge-triggered D flip-flops with clear | [implemented](ttl_74xx/spec/chips/ttl_74x874.md) |
| Unknown | 74x876 | dual 4-bit edge-triggered D flip-flops with set, inverting outputs | [implemented](ttl_74xx/spec/chips/ttl_74x876.md) |
| Unknown | 74x877 | 8-bit universal transceiver port controller | [pending](ttl_74xx/spec/chips/ttl_74x877.md) |
| Unknown | 74x878 | dual 4-bit D-type flip-flop, synchronous clear, non-inverting outputs | [implemented](ttl_74xx/spec/chips/ttl_74x878.md) |
| Unknown | 74x879 | dual 4-bit D-type flip-flop, synchronous clear, inverting outputs | [implemented](ttl_74xx/spec/chips/ttl_74x879.md) |
| Unknown | 74x880 | dual 4-bit transparent latch with clear, inverting outputs | [implemented](ttl_74xx/spec/chips/ttl_74x880.md) |
| Unknown | 74x881 | 4-bit arithmetic logic unit | [implemented](ttl_74xx/spec/chips/ttl_74x881.md) |
| Unknown | 74x882 | 32-bit lookahead carry generator | [implemented](ttl_74xx/spec/chips/ttl_74x882.md) |
| Unknown | 74x885 | 8-bit magnitude comparator | [implemented](ttl_74xx/spec/chips/ttl_74x885.md) |
| Unknown | 74x887 | 8-bit processor element (non-cascadable version of 74x888) | [pending](ttl_74xx/spec/chips/ttl_74x887.md) |
| Unknown | 74x888 | 8-bit processor slice | [pending](ttl_74xx/spec/chips/ttl_74x888.md) |
| Unknown | 74x889 | 8-bit processor slice | [pending](ttl_74xx/spec/chips/ttl_74x889.md) |
| Unknown | 74x890 | microoperation sequencer | [pending](ttl_74xx/spec/chips/ttl_74x890.md) |
| Unknown | 74x891 | microoperation sequencer | [pending](ttl_74xx/spec/chips/ttl_74x891.md) |
| Unknown | 74x895 | 8-bit memory address generator | [pending](ttl_74xx/spec/chips/ttl_74x895.md) |
| Unknown | 74x897 | 16-bit parallel/serial barrel shifter | [pending](ttl_74xx/spec/chips/ttl_74x897.md) |
| Unknown | 74x899 | 9-bit latchable transceiver with parity generator / checker | [pending](ttl_74xx/spec/chips/ttl_74x899.md) |
| Unknown | 74x900 | quad 2-input NAND gate | [implemented](ttl_74xx/spec/chips/ttl_74x900.md) |
| Unknown | 74x901 | hex inverting TTL buffer | [implemented](ttl_74xx/spec/chips/ttl_74x901.md) |
| Unknown | 74x904 | hex non-inverting PMOS buffer | [implemented](ttl_74xx/spec/chips/ttl_74x904.md) |
| Unknown | 74x905 | 12-bit successive approximation register | [pending](ttl_74xx/spec/chips/ttl_74x905.md) |
| Unknown | 74x906 | hex open drain n-channel buffers | [implemented](ttl_74xx/spec/chips/ttl_74x906.md) |
| Unknown | 74x907 | hex open drain p-channel buffers | [implemented](ttl_74xx/spec/chips/ttl_74x907.md) |
| Unknown | 74x908 | dual 2-input NAND 30 V / 250 mA relay driver | [implemented](ttl_74xx/spec/chips/ttl_74x908.md) |
| Unknown | 74x909 | quad voltage comparator | [excluded](ttl_74xx/spec/chips/ttl_74x909.md) |
| Unknown | 74x910 | 256-bit RAM (64x4) | [implemented](ttl_74xx/spec/chips/ttl_74x910.md) |
| Unknown | 74x911 | 4-digit expandable display controller | [implemented](ttl_74xx/spec/chips/ttl_74x911.md) |
| Unknown | 74x912 | 6-digit BCD display controller and driver | [implemented](ttl_74xx/spec/chips/ttl_74x912.md) |
| Unknown | 74x913 | 6-digit BCD display controller and driver, no decimal point | [implemented](ttl_74xx/spec/chips/ttl_74x913.md) |
| Unknown | 74x914 | hex inverter gate, extended input voltage | [implemented](ttl_74xx/spec/chips/ttl_74x914.md) |
| Unknown | 74x915 | 7-segment to BCD converter | [implemented](ttl_74xx/spec/chips/ttl_74x915.md) |
| Unknown | 74x917 | 6-digit hex display controller and driver | [implemented](ttl_74xx/spec/chips/ttl_74x917.md) |
| Unknown | 74x918 | dual 2-input NAND 30 V / 250 mA relay driver | [implemented](ttl_74xx/spec/chips/ttl_74x918.md) |
| Unknown | 74x920 | 1024-bit RAM (256x4), separate data inputs and outputs | [implemented](ttl_74xx/spec/chips/ttl_74x920.md) |
| Unknown | 74x921 | 1024-bit RAM (256x4) | [implemented](ttl_74xx/spec/chips/ttl_74x921.md) |
| Unknown | 74x922 | 16-key encoder | [implemented](ttl_74xx/spec/chips/ttl_74x922.md) |
| Unknown | 74x923 | 20-key encoder | [implemented](ttl_74xx/spec/chips/ttl_74x923.md) |
| Unknown | 74x925 | 4-digit counter/display driver | [pending](ttl_74xx/spec/chips/ttl_74x925.md) |
| Unknown | 74x926 | 4-digit decade counter/display driver, carry out and latch (up to 9999) | [pending](ttl_74xx/spec/chips/ttl_74x926.md) |
| Unknown | 74x927 | 4-digit timer counter/display driver (up to 9599, intended as time elapsed, i.e. 9:59.9 min) | [pending](ttl_74xx/spec/chips/ttl_74x927.md) |
| Unknown | 74x928 | 4-digit counter/display driver (up to 1999) | [pending](ttl_74xx/spec/chips/ttl_74x928.md) |
| Unknown | 74x929 | 1024-bit RAM (1024x1), single chip select | [implemented](ttl_74xx/spec/chips/ttl_74x929.md) |
| Unknown | 74x930 | 1024-bit RAM (1024x1), three chip selects | [implemented](ttl_74xx/spec/chips/ttl_74x930.md) |
| Unknown | 74x932 | phase comparator | [pending](ttl_74xx/spec/chips/ttl_74x932.md) |
| Unknown | 74x933 | 7-bit address bus comparator | [implemented](ttl_74xx/spec/chips/ttl_74x933.md) |
| Unknown | 74934 | ADC similar to ADC0829, see corresponding NSC datasheet | [excluded](ttl_74xx/spec/chips/ttl_74934.md) |
| Unknown | 74x935 | ADC for 3.5-digit digital voltmeters, multiplexed 7-segment display outputs | [excluded](ttl_74xx/spec/chips/ttl_74x935.md) |
| Unknown | 74x936 | ADC for 3.75-digit digital voltmeters, multiplexed 7-segment display outputs | [excluded](ttl_74xx/spec/chips/ttl_74x936.md) |
| Unknown | 74x937 | ADC for 3.5-digit digital voltmeters, multiplexed BCD outputs | [excluded](ttl_74xx/spec/chips/ttl_74x937.md) |
| Unknown | 74x938 | ADC for 3.75-digit digital voltmeters, multiplexed BCD outputs | [excluded](ttl_74xx/spec/chips/ttl_74x938.md) |
| Unknown | 74x940 | octal bus/line drivers/line receivers | [implemented](ttl_74xx/spec/chips/ttl_74x940.md) |
| Unknown | 74x941 | octal bus/line drivers/line receivers | [implemented](ttl_74xx/spec/chips/ttl_74x941.md) |
| Unknown | 74x942 | 300 baud Bell 103 modem (+/- 5 V supply) | [pending](ttl_74xx/spec/chips/ttl_74x942.md) |
| Unknown | 74x943 | 300 baud Bell 103 modem (single 5 V supply) | [pending](ttl_74xx/spec/chips/ttl_74x943.md) |
| Unknown | 74x945 | 4-digit up/down counter, decoder and LCD driver, output latch | [pending](ttl_74xx/spec/chips/ttl_74x945.md) |
| Unknown | 74x946 | 4.5-digit counter, decoder and LCD driver, leading zero blanking | [pending](ttl_74xx/spec/chips/ttl_74x946.md) |
| Unknown | 74x947 | 4-digit up/down counter, decoder and LCD driver, leading zero blanking | [pending](ttl_74xx/spec/chips/ttl_74x947.md) |
| Unknown | 74x948 | 8-bit ADC with 16-channel analog multiplexer | [excluded](ttl_74xx/spec/chips/ttl_74x948.md) |
| Unknown | 74x949 | 8-bit ADC with 8-channel analog multiplexer | [excluded](ttl_74xx/spec/chips/ttl_74x949.md) |
| Unknown | 74x950 | 8-bit ADC with 8-channel analog multiplexer and sample and hold | [excluded](ttl_74xx/spec/chips/ttl_74x950.md) |
| Unknown | 74x952 | dual rank 8-bit shift register, synchronous clear | [implemented](ttl_74xx/spec/chips/ttl_74x952.md) |
| Unknown | 74x962 | dual rank 8-bit shift register, register exchange mode | [implemented](ttl_74xx/spec/chips/ttl_74x962.md) |
| Unknown | 74x963 | dual rank 8-bit shift register, synchronous clear | [implemented](ttl_74xx/spec/chips/ttl_74x963.md) |
| Unknown | 74x964 | dual rank 8-bit shift register, synchronous and asynchronous clear | [implemented](ttl_74xx/spec/chips/ttl_74x964.md) |
| Unknown | 74x968 | controller/driver for 16k/64k/256k/1M dRAM | [implemented](ttl_74xx/spec/chips/ttl_74x968.md) |
| Unknown | 74x978 | octal flip-flop with serial scanner | [implemented](ttl_74xx/spec/chips/ttl_74x978.md) |
| Unknown | 74x979 | 9-bit registered transceiver with parity generator/checker for FutureBus | [implemented](ttl_74xx/spec/chips/ttl_74x979.md) |
| Unknown | 74x989 | 64-bit RAM (16x4), inverting output | [implemented](ttl_74xx/spec/chips/ttl_74x989.md) |
| Unknown | 74x990 | 8-bit D-type transparent read-back latch, non-inverting | [implemented](ttl_74xx/spec/chips/ttl_74x990.md) |
| Unknown | 74x991 | 8-bit D-type transparent read-back latch, inverting | [implemented](ttl_74xx/spec/chips/ttl_74x991.md) |
| Unknown | 74x992 | 9-bit D-type transparent read-back latch, non-inverting | [implemented](ttl_74xx/spec/chips/ttl_74x992.md) |
| Unknown | 74x993 | 9-bit D-type transparent read-back latch, inverting | [implemented](ttl_74xx/spec/chips/ttl_74x993.md) |
| Unknown | 74x994 | 10-bit D-type transparent read-back latch, non-inverting | [implemented](ttl_74xx/spec/chips/ttl_74x994.md) |
| Unknown | 74x995 | 10-bit D-type transparent read-back latch, inverting | [implemented](ttl_74xx/spec/chips/ttl_74x995.md) |
| Unknown | 74x996 | 8-bit D-type edge-triggered read-back latch | [implemented](ttl_74xx/spec/chips/ttl_74x996.md) |
| Unknown | 74x1000 | quad 2-input NAND gate | [implemented](ttl_74xx/spec/chips/ttl_74x1000.md) |
| Unknown | 74x1002 | quad 2-input NOR gate | [implemented](ttl_74xx/spec/chips/ttl_74x1002.md) |
| Unknown | 74x1003 | quad 2-input NAND gate | [implemented](ttl_74xx/spec/chips/ttl_74x1003.md) |
| Unknown | 74x1004 | hex inverting buffer | [implemented](ttl_74xx/spec/chips/ttl_74x1004.md) |
| Unknown | 74x1005 | hex inverting buffer | [implemented](ttl_74xx/spec/chips/ttl_74x1005.md) |
| Unknown | 74x1008 | quad 2-input AND gate | [implemented](ttl_74xx/spec/chips/ttl_74x1008.md) |
| Unknown | 74x1011 | triple 3-input AND gate | [implemented](ttl_74xx/spec/chips/ttl_74x1011.md) |
| Unknown | 74x1017 | 16x16-bit parallel multiplier | [pending](ttl_74xx/spec/chips/ttl_74x1017.md) |
| Unknown | 74x1018 | 18-bit Schottky diode R-C bus termination array | [excluded](ttl_74xx/spec/chips/ttl_74x1018.md) |
| Unknown | 74x1020 | dual 4-input NAND gate | [implemented](ttl_74xx/spec/chips/ttl_74x1020.md) |
| Unknown | 74x1032 | quad 2-input OR gate | [implemented](ttl_74xx/spec/chips/ttl_74x1032.md) |
| Unknown | 74x1034 | hex non-inverting buffer | [implemented](ttl_74xx/spec/chips/ttl_74x1034.md) |
| Unknown | 74x1035 | hex non-inverting buffer | [implemented](ttl_74xx/spec/chips/ttl_74x1035.md) |
| Unknown | 74x1036 | quad 2-input NOR gate | [implemented](ttl_74xx/spec/chips/ttl_74x1036.md) |
| Unknown | 74x1050 | 12-bit Schottky diode bus termination array, clamp to GND | [excluded](ttl_74xx/spec/chips/ttl_74x1050.md) |
| Unknown | 74x1051 | 12-bit Schottky diode bus termination array, clamp to GND/V | [excluded](ttl_74xx/spec/chips/ttl_74x1051.md) |
| Unknown | 74x1052 | 16-bit Schottky diode bus termination array, clamp to GND | [excluded](ttl_74xx/spec/chips/ttl_74x1052.md) |
| Unknown | 74x1053 | 16-bit Schottky diode bus termination array, clamp to GND/V | [excluded](ttl_74xx/spec/chips/ttl_74x1053.md) |
| Unknown | 74x1056 | 8-bit Schottky diode bus termination array, clamp to GND | [excluded](ttl_74xx/spec/chips/ttl_74x1056.md) |
| Unknown | 74x1071 | 10-bit bus termination array with bus-hold function | [implemented](ttl_74xx/spec/chips/ttl_74x1071.md) |
| Unknown | 74x1073 | 16-bit bus termination array with bus-hold function | [implemented](ttl_74xx/spec/chips/ttl_74x1073.md) |
| Unknown | 74x1074 | dual D negative edge triggered flip-flop, asynchronous preset and clear | [implemented](ttl_74xx/spec/chips/ttl_74x1074.md) |
| Unknown | 74x1181 | 4-bit arithmetic logic unit | [implemented](ttl_74xx/spec/chips/ttl_74x1181.md) |
| Unknown | 74x1240 | octal buffer / line driver, inverting (lower-power version of 74x240) | [implemented](ttl_74xx/spec/chips/ttl_74x1240.md) |
| Unknown | 74x1241 | octal buffer / line driver, non-inverting (lower-power version of 74x241) | [implemented](ttl_74xx/spec/chips/ttl_74x1241.md) |
| Unknown | 74x1242 | quad bus transceiver, inverting (lower-power version of 74x242) | [implemented](ttl_74xx/spec/chips/ttl_74x1242.md) |
| Unknown | 74x1243 | quad bus transceiver, non-inverting (lower-power version of 74x243) | [implemented](ttl_74xx/spec/chips/ttl_74x1243.md) |
| Unknown | 74x1244 | octal buffer / driver, non-inverting (lower-power version of 74x244) | [implemented](ttl_74xx/spec/chips/ttl_74x1244.md) |
| Unknown | 74x1245 | octal bus transceiver (lower-power version of 74x245) | [implemented](ttl_74xx/spec/chips/ttl_74x1245.md) |
| Unknown | 74x1280 | 9-bit parity generator/checker with registered outputs | [implemented](ttl_74xx/spec/chips/ttl_74x1280.md) |
| Unknown | 74x1284 | parallel printer interface transceiver / buffer (IEEE 1284) | [implemented](ttl_74xx/spec/chips/ttl_74x1284.md) |
| Unknown | 74x1394 | 2-bit GTLP transceiver with split LV-TTL port | [implemented](ttl_74xx/spec/chips/ttl_74x1394.md) |
| Unknown | 74x1395 | Dual 1-bit GTLP transceiver with split LV-TTL port | [implemented](ttl_74xx/spec/chips/ttl_74x1395.md) |
| Unknown | 74x1403 | 8-bit bus receiver plus 4-bit bus driver | [implemented](ttl_74xx/spec/chips/ttl_74x1403.md) |
| Unknown | 74x1404 | oscillator driver | [excluded](ttl_74xx/spec/chips/ttl_74x1404.md) |
| Unknown | 74x1604 | dual 8-bit transparent latch with output multiplexer | [implemented](ttl_74xx/spec/chips/ttl_74x1604.md) |
| Unknown | 74x1612 | 18-bit LV-TTL-to-GTLP adjustable-edge-rate universal bus transceiver | [implemented](ttl_74xx/spec/chips/ttl_74x1612.md) |
| Unknown | 74x1620 | octal bus transceiver, inverting | [implemented](ttl_74xx/spec/chips/ttl_74x1620.md) |
| Unknown | 74x1621 | octal bus transceiver, non-inverting | [implemented](ttl_74xx/spec/chips/ttl_74x1621.md) |
| Unknown | 74x1622 | octal bus transceiver, inverting | [implemented](ttl_74xx/spec/chips/ttl_74x1622.md) |
| Unknown | 74x1623 | octal bus transceiver, non-inverting | [implemented](ttl_74xx/spec/chips/ttl_74x1623.md) |
| Unknown | 74x1627 | 18-bit LV-TTL-to-GTLP adjustable-edge-rate bus transceiver with source synchronous clock outputs | [implemented](ttl_74xx/spec/chips/ttl_74x1627.md) |
| Unknown | 74x1631 | quad bus driver with complementary outputs | [pending](ttl_74xx/spec/chips/ttl_74x1631.md) |
| Unknown | 74x1638 | octal bus transceiver, inverting (lower-power version of 74x638) | [implemented](ttl_74xx/spec/chips/ttl_74x1638.md) |
| Unknown | 74x1639 | octal bus transceiver, non-inverting (lower-power version of 74x639) | [implemented](ttl_74xx/spec/chips/ttl_74x1639.md) |
| Unknown | 74x1640 | octal bus transceiver, inverting (lower-power version of 74x640) | [implemented](ttl_74xx/spec/chips/ttl_74x1640.md) |
| Unknown | 74x1641 | octal bus transceiver, non-inverting (lower-power version of 74x641) | [implemented](ttl_74xx/spec/chips/ttl_74x1641.md) |
| Unknown | 74x1642 | octal bus transceiver, inverting (lower-power version of 74x642) | [implemented](ttl_74xx/spec/chips/ttl_74x1642.md) |
| Unknown | 74x1643 | octal bus transceiver, inverting and non-inverting (lower-power version of 74x643) | [implemented](ttl_74xx/spec/chips/ttl_74x1643.md) |
| Unknown | 74x1644 | octal bus transceiver, inverting and non-inverting (lower-power version of 74x644) | [implemented](ttl_74xx/spec/chips/ttl_74x1644.md) |
| Unknown | 74x1650 | dual 9-bit Futurebus universal storage transceiver with split TTL I/O | [pending](ttl_74xx/spec/chips/ttl_74x1650.md) |
| Unknown | 74x1651 | 9-bit and 8-bit Futurebus universal storage transceivers with delayed buffered clock with split TTL I/O | [pending](ttl_74xx/spec/chips/ttl_74x1651.md) |
| Unknown | 74x1653 | 9-bit and 8-bit Futurebus universal storage transceivers with delayed buffered clock with split 3.3V TTL I/O | [pending](ttl_74xx/spec/chips/ttl_74x1653.md) |
| Unknown | 74x1655 | dual 8-bit GTL universal storage transceivers with live insertion | [pending](ttl_74xx/spec/chips/ttl_74x1655.md) |
| Unknown | 74x1760 | 10-bit 4-way latched address multiplexer | [implemented](ttl_74xx/spec/chips/ttl_74x1760.md) |
| Unknown | 74x1761 | dRAM and interrupt vector controller | [pending](ttl_74xx/spec/chips/ttl_74x1761.md) |
| Unknown | 74x1762 | dRAM address controller | [implemented](ttl_74xx/spec/chips/ttl_74x1762.md) |
| Unknown | 74x1763 | single-port dRAM controller | [pending](ttl_74xx/spec/chips/ttl_74x1763.md) |
| Unknown | 74x1764 | dual-port dRAM controller | [pending](ttl_74xx/spec/chips/ttl_74x1764.md) |
| Unknown | 74x1765 | dual-port dRAM controller with address latch | [pending](ttl_74xx/spec/chips/ttl_74x1765.md) |
| Unknown | 74x1766 | burst mode dRAM controller | [pending](ttl_74xx/spec/chips/ttl_74x1766.md) |
| Unknown | 74x1779 | 8-bit bidirectional binary counter | [implemented](ttl_74xx/spec/chips/ttl_74x1779.md) |
| Unknown | 74x1801 | FM, MFM, and DM encoder / decoder, data rates up to 10 MHz | [pending](ttl_74xx/spec/chips/ttl_74x1801.md) |
| Unknown | 74x1802 | SerDes with ECC and CRC, data rates up to 10 MHz | [pending](ttl_74xx/spec/chips/ttl_74x1802.md) |
| Unknown | 74x1803 | quad clock driver | [implemented](ttl_74xx/spec/chips/ttl_74x1803.md) |
| Unknown | 74x1804 | hex 2-input NAND | [implemented](ttl_74xx/spec/chips/ttl_74x1804.md) |
| Unknown | 74x1805 | hex 2-input NOR | [implemented](ttl_74xx/spec/chips/ttl_74x1805.md) |
| Unknown | 74x1808 | hex 2-input AND | [implemented](ttl_74xx/spec/chips/ttl_74x1808.md) |
| Unknown | 74x1811 | FM, MFM, and DM encoder / decoder, data rates up to 20 MHz | [pending](ttl_74xx/spec/chips/ttl_74x1811.md) |
| Unknown | 74x1812 | SerDes with ECC and CRC, data rates up to 30 MHz | [pending](ttl_74xx/spec/chips/ttl_74x1812.md) |
| Unknown | 74x1821 | 10-bit bus interface flip-flops | [implemented](ttl_74xx/spec/chips/ttl_74x1821.md) |
| Unknown | 74x1823 | 9-bit bus interface flip-flops with clear | [implemented](ttl_74xx/spec/chips/ttl_74x1823.md) |
| Unknown | 74x1832 | hex 2-input OR | [implemented](ttl_74xx/spec/chips/ttl_74x1832.md) |
| Unknown | 74x1841 | 10-bit bus interface transparent latches | [implemented](ttl_74xx/spec/chips/ttl_74x1841.md) |
| Unknown | 74x1843 | 9-bit bus interface transparent latches with clear | [implemented](ttl_74xx/spec/chips/ttl_74x1843.md) |
| Unknown | 74x2000 | direction discriminator with microprocessor interface | [pending](ttl_74xx/spec/chips/ttl_74x2000.md) |
| Unknown | 74x2003 | 8-bit level translator | [implemented](ttl_74xx/spec/chips/ttl_74x2003.md) |
| Unknown | 74x2006 | 13-bit GTL to 3.3V TTL level translator | [implemented](ttl_74xx/spec/chips/ttl_74x2006.md) |
| Unknown | 74x2007 | 12-bit GTL to 3.3V TTL level translator | [implemented](ttl_74xx/spec/chips/ttl_74x2007.md) |
| Unknown | 74x2010 | 10-bit level translator | [implemented](ttl_74xx/spec/chips/ttl_74x2010.md) |
| Unknown | 74x2014 | 4-bit GTL to TTL transceiver | [implemented](ttl_74xx/spec/chips/ttl_74x2014.md) |
| Unknown | 74x2031 | 9-bit Futurebus address/data transceiver | [implemented](ttl_74xx/spec/chips/ttl_74x2031.md) |
| Unknown | 74x2032 | 9-bit Futurebus competition transceiver | [implemented](ttl_74xx/spec/chips/ttl_74x2032.md) |
| Unknown | 74x2034 | 8-bit GTLP adjustable-edge-rate registered transceiver with split LV-TTL I/O | [pending](ttl_74xx/spec/chips/ttl_74x2034.md) |
| Unknown | 74x2040 | 8-bit Futurebus transceiver with split TTL I/O | [implemented](ttl_74xx/spec/chips/ttl_74x2040.md) |
| Unknown | 74x2041 | 7-bit Futurebus transceiver with split TTL I/O | [implemented](ttl_74xx/spec/chips/ttl_74x2041.md) |
| Unknown | 74x2107 | 12-bit GTL to 3.3V TTL level translator | [implemented](ttl_74xx/spec/chips/ttl_74x2107.md) |
| Unknown | 74x2125 | quad bus buffer | [implemented](ttl_74xx/spec/chips/ttl_74x2125.md) |
| Unknown | 74x2140 | 8k x 18 cache data RAM | [implemented](ttl_74xx/spec/chips/ttl_74x2140.md) |
| Unknown | 74x2150 | 512 x 8 cache address comparator | [pending](ttl_74xx/spec/chips/ttl_74x2150.md) |
| Unknown | 74x2152 | 2k x 8 cache address comparator | [pending](ttl_74xx/spec/chips/ttl_74x2152.md) |
| Unknown | 74x2154 | 2k x 8 cache address comparator | [pending](ttl_74xx/spec/chips/ttl_74x2154.md) |
| Unknown | 74x2155 | 2k x 8 burst cache address comparator | [pending](ttl_74xx/spec/chips/ttl_74x2155.md) |
| Unknown | 74x2156 | 16k x 4 burst cache address comparator | [pending](ttl_74xx/spec/chips/ttl_74x2156.md) |
| Unknown | 74x2158 | 8k x 9 cache address comparator | [pending](ttl_74xx/spec/chips/ttl_74x2158.md) |
| Unknown | 74x2159 | 8k x 9 cache address comparator | [pending](ttl_74xx/spec/chips/ttl_74x2159.md) |
| Unknown | 74x2160 | 8k x 4 2-way cache address comparator | [pending](ttl_74xx/spec/chips/ttl_74x2160.md) |
| Unknown | 74x2161 | synchronous presettable 4-bit binary counter, asynchronous clear | [implemented](ttl_74xx/spec/chips/ttl_74x2161.md) |
| Unknown | 74x2164 | 16k x 5 cache address comparator | [pending](ttl_74xx/spec/chips/ttl_74x2164.md) |
| Unknown | 74x2166 | 16k x 5 cache address comparator with input latches | [pending](ttl_74xx/spec/chips/ttl_74x2166.md) |
| Unknown | 74x2191 | synchronous presettable 4-bit binary up/down counter, up/down direction pin | [implemented](ttl_74xx/spec/chips/ttl_74x2191.md) |
| Unknown | 74x2193 | synchronous presettable 4-bit binary counter, separate up/down clocks | [implemented](ttl_74xx/spec/chips/ttl_74x2193.md) |
| Unknown | 74x2226 | dual 64-bit FIFO memories (64x1) | [implemented](ttl_74xx/spec/chips/ttl_74x2226.md) |
| Unknown | 74x2227 | dual 64-bit FIFO memories (64x1) | [implemented](ttl_74xx/spec/chips/ttl_74x2227.md) |
| Unknown | 74x2228 | dual 256-bit FIFO memories (256x1) | [implemented](ttl_74xx/spec/chips/ttl_74x2228.md) |
| Unknown | 74x2229 | dual 256-bit FIFO memories (256x1) | [implemented](ttl_74xx/spec/chips/ttl_74x2229.md) |
| Unknown | 74x2232 | 512-bit FIFO memory (64x8) | [implemented](ttl_74xx/spec/chips/ttl_74x2232.md) |
| Unknown | 74x2233 | 576-bit FIFO memory (64x9) | [implemented](ttl_74xx/spec/chips/ttl_74x2233.md) |
| Unknown | 74x2235 | 18432-bit bidirectional FIFO memory (2x1024x9) | [implemented](ttl_74xx/spec/chips/ttl_74x2235.md) |
| Unknown | 74x2236 | 18432-bit bidirectional FIFO memory (2x1024x9) | [implemented](ttl_74xx/spec/chips/ttl_74x2236.md) |
| Unknown | 74x2238 | 576-bit bidirectional FIFO memory (2x32x9) | [implemented](ttl_74xx/spec/chips/ttl_74x2238.md) |
| Unknown | 74x2240 | dual 4-bit bidirectional buffer / line driver, inverting | [implemented](ttl_74xx/spec/chips/ttl_74x2240.md) |
| Unknown | 74x2241 | dual 4-bit bidirectional buffer / line driver, non-inverting | [implemented](ttl_74xx/spec/chips/ttl_74x2241.md) |
| Unknown | 74x2242 | 4-bit bus transceiver, inverting | [implemented](ttl_74xx/spec/chips/ttl_74x2242.md) |
| Unknown | 74x2243 | 4-bit bus transceiver, non-inverting | [implemented](ttl_74xx/spec/chips/ttl_74x2243.md) |
| Unknown | 74x2244 | dual 4-bit buffer / line driver, non-inverting | [implemented](ttl_74xx/spec/chips/ttl_74x2244.md) |
| Unknown | 74x2245 | octal bus transceiver | [implemented](ttl_74xx/spec/chips/ttl_74x2245.md) |
| Unknown | 74x2253 | dual 4-line to 1-line multiplexer | [implemented](ttl_74xx/spec/chips/ttl_74x2253.md) |
| Unknown | 74x2257 | quad 2-line to 1-line multiplexer | [implemented](ttl_74xx/spec/chips/ttl_74x2257.md) |
| Unknown | 74x2273 | octal D-type flip-flop, shared clock and clear | [implemented](ttl_74xx/spec/chips/ttl_74x2273.md) |
| Unknown | 74x2299 | 8-bit universal shift register | [implemented](ttl_74xx/spec/chips/ttl_74x2299.md) |
| Unknown | 74x2323 | dual line receiver | [implemented](ttl_74xx/spec/chips/ttl_74x2323.md) |
| Unknown | 74x2373 | 8-bit transparent latch | [implemented](ttl_74xx/spec/chips/ttl_74x2373.md) |
| Unknown | 74x2374 | octal D-type flip-flop, shared clock | [implemented](ttl_74xx/spec/chips/ttl_74x2374.md) |
| Unknown | 74x2377 | 8-bit register, clock enable | [implemented](ttl_74xx/spec/chips/ttl_74x2377.md) |
| Unknown | 74x2400 | dual 4-bit buffer, inverting | [implemented](ttl_74xx/spec/chips/ttl_74x2400.md) |
| Unknown | 74x2410 | 11-bit MOS memory driver, non-inverting | [implemented](ttl_74xx/spec/chips/ttl_74x2410.md) |
| Unknown | 74x2411 | 11-bit MOS memory driver, inverting | [implemented](ttl_74xx/spec/chips/ttl_74x2411.md) |
| Unknown | 74x2414 | dual 2-to-4 line decoder with supply voltage monitor | [implemented](ttl_74xx/spec/chips/ttl_74x2414.md) |
| Unknown | 74x2420 | 16-bit NuBus address/data transceiver and register | [pending](ttl_74xx/spec/chips/ttl_74x2420.md) |
| Unknown | 74x2423 | 16-bit latched multiplexer/demultiplexer NuBus transceiver, inverting | [pending](ttl_74xx/spec/chips/ttl_74x2423.md) |
| Unknown | 74x2424 | 16-bit latched multiplexer/demultiplexer NuBus transceiver, non-inverting | [pending](ttl_74xx/spec/chips/ttl_74x2424.md) |
| Unknown | 74x2425 | Macintosh Coprocessor Platform NuBus address/data registered transceiver | [pending](ttl_74xx/spec/chips/ttl_74x2425.md) |
| Unknown | 74x2440 | NuBus interface controller | [pending](ttl_74xx/spec/chips/ttl_74x2440.md) |
| Unknown | 74x2441 | NuBus interface controller | [pending](ttl_74xx/spec/chips/ttl_74x2441.md) |
| Unknown | 74x2442 | NuBus block slave address generator | [pending](ttl_74xx/spec/chips/ttl_74x2442.md) |
| Unknown | 74x2509 | 9-output clock driver with PLL | [excluded](ttl_74xx/spec/chips/ttl_74x2509.md) |
| Unknown | 74x2510 | 10-output clock driver with PLL | [excluded](ttl_74xx/spec/chips/ttl_74x2510.md) |
| Unknown | 74x2525 | 8-output clock driver | [implemented](ttl_74xx/spec/chips/ttl_74x2525.md) |
| Unknown | 74x2526 | 8-output clock driver with input multiplexer | [pending](ttl_74xx/spec/chips/ttl_74x2526.md) |
| Unknown | 74x2533 | 8-bit bus interface latch, inverting | [implemented](ttl_74xx/spec/chips/ttl_74x2533.md) |
| Unknown | 74x2534 | 8-bit bus interface register, inverting | [implemented](ttl_74xx/spec/chips/ttl_74x2534.md) |
| Unknown | 74x2540 | 8-bit buffer / line driver, inverting | [implemented](ttl_74xx/spec/chips/ttl_74x2540.md) |
| Unknown | 74x2541 | 8-bit buffer / line driver, non-inverting | [implemented](ttl_74xx/spec/chips/ttl_74x2541.md) |
| Unknown | 74x2543 | 8-bit latched transceiver, non-inverting | [implemented](ttl_74xx/spec/chips/ttl_74x2543.md) |
| Unknown | 74x2544 | 8-bit latched transceiver, inverting | [implemented](ttl_74xx/spec/chips/ttl_74x2544.md) |
| Unknown | 74x2573 | 8-bit transparent latch | [implemented](ttl_74xx/spec/chips/ttl_74x2573.md) |
| Unknown | 74x2574 | octal D-type flip-flop, shared clock | [implemented](ttl_74xx/spec/chips/ttl_74x2574.md) |
| Unknown | 74x2620 | octal bus transceiver / MOS driver, inverting | [implemented](ttl_74xx/spec/chips/ttl_74x2620.md) |
| Unknown | 74x2623 | octal bus transceiver / MOS driver, non-inverting | [implemented](ttl_74xx/spec/chips/ttl_74x2623.md) |
| Unknown | 74x2640 | octal bus transceiver / MOS driver, inverting | [implemented](ttl_74xx/spec/chips/ttl_74x2640.md) |
| Unknown | 74x2643 | octal bus transceiver, mix of inverting and non-inverting outputs | [implemented](ttl_74xx/spec/chips/ttl_74x2643.md) |
| Unknown | 74x2645 | octal bus transceiver / MOS driver, non-inverting | [implemented](ttl_74xx/spec/chips/ttl_74x2645.md) |
| Unknown | 74x2646 | octal registered transceiver, non-inverting | [implemented](ttl_74xx/spec/chips/ttl_74x2646.md) |
| Unknown | 74x2648 | octal registered transceiver, inverting | [implemented](ttl_74xx/spec/chips/ttl_74x2648.md) |
| Unknown | 74x2651 | octal registered transceiver, inverting | [implemented](ttl_74xx/spec/chips/ttl_74x2651.md) |
| Unknown | 74x2652 | octal registered transceiver, non-inverting | [implemented](ttl_74xx/spec/chips/ttl_74x2652.md) |
| Unknown | 74S2708 | 8192-bit PROM (1024x8) | [implemented](ttl_74xx/spec/chips/ttl_74s2708.md) |
| Unknown | 74x2725 | 4608-bit FIFO memory (512x9) | [implemented](ttl_74xx/spec/chips/ttl_74x2725.md) |
| Unknown | 74x2726 | 4608-bit bidirectional FIFO memory (512x9) | [implemented](ttl_74xx/spec/chips/ttl_74x2726.md) |
| Unknown | 74x2821 | 10-bit D-type flip-flop | [implemented](ttl_74xx/spec/chips/ttl_74x2821.md) |
| Unknown | 74x2823 | 9-bit D-type flip-flop with clear | [implemented](ttl_74xx/spec/chips/ttl_74x2823.md) |
| Unknown | 74x2825 | 8-bit D-type flip-flop with clear and clock enable | [implemented](ttl_74xx/spec/chips/ttl_74x2825.md) |
| Unknown | 74x2827 | 10-bit buffer, non-inverting | [implemented](ttl_74xx/spec/chips/ttl_74x2827.md) |
| Unknown | 74x2828 | 10-bit buffer, inverting | [implemented](ttl_74xx/spec/chips/ttl_74x2828.md) |
| Unknown | 74x2833 | 8-bit bus transceiver with parity error flip-flop | [implemented](ttl_74xx/spec/chips/ttl_74x2833.md) |
| Unknown | 74x2841 | 10-bit transparent latch | [implemented](ttl_74xx/spec/chips/ttl_74x2841.md) |
| Unknown | 74x2843 | 9-bit transparent latch with asynchronous reset | [implemented](ttl_74xx/spec/chips/ttl_74x2843.md) |
| Unknown | 74x2845 | 8-bit transparent latch with asynchronous reset and multiple output enable | [implemented](ttl_74xx/spec/chips/ttl_74x2845.md) |
| Unknown | 74x2853 | 8-bit bus transceiver with parity error latch | [implemented](ttl_74xx/spec/chips/ttl_74x2853.md) |
| Unknown | 74x2861 | 10-bit non-inverting bus transceiver | [implemented](ttl_74xx/spec/chips/ttl_74x2861.md) |
| Unknown | 74x2862 | 10-bit inverting bus transceiver | [implemented](ttl_74xx/spec/chips/ttl_74x2862.md) |
| Unknown | 74x2863 | 9-bit non-inverting bus transceiver with dual output enable | [implemented](ttl_74xx/spec/chips/ttl_74x2863.md) |
| Unknown | 74x2864 | 9-bit inverting bus transceiver with dual output enable | [implemented](ttl_74xx/spec/chips/ttl_74x2864.md) |
| Unknown | 74x2952 | octal bus transceiver and register, non-inverting | [implemented](ttl_74xx/spec/chips/ttl_74x2952.md) |
| Unknown | 74x2953 | octal bus transceiver and register, inverting | [implemented](ttl_74xx/spec/chips/ttl_74x2953.md) |
| Unknown | 74x2960 | error detection and correction (EDAC), equivalent to Am2960 | [pending](ttl_74xx/spec/chips/ttl_74x2960.md) |
| Unknown | 74x2961 | 4-bit EDAC bus buffer, inverting, equivalent to Am2961 | [implemented](ttl_74xx/spec/chips/ttl_74x2961.md) |
| Unknown | 74x2962 | 4-bit EDAC bus buffer, non-inverting, equivalent to Am2962 | [implemented](ttl_74xx/spec/chips/ttl_74x2962.md) |
| Unknown | 74x2967 | controller/driver for 16k/64k/256k dRAM | [implemented](ttl_74xx/spec/chips/ttl_74x2967.md) |
| Unknown | 74x2968 | controller/driver for 16k/64k/256k dRAM | [implemented](ttl_74xx/spec/chips/ttl_74x2968.md) |
| Unknown | 74x2969 | memory timing controller for use with EDAC | [pending](ttl_74xx/spec/chips/ttl_74x2969.md) |
| Unknown | 74x2970 | memory timing controller for use without EDAC | [pending](ttl_74xx/spec/chips/ttl_74x2970.md) |
| Unknown | 74x3004 | selectable GTL voltage reference | [excluded](ttl_74xx/spec/chips/ttl_74x3004.md) |
| Unknown | 74x3037 | quad 2-input NAND gate | [implemented](ttl_74xx/spec/chips/ttl_74x3037.md) |
| Unknown | 74x3038 | quad 2-input NAND gate | [implemented](ttl_74xx/spec/chips/ttl_74x3038.md) |
| Unknown | 74x3040 | dual 4-input NAND gate | [implemented](ttl_74xx/spec/chips/ttl_74x3040.md) |
| Unknown | 74x3125 | quad FET bus switch, output enable active low | [implemented](ttl_74xx/spec/chips/ttl_74x3125.md) |
| Unknown | 74x3126 | quad FET bus switch, output enable active high | [implemented](ttl_74xx/spec/chips/ttl_74x3126.md) |
| Unknown | 74x3251 | 8-line to 1-line FET multiplexer / demultiplexer | [implemented](ttl_74xx/spec/chips/ttl_74x3251.md) |
| Unknown | 74x3253 | dual 4-line to 1-line FET multiplexer / demultiplexer | [implemented](ttl_74xx/spec/chips/ttl_74x3253.md) |
| Unknown | 74x3257 | quad 2-line to 1-line FET multiplexer / demultiplexer | [implemented](ttl_74xx/spec/chips/ttl_74x3257.md) |
| Unknown | 74x3283 | 32-bit latchable transceiver with parity checker / generator | [implemented](ttl_74xx/spec/chips/ttl_74x3283.md) |
| Unknown | 74x3284 | 18-bit synchronous datapath multiplexer | [implemented](ttl_74xx/spec/chips/ttl_74x3284.md) |
| Unknown | 74x3305 | dual FET bus switch with extended voltage range | [implemented](ttl_74xx/spec/chips/ttl_74x3305.md) |
| Unknown | 74x3306 | dual FET bus switch | [implemented](ttl_74xx/spec/chips/ttl_74x3306.md) |
| Unknown | 74x3345 | octal FET bus switch, dual output enable | [implemented](ttl_74xx/spec/chips/ttl_74x3345.md) |
| Unknown | 74x3374 | 8-bit metastable-resistant D-type flip-flop | [implemented](ttl_74xx/spec/chips/ttl_74x3374.md) |
| Unknown | 74x3383 | 5-bit 4-port FET bus exchange switch | [implemented](ttl_74xx/spec/chips/ttl_74x3383.md) |
| Unknown | 74x3384 | dual 5-bit FET bus switch | [implemented](ttl_74xx/spec/chips/ttl_74x3384.md) |
| Unknown | 74x3386 | 5-bit 4-port FET bus exchange switch with extended voltage range | [implemented](ttl_74xx/spec/chips/ttl_74x3386.md) |
| Unknown | 74x3390 | octal 2-line to 1-line FET multiplexer / bus switch | [implemented](ttl_74xx/spec/chips/ttl_74x3390.md) |
| Unknown | 74x3573 | octal transparent latch | [implemented](ttl_74xx/spec/chips/ttl_74x3573.md) |
| Unknown | 74x3574 | octal D-type flip flop | [implemented](ttl_74xx/spec/chips/ttl_74x3574.md) |
| Unknown | 74x3584 | dual 5-bit FET bus switch | [implemented](ttl_74xx/spec/chips/ttl_74x3584.md) |
| Unknown | 74x3611 | 2304-bit FIFO memory (64x36) | [implemented](ttl_74xx/spec/chips/ttl_74x3611.md) |
| Unknown | 74x3612 | 4608-bit bidirectional FIFO memory (2x64x36) | [implemented](ttl_74xx/spec/chips/ttl_74x3612.md) |
| Unknown | 74x3613 | 2304-bit FIFO memory (64x36) | [implemented](ttl_74xx/spec/chips/ttl_74x3613.md) |
| Unknown | 74x3614 | 4608-bit bidirectional FIFO memory (2x64x36) | [implemented](ttl_74xx/spec/chips/ttl_74x3614.md) |
| Unknown | 74x3622 | 18432-bit bidirectional FIFO memory (2x256x36) | [implemented](ttl_74xx/spec/chips/ttl_74x3622.md) |
| Unknown | 74x3631 | 18432-bit FIFO memory (512x36) | [implemented](ttl_74xx/spec/chips/ttl_74x3631.md) |
| Unknown | 74x3632 | 36864-bit bidirectional FIFO memory (2x512x36) | [implemented](ttl_74xx/spec/chips/ttl_74x3632.md) |
| Unknown | 74x3638 | 32768-bit bidirectional FIFO memory (2x512x32) | [implemented](ttl_74xx/spec/chips/ttl_74x3638.md) |
| Unknown | 74x3641 | 36864-bit FIFO memory (1024x36) | [implemented](ttl_74xx/spec/chips/ttl_74x3641.md) |
| Unknown | 74x3642 | 73728-bit bidirectional FIFO memory (2x1024x36) | [implemented](ttl_74xx/spec/chips/ttl_74x3642.md) |
| Unknown | 74x3651 | 73728-bit FIFO memory (2048x36) | [implemented](ttl_74xx/spec/chips/ttl_74x3651.md) |
| Unknown | 74x3708 | 8192-bit PROM (1024x8) | [implemented](ttl_74xx/spec/chips/ttl_74x3708.md) |
| Unknown | 74x3807 | 1-to-10 clock driver | [implemented](ttl_74xx/spec/chips/ttl_74x3807.md) |
| Unknown | 74x3827 | 10-bit buffer | [implemented](ttl_74xx/spec/chips/ttl_74x3827.md) |
| Unknown | 74x3861 | 10-bit FET bus switch | [implemented](ttl_74xx/spec/chips/ttl_74x3861.md) |
| Unknown | 74x3862 | 10-bit FET bus switch with dual output enable | [implemented](ttl_74xx/spec/chips/ttl_74x3862.md) |
| Unknown | 74x3893 | quad Futurebus backplane transceiver | [implemented](ttl_74xx/spec/chips/ttl_74x3893.md) |
| Unknown | 74x3907 | Pentium clock synthesizer | [pending](ttl_74xx/spec/chips/ttl_74x3907.md) |
| Unknown | 74x3932 | PLL-based clock driver | [excluded](ttl_74xx/spec/chips/ttl_74x3932.md) |
| Unknown | 74x4002 | dual 4-input NOR gate | [implemented](ttl_74xx/spec/chips/ttl_74x4002.md) |
| Unknown | 74x4015 | dual 4-bit shift registers | [implemented](ttl_74xx/spec/chips/ttl_74x4015.md) |
| Unknown | 74x4016 | quad bilateral switch | [excluded](ttl_74xx/spec/chips/ttl_74x4016.md) |
| Unknown | 74x4017 | 5-stage ÷10 Johnson counter | [implemented](ttl_74xx/spec/chips/ttl_74x4017.md) |
| Unknown | 74x4020 | 14-stage binary counter | [implemented](ttl_74xx/spec/chips/ttl_74x4020.md) |
| Unknown | 74x4022 | 4-stage ÷8 Johnson counter | [implemented](ttl_74xx/spec/chips/ttl_74x4022.md) |
| Unknown | 74x4024 | 7-stage ripple carry binary counter | [implemented](ttl_74xx/spec/chips/ttl_74x4024.md) |
| Unknown | 74x4028 | BCD to decimal decoder | [implemented](ttl_74xx/spec/chips/ttl_74x4028.md) |
| Unknown | 74x4040 | 12-stage binary ripple counter | [implemented](ttl_74xx/spec/chips/ttl_74x4040.md) |
| Unknown | 74x4046 | phase-locked loop and voltage-controlled oscillator | [excluded](ttl_74xx/spec/chips/ttl_74x4046.md) |
| Unknown | 74x4049 | hex inverting buffer | [implemented](ttl_74xx/spec/chips/ttl_74x4049.md) |
| Unknown | 74x4050 | hex buffer/converter (non-inverting) | [implemented](ttl_74xx/spec/chips/ttl_74x4050.md) |
| Unknown | 74x4051 | high-speed 8-channel analog multiplexer/demultiplexer | [excluded](ttl_74xx/spec/chips/ttl_74x4051.md) |
| Unknown | 74x4052 | dual 4-channel analog multiplexer/demultiplexers | [excluded](ttl_74xx/spec/chips/ttl_74x4052.md) |
| Unknown | 74x4053 | triple 2-channel analog multiplexer/demultiplexers | [excluded](ttl_74xx/spec/chips/ttl_74x4053.md) |
| Unknown | 74x4059 | programmable divide-by-N counter | [implemented](ttl_74xx/spec/chips/ttl_74x4059.md) |
| Unknown | 74x4060 | 14-stage binary ripple counter with oscillator | [implemented](ttl_74xx/spec/chips/ttl_74x4060.md) |
| Unknown | 74x4061 | 14-stage asynchronous binary counter with oscillator | [pending](ttl_74xx/spec/chips/ttl_74x4061.md) |
| Unknown | 74x4066 | quad single-pole single-throw analog switch | [excluded](ttl_74xx/spec/chips/ttl_74x4066.md) |
| Unknown | 74x4067 | 16-channel analog multiplexer/demultiplexer | [excluded](ttl_74xx/spec/chips/ttl_74x4067.md) |
| Unknown | 74x4072 | dual 4-input OR gate | [implemented](ttl_74xx/spec/chips/ttl_74x4072.md) |
| Unknown | 74x4075 | triple 3-input OR gate | [implemented](ttl_74xx/spec/chips/ttl_74x4075.md) |
| Unknown | 74x4078 | single 8-input OR/NOR gate | [implemented](ttl_74xx/spec/chips/ttl_74x4078.md) |
| Unknown | 74x4094 | 8-bit three-state shift register/latch | [implemented](ttl_74xx/spec/chips/ttl_74x4094.md) |
| Unknown | 74x4102 | 2-digit BCD presettable synchronous down counter | [implemented](ttl_74xx/spec/chips/ttl_74x4102.md) |
| Unknown | 74x4103 | 8-bit binary presettable synchronous down counter | [implemented](ttl_74xx/spec/chips/ttl_74x4103.md) |
| Unknown | 74x4245 | 8-bit 3V/5V translating transceiver | [implemented](ttl_74xx/spec/chips/ttl_74x4245.md) |
| Unknown | 74x4301 | 8-bit latch, inverting | [implemented](ttl_74xx/spec/chips/ttl_74x4301.md) |
| Unknown | 74x4302 | 8-bit latch, non-inverting | [implemented](ttl_74xx/spec/chips/ttl_74x4302.md) |
| Unknown | 74x4303 | 8-bit D-type flip-flop, inverting outputs | [implemented](ttl_74xx/spec/chips/ttl_74x4303.md) |
| Unknown | 74x4304 | 8-bit D-type flip-flop, non-inverting outputs | [implemented](ttl_74xx/spec/chips/ttl_74x4304.md) |
| Unknown | 74x4305 | dual 4-bit buffer, inverting | [implemented](ttl_74xx/spec/chips/ttl_74x4305.md) |
| Unknown | 74x4306 | dual 4-bit buffer, non-inverting | [implemented](ttl_74xx/spec/chips/ttl_74x4306.md) |
| Unknown | 74x4316 | quad analog switch | [excluded](ttl_74xx/spec/chips/ttl_74x4316.md) |
| Unknown | 74x4351 | 8-channel analog multiplexer/demultiplexer with latch | [excluded](ttl_74xx/spec/chips/ttl_74x4351.md) |
| Unknown | 74x4352 | dual 4-channel analog multiplexer/demultiplexer with latch | [excluded](ttl_74xx/spec/chips/ttl_74x4352.md) |
| Unknown | 74x4353 | triple 2-channel analog multiplexer/demultiplexer with latch | [excluded](ttl_74xx/spec/chips/ttl_74x4353.md) |
| Unknown | 74x4374 | 8-bit dual-rank synchronizer | [implemented](ttl_74xx/spec/chips/ttl_74x4374.md) |
| Unknown | 74x4503 | controller for 64k/256k/1M dynamic RAM | [pending](ttl_74xx/spec/chips/ttl_74x4503.md) |
| Unknown | 74x4510 | BCD decade up/down counter | [implemented](ttl_74xx/spec/chips/ttl_74x4510.md) |
| Unknown | 74x4511 | BCD to 7-segment decoder | [implemented](ttl_74xx/spec/chips/ttl_74x4511.md) |
| Unknown | 74x4514 | 4-to-16 line decoder/demultiplexer, input latches | [implemented](ttl_74xx/spec/chips/ttl_74x4514.md) |
| Unknown | 74x4515 | 4-to-16 line decoder/demultiplexer with input latches; inverting | [implemented](ttl_74xx/spec/chips/ttl_74x4515.md) |
| Unknown | 74x4516 | 4-bit binary up/down counter | [implemented](ttl_74xx/spec/chips/ttl_74x4516.md) |
| Unknown | 74x4518 | dual 4-bit synchronous decade counter | [implemented](ttl_74xx/spec/chips/ttl_74x4518.md) |
| Unknown | 74x4520 | dual 4-bit synchronous binary counter | [implemented](ttl_74xx/spec/chips/ttl_74x4520.md) |
| Unknown | 74x4538 | dual retriggerable precision monostable multivibrator | [excluded](ttl_74xx/spec/chips/ttl_74x4538.md) |
| Unknown | 74x4543 | BCD to 7-segment latch/decoder/driver for LCDs | [implemented](ttl_74xx/spec/chips/ttl_74x4543.md) |
| Unknown | 74x4560 | 4-bit BCD adder | [implemented](ttl_74xx/spec/chips/ttl_74x4560.md) |
| Unknown | 74x4724 | 8-bit addressable latch | [implemented](ttl_74xx/spec/chips/ttl_74x4724.md) |
| Unknown | 74x4764 | programmable dRAM controller | [pending](ttl_74xx/spec/chips/ttl_74x4764.md) |
| Unknown | 74x4799 | Timer for NiCd and NiMH chargers | [pending](ttl_74xx/spec/chips/ttl_74x4799.md) |
| Unknown | 74x4851 | 8-channel analog multiplexer/demultiplexer | [excluded](ttl_74xx/spec/chips/ttl_74x4851.md) |
| Unknown | 74x4852 | dual 4-channel analog multiplexer/demultiplexer | [excluded](ttl_74xx/spec/chips/ttl_74x4852.md) |
| Unknown | 74x5074 | dual positive edge-triggered D-type flip-flop (metastable immune) | [implemented](ttl_74xx/spec/chips/ttl_74x5074.md) |
| Unknown | 74x5245 | octal bidirectional transceiver | [implemented](ttl_74xx/spec/chips/ttl_74x5245.md) |
| Unknown | 74x5300 | fiber optic LED driver | [excluded](ttl_74xx/spec/chips/ttl_74x5300.md) |
| Unknown | 74x5302 | dual fiber optic LED / clock driver | [excluded](ttl_74xx/spec/chips/ttl_74x5302.md) |
| Unknown | 74x5400 | 11-bit line/memory driver, non-inverting | [implemented](ttl_74xx/spec/chips/ttl_74x5400.md) |
| Unknown | 74x5401 | 11-bit line/memory driver, inverting | [implemented](ttl_74xx/spec/chips/ttl_74x5401.md) |
| Unknown | 74x5402 | 12-bit line/memory driver, non-inverting | [implemented](ttl_74xx/spec/chips/ttl_74x5402.md) |
| Unknown | 74x5403 | 12-bit line/memory driver, inverting | [implemented](ttl_74xx/spec/chips/ttl_74x5403.md) |
| Unknown | 74x5555 | programmable delay timer with oscillator | [pending](ttl_74xx/spec/chips/ttl_74x5555.md) |
| Unknown | 74x5620 | octal bidirectional transceiver | [implemented](ttl_74xx/spec/chips/ttl_74x5620.md) |
| Unknown | 74x6000 | logic-to-logic optocoupler, non-inverting | [implemented](ttl_74xx/spec/chips/ttl_74x6000.md) |
| Unknown | 74x6001 | logic-to-logic optocoupler, inverting | [implemented](ttl_74xx/spec/chips/ttl_74x6001.md) |
| Unknown | 74x6010 | logic-to-logic optocoupler, non-inverting | [implemented](ttl_74xx/spec/chips/ttl_74x6010.md) |
| Unknown | 74x6011 | logic-to-logic optocoupler, inverting | [implemented](ttl_74xx/spec/chips/ttl_74x6011.md) |
| Unknown | 74x6300 | programmable dynamic memory refresh timer | [pending](ttl_74xx/spec/chips/ttl_74x6300.md) |
| Unknown | 74x6301 | dynamic memory refresh controller, transparent and burst modes, for 16K, 64K, 256K, and 1M dRAM | [pending](ttl_74xx/spec/chips/ttl_74x6301.md) |
| Unknown | 74x6302 | dynamic memory refresh controller, transparent and burst modes, for 16K, 64K, 256K, and 1M dRAM | [pending](ttl_74xx/spec/chips/ttl_74x6302.md) |
| Unknown | 74x6310 | static column and page mode access detector for dRAM | [pending](ttl_74xx/spec/chips/ttl_74x6310.md) |
| Unknown | 74x6311 | static column and page mode access detector for dRAM | [pending](ttl_74xx/spec/chips/ttl_74x6311.md) |
| Unknown | 74x6323 | programmable ripple counter with oscillator | [pending](ttl_74xx/spec/chips/ttl_74x6323.md) |
| Unknown | 74x6364 | 64-bit flow-through error detection and correction circuit | [pending](ttl_74xx/spec/chips/ttl_74x6364.md) |
| Unknown | 74x6800 | 10-bit FET bus switch with precharge | [implemented](ttl_74xx/spec/chips/ttl_74x6800.md) |
| Unknown | 74x6845 | 8-bit FET bus switch with precharge and extended voltage range | [implemented](ttl_74xx/spec/chips/ttl_74x6845.md) |
| Unknown | 74x7001 | quad 2-input AND gate | [implemented](ttl_74xx/spec/chips/ttl_74x7001.md) |
| Unknown | 74x7002 | quad 2-input NOR gate | [implemented](ttl_74xx/spec/chips/ttl_74x7002.md) |
| Unknown | 74x7003 | quad 2-input NAND gate | [implemented](ttl_74xx/spec/chips/ttl_74x7003.md) |
| Unknown | 74x7006 | two inverters, one 3-input NAND, one 4-input NAND, one 3-input NOR, one 4-input NOR | [implemented](ttl_74xx/spec/chips/ttl_74x7006.md) |
| Unknown | 74x7007 | hex buffer gate | [implemented](ttl_74xx/spec/chips/ttl_74x7007.md) |
| Unknown | 74x7008 | two inverters, three 2-input NAND, three 2-input NOR | [implemented](ttl_74xx/spec/chips/ttl_74x7008.md) |
| Unknown | 74x7014 | hex buffer gate | [implemented](ttl_74xx/spec/chips/ttl_74x7014.md) |
| Unknown | 74x7022 | 4-stage ÷8 Johnson counter with power-up clear | [implemented](ttl_74xx/spec/chips/ttl_74x7022.md) |
| Unknown | 74x7030 | 576-bit FIFO memory (64x9) | [implemented](ttl_74xx/spec/chips/ttl_74x7030.md) |
| Unknown | 74x7032 | quad 2-input OR gates | [implemented](ttl_74xx/spec/chips/ttl_74x7032.md) |
| Unknown | 74x7038 | 9-bit bus transceiver with latch | [implemented](ttl_74xx/spec/chips/ttl_74x7038.md) |
| Unknown | 74x7046 | phase-locked loop with voltage-controlled oscillator and lock detector | [excluded](ttl_74xx/spec/chips/ttl_74x7046.md) |
| Unknown | 74x7060 | 14-stage binary counter with oscillator | [pending](ttl_74xx/spec/chips/ttl_74x7060.md) |
| Unknown | 74x7074 | two inverters, one 2-input NAND, one 2-input NOR, two D-type flip-flops | [implemented](ttl_74xx/spec/chips/ttl_74x7074.md) |
| Unknown | 74x7075 | two inverters, two 2-input NAND, two D-type flip-flops | [implemented](ttl_74xx/spec/chips/ttl_74x7075.md) |
| Unknown | 74x7076 | two inverters, two 2-input NOR, two D-type flip-flops | [implemented](ttl_74xx/spec/chips/ttl_74x7076.md) |
| Unknown | 74x7080 | 16-bit parity generator / checker | [implemented](ttl_74xx/spec/chips/ttl_74x7080.md) |
| Unknown | 74x7132 | quad adjustable comparator with output latches | [excluded](ttl_74xx/spec/chips/ttl_74x7132.md) |
| Unknown | 74x7200 | 2304-bit FIFO memory (256x9) | [implemented](ttl_74xx/spec/chips/ttl_74x7200.md) |
| Unknown | 74x7201 | 4608-bit FIFO memory (512x9) | [implemented](ttl_74xx/spec/chips/ttl_74x7201.md) |
| Unknown | 74x7202 | 9216-bit FIFO memory (1024x9) | [implemented](ttl_74xx/spec/chips/ttl_74x7202.md) |
| Unknown | 74x7203 | 18432-bit FIFO memory (2048x9) | [implemented](ttl_74xx/spec/chips/ttl_74x7203.md) |
| Unknown | 74x7205 | 73728-bit FIFO memory (8192x9) | [implemented](ttl_74xx/spec/chips/ttl_74x7205.md) |
| Unknown | 74x7206 | 147456-bit FIFO memory (16384x9) | [implemented](ttl_74xx/spec/chips/ttl_74x7206.md) |
| Unknown | 74x7240 | octal bus buffer, inverting | [implemented](ttl_74xx/spec/chips/ttl_74x7240.md) |
| Unknown | 74x7241 | octal bus buffer, non-inverting | [implemented](ttl_74xx/spec/chips/ttl_74x7241.md) |
| Unknown | 74x7244 | octal bus buffer, non-inverting | [implemented](ttl_74xx/spec/chips/ttl_74x7244.md) |
| Unknown | 74x7245 | octal bus transceiver, non-inverting | [implemented](ttl_74xx/spec/chips/ttl_74x7245.md) |
| Unknown | 74x7266 | quad 2-input XNOR gate | [implemented](ttl_74xx/spec/chips/ttl_74x7266.md) |
| Unknown | 74x7273 | octal positive edge-triggered D-type flip-flop with reset | [implemented](ttl_74xx/spec/chips/ttl_74x7273.md) |
| Unknown | 74x7292 | programmable divider/timer | [implemented](ttl_74xx/spec/chips/ttl_74x7292.md) |
| Unknown | 74x7294 | programmable divider/timer | [implemented](ttl_74xx/spec/chips/ttl_74x7294.md) |
| Unknown | 74x7340 | 8-bit bus driver with bidirectional registers | [implemented](ttl_74xx/spec/chips/ttl_74x7340.md) |
| Unknown | 74x7403 | 256-bit FIFO memory (64x4) | [implemented](ttl_74xx/spec/chips/ttl_74x7403.md) |
| Unknown | 74x7404 | 320-bit FIFO memory (64x5) | [implemented](ttl_74xx/spec/chips/ttl_74x7404.md) |
| Unknown | 74x7540 | octal buffer/line driver, inverting | [implemented](ttl_74xx/spec/chips/ttl_74x7540.md) |
| Unknown | 74x7541 | octal buffer/line driver, non-inverting | [implemented](ttl_74xx/spec/chips/ttl_74x7541.md) |
| Unknown | 74x7597 | 8-bit shift register with input latches | [implemented](ttl_74xx/spec/chips/ttl_74x7597.md) |
| Unknown | 74x7623 | octal bus transceiver, non-inverting | [implemented](ttl_74xx/spec/chips/ttl_74x7623.md) |
| Unknown | 74x7640 | octal bus transceiver, inverting | [implemented](ttl_74xx/spec/chips/ttl_74x7640.md) |
| Unknown | 74x7643 | octal bus transceiver, non-inverting/inverting | [implemented](ttl_74xx/spec/chips/ttl_74x7643.md) |
| Unknown | 74x7645 | octal bus transceiver, non-inverting | [implemented](ttl_74xx/spec/chips/ttl_74x7645.md) |
| Unknown | 74x7731 | quad 64-bit static shift register | [implemented](ttl_74xx/spec/chips/ttl_74x7731.md) |
| Unknown | 74x7793 | 8-bit noninverting transparent latch with readback | [implemented](ttl_74xx/spec/chips/ttl_74x7793.md) |
| Unknown | 74x7801 | 18432-bit FIFO memory (1024x18), clocked | [implemented](ttl_74xx/spec/chips/ttl_74x7801.md) |
| Unknown | 74x7802 | 18432-bit FIFO memory (1024x18) | [implemented](ttl_74xx/spec/chips/ttl_74x7802.md) |
| Unknown | 74x7803 | 9216-bit FIFO memory (512x18), clocked | [implemented](ttl_74xx/spec/chips/ttl_74x7803.md) |
| Unknown | 74x7804 | 9216-bit FIFO memory (512x18) | [implemented](ttl_74xx/spec/chips/ttl_74x7804.md) |
| Unknown | 74x7805 | 4608-bit FIFO memory (256x18), clocked | [implemented](ttl_74xx/spec/chips/ttl_74x7805.md) |
| Unknown | 74x7806 | 4608-bit FIFO memory (256x18) | [implemented](ttl_74xx/spec/chips/ttl_74x7806.md) |
| Unknown | 74x7807 | 18432-bit FIFO memory (2048x9), clocked | [implemented](ttl_74xx/spec/chips/ttl_74x7807.md) |
| Unknown | 74x7808 | 18432-bit FIFO memory (2048x9) | [implemented](ttl_74xx/spec/chips/ttl_74x7808.md) |
| Unknown | 74x7811 | 18432-bit FIFO memory (1024x18), clocked | [implemented](ttl_74xx/spec/chips/ttl_74x7811.md) |
| Unknown | 74x7813 | 1152-bit FIFO memory (64x18), clocked | [implemented](ttl_74xx/spec/chips/ttl_74x7813.md) |
| Unknown | 74x7814 | 1152-bit FIFO memory (64x18) | [implemented](ttl_74xx/spec/chips/ttl_74x7814.md) |
| Unknown | 74x7815 | 4608-bit bidirectional FIFO memory(2x64x36) | [implemented](ttl_74xx/spec/chips/ttl_74x7815.md) |
| Unknown | 74x7816 | 4608-bit bidirectional FIFO memory(2x64x36) | [implemented](ttl_74xx/spec/chips/ttl_74x7816.md) |
| Unknown | 74x7817 | 2304-bit FIFO memory(64x36) | [implemented](ttl_74xx/spec/chips/ttl_74x7817.md) |
| Unknown | 74x7818 | 2304-bit FIFO memory(64x36) | [implemented](ttl_74xx/spec/chips/ttl_74x7818.md) |
| Unknown | 74x7819 | 18432-bit bidirectional FIFO memory (2x512x18), clocked | [implemented](ttl_74xx/spec/chips/ttl_74x7819.md) |
| Unknown | 74x7820 | 18432-bit bidirectional FIFO memory (2x512x18) | [implemented](ttl_74xx/spec/chips/ttl_74x7820.md) |
| Unknown | 74x7821 | 32768-bit bidirectional FIFO memory (2x512x32) | [implemented](ttl_74xx/spec/chips/ttl_74x7821.md) |
| Unknown | 74x7822 | 32768-bit bidirectional FIFO memory (2x512x32), clocked | [implemented](ttl_74xx/spec/chips/ttl_74x7822.md) |
| Unknown | 74x7823 | 36864-bit FIFO memory (1024x36), clocked | [implemented](ttl_74xx/spec/chips/ttl_74x7823.md) |
| Unknown | 74x7881 | 18432-bit FIFO memory (1024x18), clocked | [implemented](ttl_74xx/spec/chips/ttl_74x7881.md) |
| Unknown | 74x7882 | 36864-bit FIFO memory (2048x18), clocked | [implemented](ttl_74xx/spec/chips/ttl_74x7882.md) |
| Unknown | 74x7884 | 73728-bit FIFO memory (4096x18), clocked | [implemented](ttl_74xx/spec/chips/ttl_74x7884.md) |
| Unknown | 74x8003 | dual 2-input NAND gate | [implemented](ttl_74xx/spec/chips/ttl_74x8003.md) |
| Unknown | 74x8151 | 10-bit inverting/non-inverting buffer | [implemented](ttl_74xx/spec/chips/ttl_74x8151.md) |
| Unknown | 74x8153 | 8-bit serial-to-parallel interface | [implemented](ttl_74xx/spec/chips/ttl_74x8153.md) |
| Unknown | 74x8154 | dual 16-bit counters with output registers | [implemented](ttl_74xx/spec/chips/ttl_74x8154.md) |
| Unknown | 74x8161 | 8-bit synchronous binary counter | [implemented](ttl_74xx/spec/chips/ttl_74x8161.md) |
| Unknown | 74x8240 | octal inverting buffer with JTAG port | [pending](ttl_74xx/spec/chips/ttl_74x8240.md) |
| Unknown | 74x8244 | octal non-inverting buffer with JTAG port | [pending](ttl_74xx/spec/chips/ttl_74x8244.md) |
| Unknown | 74x8245 | octal bus transceiver with JTAG port | [pending](ttl_74xx/spec/chips/ttl_74x8245.md) |
| Unknown | 74x8373 | octal D-type latch with JTAG port | [pending](ttl_74xx/spec/chips/ttl_74x8373.md) |
| Unknown | 74x8374 | octal D-type edge-triggered flip-flop with JTAG port | [pending](ttl_74xx/spec/chips/ttl_74x8374.md) |
| Unknown | 74x8400 | expandable error checker / corrector | [pending](ttl_74xx/spec/chips/ttl_74x8400.md) |
| Unknown | 74x8541 | 8-bit buffer, selectable inverting/non-inverting | [implemented](ttl_74xx/spec/chips/ttl_74x8541.md) |
| Unknown | 74x8543 | octal registered bus transceiver with JTAG port | [pending](ttl_74xx/spec/chips/ttl_74x8543.md) |
| Unknown | 74x8646 | octal bus transceiver and register with JTAG port | [pending](ttl_74xx/spec/chips/ttl_74x8646.md) |
| Unknown | 74x8652 | octal bus transceiver and register with JTAG port | [pending](ttl_74xx/spec/chips/ttl_74x8652.md) |
| Unknown | 74x8818 | 16-bit microprogram sequencer, cascadable | [pending](ttl_74xx/spec/chips/ttl_74x8818.md) |
| Unknown | 74x8832 | 32-bit registered ALU | [pending](ttl_74xx/spec/chips/ttl_74x8832.md) |
| Unknown | 74x8834 | 40-bit register file | [pending](ttl_74xx/spec/chips/ttl_74x8834.md) |
| Unknown | 74x8835 | 16-bit microprogram sequencer, cascadable | [pending](ttl_74xx/spec/chips/ttl_74x8835.md) |
| Unknown | 74x8836 | 32x32-bit multiplier/accumulator | [pending](ttl_74xx/spec/chips/ttl_74x8836.md) |
| Unknown | 74x8837 | 64-bit floating point unit | [pending](ttl_74xx/spec/chips/ttl_74x8837.md) |
| Unknown | 74x8838 | 64-bit barrel shifter | [implemented](ttl_74xx/spec/chips/ttl_74x8838.md) |
| Unknown | 74x8839 | 32-bit shuffle/exchange network | [pending](ttl_74xx/spec/chips/ttl_74x8839.md) |
| Unknown | 74x8840 | digital crossbar switch | [pending](ttl_74xx/spec/chips/ttl_74x8840.md) |
| Unknown | 74x8841 | digital crossbar switch | [pending](ttl_74xx/spec/chips/ttl_74x8841.md) |
| Unknown | 74x8847 | 64-bit floating point and integer unit | [pending](ttl_74xx/spec/chips/ttl_74x8847.md) |
| Unknown | 74x8867 | 32-bit vector processor unit | [pending](ttl_74xx/spec/chips/ttl_74x8867.md) |
| Unknown | 74x8952 | octal registered bus transceiver with JTAG port | [pending](ttl_74xx/spec/chips/ttl_74x8952.md) |
| Unknown | 74x8960 | 8-bit bidirectional latched FutureBus transceiver, inverting | [implemented](ttl_74xx/spec/chips/ttl_74x8960.md) |
| Unknown | 74x8961 | 8-bit bidirectional latched FutureBus transceiver, non-inverting | [implemented](ttl_74xx/spec/chips/ttl_74x8961.md) |
| Unknown | 74x8962 | 9-bit bidirectional latched FutureBus transceiver, inverting | [implemented](ttl_74xx/spec/chips/ttl_74x8962.md) |
| Unknown | 74x8963 | 9-bit bidirectional latched FutureBus transceiver, non-inverting | [implemented](ttl_74xx/spec/chips/ttl_74x8963.md) |
| Unknown | 74x8965 | 9-bit bidirectional latched FutureBus transceiver, latch select | [implemented](ttl_74xx/spec/chips/ttl_74x8965.md) |
| Unknown | 74x8966 | 9-bit bidirectional latched FutureBus transceiver, idle arbitration request / output | [implemented](ttl_74xx/spec/chips/ttl_74x8966.md) |
| Unknown | 74x8980 | JTAG test access port master with 8-bit host interface | [pending](ttl_74xx/spec/chips/ttl_74x8980.md) |
| Unknown | 74x8986 | linkable, multidrop-addressable JTAG transceiver | [pending](ttl_74xx/spec/chips/ttl_74x8986.md) |
| Unknown | 74x8990 | JTAG test access port master with 16-bit host interface | [pending](ttl_74xx/spec/chips/ttl_74x8990.md) |
| Unknown | 74x8994 | JTAG scan-controlled logic/signature analyzer | [pending](ttl_74xx/spec/chips/ttl_74x8994.md) |
| Unknown | 74x8996 | multidrop-addressable JTAG transceiver | [pending](ttl_74xx/spec/chips/ttl_74x8996.md) |
| Unknown | 74x8997 | scan-controlled JTAG concatenator | [pending](ttl_74xx/spec/chips/ttl_74x8997.md) |
| Unknown | 74x8999 | scan-controlled JTAG multiplexer | [pending](ttl_74xx/spec/chips/ttl_74x8999.md) |
| Unknown | 74x9000 | programmable timer with oscillator | [pending](ttl_74xx/spec/chips/ttl_74x9000.md) |
| Unknown | 74x9014 | nine-wide buffer/line driver, inverting | [implemented](ttl_74xx/spec/chips/ttl_74x9014.md) |
| Unknown | 74x9015 | nine-wide buffer/line driver, non-inverting | [implemented](ttl_74xx/spec/chips/ttl_74x9015.md) |
| Unknown | 74x9034 | nine-wide buffer, inverting | [implemented](ttl_74xx/spec/chips/ttl_74x9034.md) |
| Unknown | 74x9035 | nine-wide buffer, noninverting | [implemented](ttl_74xx/spec/chips/ttl_74x9035.md) |
| Unknown | 74x9046 | PLL with band gap controlled VCO | [excluded](ttl_74xx/spec/chips/ttl_74x9046.md) |
| Unknown | 74x9114 | nine-wide inverter | [implemented](ttl_74xx/spec/chips/ttl_74x9114.md) |
| Unknown | 74x9115 | nine-wide buffer | [implemented](ttl_74xx/spec/chips/ttl_74x9115.md) |
| Unknown | 74x9134 | nine-wide buffer, inverting | [implemented](ttl_74xx/spec/chips/ttl_74x9134.md) |
| Unknown | 74x9135 | nine-wide buffer, noninverting | [implemented](ttl_74xx/spec/chips/ttl_74x9135.md) |
| Unknown | 74x9164 | 8-bit shift register (serial in/out, parallel in/out) | [implemented](ttl_74xx/spec/chips/ttl_74x9164.md) |
| Unknown | 74x9240 | 9-bit buffer / line driver, inverting | [implemented](ttl_74xx/spec/chips/ttl_74x9240.md) |
| Unknown | 74x9244 | 9-bit buffer / line driver, non-inverting | [implemented](ttl_74xx/spec/chips/ttl_74x9244.md) |
| Unknown | 74x9245 | 9-bit bidirectional transceiver, non-inverting | [implemented](ttl_74xx/spec/chips/ttl_74x9245.md) |
| Unknown | 74x9323 | programmable ripple counter with oscillator | [pending](ttl_74xx/spec/chips/ttl_74x9323.md) |
| Unknown | 74x9510 | 16×16-bit multiplier/accumulator (compatible to Am29510 and TDC1010) | [pending](ttl_74xx/spec/chips/ttl_74x9510.md) |
| Unknown | 74x9541 | 8-bit buffer / line driver, inverting / non-inverting | [implemented](ttl_74xx/spec/chips/ttl_74x9541.md) |
| Unknown | 74x9595 | 8-bit shift register with latch (serial in, parallel out) | [implemented](ttl_74xx/spec/chips/ttl_74x9595.md) |
| Unknown | 74x40102 | presettable synchronous 2-decade BCD down counter | [implemented](ttl_74xx/spec/chips/ttl_74x40102.md) |
| Unknown | 74x40103 | presettable 8-bit synchronous down counter | [implemented](ttl_74xx/spec/chips/ttl_74x40103.md) |
| Unknown | 74x40104 | 4-bit bidirectional universal shift register | [implemented](ttl_74xx/spec/chips/ttl_74x40104.md) |
| Unknown | 74x40105 | 64-bit FIFO memory (16x4) | [implemented](ttl_74xx/spec/chips/ttl_74x40105.md) |
| Unknown | 74x1616 | 17-bit LVTTL-to-GTLP adjustable edge rate universal bus transceiver | [implemented](ttl_74xx/spec/chips/ttl_74x1616.md) |
| Unknown | 74x1645 | 16-bit LVTTL-to-GTLP adjustable edge rate bus transceiver | [implemented](ttl_74xx/spec/chips/ttl_74x1645.md) |
| Unknown | 74x16209 | 18-bit FET bus exchange switches | [implemented](ttl_74xx/spec/chips/ttl_74x16209.md) |
| Unknown | 74x16210 | 20-bit FET bus switch | [implemented](ttl_74xx/spec/chips/ttl_74x16210.md) |
| Unknown | 74x16211 | 24-bit FET bus switch | [implemented](ttl_74xx/spec/chips/ttl_74x16211.md) |
| Unknown | 74x16212 | 24-bit FET bus exchange switches | [implemented](ttl_74xx/spec/chips/ttl_74x16212.md) |
| Unknown | 74x16213 | 24-bit FET bus exchange switches | [implemented](ttl_74xx/spec/chips/ttl_74x16213.md) |
| Unknown | 74x16214 | 12-bit 1-of-3 FET multiplexer/demultiplexer | [implemented](ttl_74xx/spec/chips/ttl_74x16214.md) |
| Unknown | 74x16222 | 22-bit voltage clamp | [excluded](ttl_74xx/spec/chips/ttl_74x16222.md) |
| Unknown | 74x16232 | synchronous 16-bit 1-of-2 FET multiplexer/demultiplexer | [implemented](ttl_74xx/spec/chips/ttl_74x16232.md) |
| Unknown | 74x16233 | 16-bit 1-of-2 FET multiplexer/demultiplexer | [implemented](ttl_74xx/spec/chips/ttl_74x16233.md) |
| Unknown | 74x16240 | 16-bit inverting buffer/driver with grouped 4-bit output enables (all active-low) | [implemented](ttl_74xx/spec/chips/ttl_74x16240.md) |
| Unknown | 74x16241 | 16-bit non-inverting buffer/driver with grouped 4-bit output enables (1 and 4 active-low) | [implemented](ttl_74xx/spec/chips/ttl_74x16241.md) |
| Unknown | 74x16244 | 16-bit non-inverting buffer/driver with grouped 4-bit output enables (all active-low) | [implemented](ttl_74xx/spec/chips/ttl_74x16244.md) |
| Unknown | 74x16245 | 16-bit bus transceiver | [implemented](ttl_74xx/spec/chips/ttl_74x16245.md) |
| Unknown | 74x16246 | 11-bit incident wave switching bus transceiver | [implemented](ttl_74xx/spec/chips/ttl_74x16246.md) |
| Unknown | 74x16260 | 12-bit to 24-bit multiplexed D-type latches | [pending](ttl_74xx/spec/chips/ttl_74x16260.md) |
| Unknown | 74x16269 | 12-bit to 24-bit registered bus exchanger | [pending](ttl_74xx/spec/chips/ttl_74x16269.md) |
| Unknown | 74x16270 | 12-bit to 24-bit registered bus exchanger | [pending](ttl_74xx/spec/chips/ttl_74x16270.md) |
| Unknown | 74x16271 | 12-bit to 24-bit multiplexed bus exchanger | [pending](ttl_74xx/spec/chips/ttl_74x16271.md) |
| Unknown | 74x16282 | 18-bit to 36-bit registered bus exchanger | [pending](ttl_74xx/spec/chips/ttl_74x16282.md) |
| Unknown | 74x16292 | 12-bit 1-of-2 FET multiplexer/demultiplexer | [implemented](ttl_74xx/spec/chips/ttl_74x16292.md) |
| Unknown | 74x16334 | 16-bit universal bus driver | [implemented](ttl_74xx/spec/chips/ttl_74x16334.md) |
| Unknown | 74x16344 | 1-bit to 4-bit address driver | [implemented](ttl_74xx/spec/chips/ttl_74x16344.md) |
| Unknown | 74x16373 | 16-bit transparent D-type latches | [implemented](ttl_74xx/spec/chips/ttl_74x16373.md) |
| Unknown | 74x16374 | 16-bit edge-triggered D-type flip-flops | [implemented](ttl_74xx/spec/chips/ttl_74x16374.md) |
| Unknown | 74x16377 | 16-bit edge-triggered D-type flip-flops | [implemented](ttl_74xx/spec/chips/ttl_74x16377.md) |
| Unknown | 74x16390 | 16-bit to 32-bit FET multiplexer/demultiplexer bus switch | [implemented](ttl_74xx/spec/chips/ttl_74x16390.md) |
| Unknown | 74x16409 | 9-bit 4-port universal bus exchanger | [pending](ttl_74xx/spec/chips/ttl_74x16409.md) |
| Unknown | 74x16460 | 4-to-1 multiplexed/demultiplexed registered transceiver | [pending](ttl_74xx/spec/chips/ttl_74x16460.md) |
| Unknown | 74x16470 | 16-bit registered transceiver | [implemented](ttl_74xx/spec/chips/ttl_74x16470.md) |
| Unknown | 74x16500 | 18-bit universal bus transceiver (registered, active low clock) | [implemented](ttl_74xx/spec/chips/ttl_74x16500.md) |
| Unknown | 74x16501 | 18-bit universal bus transceiver (registered, active high clock) | [implemented](ttl_74xx/spec/chips/ttl_74x16501.md) |
| Unknown | 74x16524 | 18-bit registered bus transceiver | [implemented](ttl_74xx/spec/chips/ttl_74x16524.md) |
| Unknown | 74x16525 | 18-bit registered bus transceiver | [implemented](ttl_74xx/spec/chips/ttl_74x16525.md) |
| Unknown | 74x16540 | 16-bit inverting buffer/driver with grouped 8-bit output enables (active-low) | [implemented](ttl_74xx/spec/chips/ttl_74x16540.md) |
| Unknown | 74x16541 | 16-bit non-inverting buffer/driver with grouped 8-bit output enables (active-low) | [implemented](ttl_74xx/spec/chips/ttl_74x16541.md) |
| Unknown | 74x16543 | 16-bit registered tranceiver | [implemented](ttl_74xx/spec/chips/ttl_74x16543.md) |
| Unknown | 74x16600 | 18-bit universal bus transceiver (registered, active low clock) | [implemented](ttl_74xx/spec/chips/ttl_74x16600.md) |
| Unknown | 74x16601 | 18-bit universal bus transceiver (registered, active high clock) | [implemented](ttl_74xx/spec/chips/ttl_74x16601.md) |
| Unknown | 74x16612 | 18-bit LVTTL-to-GTL+ universal bus transceiver | [implemented](ttl_74xx/spec/chips/ttl_74x16612.md) |
| Unknown | 74x16616 | 17-bit LVTTL-to-GTL+ universal bus transceiver | [implemented](ttl_74xx/spec/chips/ttl_74x16616.md) |
| Unknown | 74x16620 | 16-bit bus transceiver | [implemented](ttl_74xx/spec/chips/ttl_74x16620.md) |
| Unknown | 74x16622 | 18-bit LVTTL-to-GTL+ bus transceiver | [implemented](ttl_74xx/spec/chips/ttl_74x16622.md) |
| Unknown | 74x16623 | 16-bit bus transceiver | [implemented](ttl_74xx/spec/chips/ttl_74x16623.md) |
| Unknown | 74x16640 | 16-bit bus transceiver | [implemented](ttl_74xx/spec/chips/ttl_74x16640.md) |
| Unknown | 74x16646 | 16-bit bus transceiver and registers | [implemented](ttl_74xx/spec/chips/ttl_74x16646.md) |
| Unknown | 74x16648 | 16-bit bus transceiver and registers | [implemented](ttl_74xx/spec/chips/ttl_74x16648.md) |
| Unknown | 74x16651 | 16-bit bus transceiver and registers | [implemented](ttl_74xx/spec/chips/ttl_74x16651.md) |
| Unknown | 74x16652 | 16-bit bus transceiver and registers | [implemented](ttl_74xx/spec/chips/ttl_74x16652.md) |
| Unknown | 74x16657 | 16-bit bus transceiver with parity generators/checkers | [pending](ttl_74xx/spec/chips/ttl_74x16657.md) |
| Unknown | 74x16721 | 3.3-V 20-bit flip-flop | [implemented](ttl_74xx/spec/chips/ttl_74x16721.md) |
| Unknown | 74x16722 | 22-bit flip-flop | [implemented](ttl_74xx/spec/chips/ttl_74x16722.md) |
| Unknown | 74x16800 | 20-bit FET bus switch | [implemented](ttl_74xx/spec/chips/ttl_74x16800.md) |
| Unknown | 74x16811 | 24-bit FET bus switch | [implemented](ttl_74xx/spec/chips/ttl_74x16811.md) |
| Unknown | 74x16820 | 3.3-V 10-bit flip-flop with dual outputs | [implemented](ttl_74xx/spec/chips/ttl_74x16820.md) |
| Unknown | 74x16821 | 20-bit bus interface flip-flops | [implemented](ttl_74xx/spec/chips/ttl_74x16821.md) |
| Unknown | 74x16823 | 18-bit bus interface flip-flops | [implemented](ttl_74xx/spec/chips/ttl_74x16823.md) |
| Unknown | 74x16825 | 18-bit non-inverting bus buffer/driver | [implemented](ttl_74xx/spec/chips/ttl_74x16825.md) |
| Unknown | 74x16826 | 18-bit inverting bus buffer/driver | [implemented](ttl_74xx/spec/chips/ttl_74x16826.md) |
| Unknown | 74x16827 | 20-bit non-inverting bus buffer/driver | [implemented](ttl_74xx/spec/chips/ttl_74x16827.md) |
| Unknown | 74x16828 | 20-bit inverting bus buffer/driver | [implemented](ttl_74xx/spec/chips/ttl_74x16828.md) |
| Unknown | 74x16831 | 1-to-4 address register/driver | [pending](ttl_74xx/spec/chips/ttl_74x16831.md) |
| Unknown | 74x16832 | 1-to-4 address register/driver | [pending](ttl_74xx/spec/chips/ttl_74x16832.md) |
| Unknown | 74x16833 | dual 8-bit to 9-bit parity bus transceivers | [pending](ttl_74xx/spec/chips/ttl_74x16833.md) |
| Unknown | 74x16834 | 18-bit universal bus driver | [implemented](ttl_74xx/spec/chips/ttl_74x16834.md) |
| Unknown | 74x16835 | 18-bit universal bus driver | [implemented](ttl_74xx/spec/chips/ttl_74x16835.md) |
| Unknown | 74x16841 | 20-bit bus interface D-type latches | [implemented](ttl_74xx/spec/chips/ttl_74x16841.md) |
| Unknown | 74x16843 | 18-bit bus interface D-type latches | [implemented](ttl_74xx/spec/chips/ttl_74x16843.md) |
| Unknown | 74x16853 | dual 8-bit to 9-bit parity bus transceiver | [pending](ttl_74xx/spec/chips/ttl_74x16853.md) |
| Unknown | 74x16857 | 14-bit registered buffer | [implemented](ttl_74xx/spec/chips/ttl_74x16857.md) |
| Unknown | 74x16859 | 13-bit to 26-bit registered buffer | [implemented](ttl_74xx/spec/chips/ttl_74x16859.md) |
| Unknown | 74x16861 | 20-bit FET bus switch | [implemented](ttl_74xx/spec/chips/ttl_74x16861.md) |
| Unknown | 74x16863 | 18-bit bus transceiver | [implemented](ttl_74xx/spec/chips/ttl_74x16863.md) |
| Unknown | 74x16901 | 18-bit universal bus transceiver with parity generators/checkers | [pending](ttl_74xx/spec/chips/ttl_74x16901.md) |
| Unknown | 74x16903 | 3.3-V 12-bit universal bus driver with parity checker | [pending](ttl_74xx/spec/chips/ttl_74x16903.md) |
| Unknown | 74x16912 | 18-bit LVTTL-to-GTLP universal bus transceiver | [implemented](ttl_74xx/spec/chips/ttl_74x16912.md) |
| Unknown | 74x16916 | 17-bit LVTTL-to-GTLP universal bus transceiver | [implemented](ttl_74xx/spec/chips/ttl_74x16916.md) |
| Unknown | 74x16923 | 18-bit LVTTL-to-GTLP universal bus transceiver | [implemented](ttl_74xx/spec/chips/ttl_74x16923.md) |
| Unknown | 74x16945 | 16-bit LVTTL-to-GTLP bus transceiver | [implemented](ttl_74xx/spec/chips/ttl_74x16945.md) |
| Unknown | 74x16952 | 16-bit registered transceiver | [implemented](ttl_74xx/spec/chips/ttl_74x16952.md) |
| Unknown | 74x16973 | 8-bit bus transceiver and transparent D-type latch | [implemented](ttl_74xx/spec/chips/ttl_74x16973.md) |
| Unknown | 74x161284 | 19-bit bus interface | [implemented](ttl_74xx/spec/chips/ttl_74x161284.md) |
| Unknown | 74x162240 | 3.3-V ABT 16-bit buffer/driver | [implemented](ttl_74xx/spec/chips/ttl_74x162240.md) |
| Unknown | 74x162241 | 3.3-V ABT 16-bit buffer/driver | [implemented](ttl_74xx/spec/chips/ttl_74x162241.md) |
| Unknown | 74x162244 | 16-bit buffer/driver | [implemented](ttl_74xx/spec/chips/ttl_74x162244.md) |
| Unknown | 74x162245 | 16-bit bus transceiver | [implemented](ttl_74xx/spec/chips/ttl_74x162245.md) |
| Unknown | 74x162260 | 12-bit to 24-bit multiplexed D-type latch | [implemented](ttl_74xx/spec/chips/ttl_74x162260.md) |
| Unknown | 74x162268 | 12-bit to 24-bit registered bus exchanger | [implemented](ttl_74xx/spec/chips/ttl_74x162268.md) |
| Unknown | 74x162280 | 16-bit to 32-bit registered bus exchanger with byte masks | [pending](ttl_74xx/spec/chips/ttl_74x162280.md) |
| Unknown | 74x162282 | 18-bit to 36-bit registered bus exchanger | [pending](ttl_74xx/spec/chips/ttl_74x162282.md) |
| Unknown | 74x162292 | 12-bit 1-of-2 FET multiplexer/demultiplexer | [implemented](ttl_74xx/spec/chips/ttl_74x162292.md) |
| Unknown | 74x162334 | 16-bit universal bus driver | [implemented](ttl_74xx/spec/chips/ttl_74x162334.md) |
| Unknown | 74x162344 | 1-bit to 4-bit address driver | [implemented](ttl_74xx/spec/chips/ttl_74x162344.md) |
| Unknown | 74x162373 | 3.3-V ABT 16-bit transparent D-type latch | [implemented](ttl_74xx/spec/chips/ttl_74x162373.md) |
| Unknown | 74x162374 | 3.3-V ABT 16-bit edge triggered D-type flip-flop | [implemented](ttl_74xx/spec/chips/ttl_74x162374.md) |
| Unknown | 74x162460 | 4-to-1 multiplexed/demultiplexed registered transceiver | [pending](ttl_74xx/spec/chips/ttl_74x162460.md) |
| Unknown | 74x162500 | 18-bit universal bus transceiver | [implemented](ttl_74xx/spec/chips/ttl_74x162500.md) |
| Unknown | 74x162501 | 18-bit registered transceiver | [implemented](ttl_74xx/spec/chips/ttl_74x162501.md) |
| Unknown | 74x162525 | 18-bit registered bus transceiver | [pending](ttl_74xx/spec/chips/ttl_74x162525.md) |
| Unknown | 74x162541 | 3.3-V ABT 16-bit buffers/drivers | [implemented](ttl_74xx/spec/chips/ttl_74x162541.md) |
| Unknown | 74x162543 | 16-bit latched transceiver | [implemented](ttl_74xx/spec/chips/ttl_74x162543.md) |
| Unknown | 74x162601 | 18-bit universal bus tranceiver | [implemented](ttl_74xx/spec/chips/ttl_74x162601.md) |
| Unknown | 74x162646 | 16-bit registered transceiver | [implemented](ttl_74xx/spec/chips/ttl_74x162646.md) |
| Unknown | 74x162652 | 16-bit registered transceiver | [implemented](ttl_74xx/spec/chips/ttl_74x162652.md) |
| Unknown | 74x162721 | 3.3-V 20-bit flip-flop | [implemented](ttl_74xx/spec/chips/ttl_74x162721.md) |
| Unknown | 74x162820 | 3.3-V 10-bit flip-flop | [implemented](ttl_74xx/spec/chips/ttl_74x162820.md) |
| Unknown | 74x162821 | 20-bit bus interface flip-flops | [implemented](ttl_74xx/spec/chips/ttl_74x162821.md) |
| Unknown | 74x162823 | 18-bit bus interface flip-flops | [implemented](ttl_74xx/spec/chips/ttl_74x162823.md) |
| Unknown | 74x162825 | 18-bit buffer/driver | [implemented](ttl_74xx/spec/chips/ttl_74x162825.md) |
| Unknown | 74x162827 | 20-bit buffer/driver | [implemented](ttl_74xx/spec/chips/ttl_74x162827.md) |
| Unknown | 74x162830 | 1-bit to 2-bit address driver | [implemented](ttl_74xx/spec/chips/ttl_74x162830.md) |
| Unknown | 74x162831 | 1-bit to 4-bit address register/driver | [pending](ttl_74xx/spec/chips/ttl_74x162831.md) |
| Unknown | 74x162832 | 1-bit to 4-bit address register/driver | [pending](ttl_74xx/spec/chips/ttl_74x162832.md) |
| Unknown | 74x162834 | 3.3-V CMOS 18-bit universal bus driver | [implemented](ttl_74xx/spec/chips/ttl_74x162834.md) |
| Unknown | 74x162835 | 18-bit universal bus driver | [implemented](ttl_74xx/spec/chips/ttl_74x162835.md) |
| Unknown | 74x162836 | 20-bit universal bus driver | [implemented](ttl_74xx/spec/chips/ttl_74x162836.md) |
| Unknown | 74x162841 | 20-bit bus interface D-type latch | [implemented](ttl_74xx/spec/chips/ttl_74x162841.md) |
| Unknown | 74x164245 | 16-bit dual supply bus transceiver | [implemented](ttl_74xx/spec/chips/ttl_74x164245.md) |
| Unknown | 74x18245 | scan test devices with 18-bit bus transceivers | [pending](ttl_74xx/spec/chips/ttl_74x18245.md) |
| Unknown | 74x18502 | scan test devices with 18-bit universal bus transceivers | [pending](ttl_74xx/spec/chips/ttl_74x18502.md) |
| Unknown | 74x18504 | scan test devices with 20-bit universal bus transceivers | [pending](ttl_74xx/spec/chips/ttl_74x18504.md) |
| Unknown | 74x18512 | scan test devices with 18-bit universal bus transceivers | [pending](ttl_74xx/spec/chips/ttl_74x18512.md) |
| Unknown | 74x18640 | scan test devices with 18-bit inverting bus transceivers | [pending](ttl_74xx/spec/chips/ttl_74x18640.md) |
| Unknown | 74x18646 | scan test devices with 18-bit transceivers and registers | [pending](ttl_74xx/spec/chips/ttl_74x18646.md) |
| Unknown | 74x18652 | scan test devices with 18-bit transceivers and registers | [pending](ttl_74xx/spec/chips/ttl_74x18652.md) |
| Unknown | 74x182502 | scan test devices with 18-bit universal bus transceivers | [pending](ttl_74xx/spec/chips/ttl_74x182502.md) |
| Unknown | 74x182504 | scan test devices with 20-bit universal bus transceivers | [pending](ttl_74xx/spec/chips/ttl_74x182504.md) |
| Unknown | 74x182512 | scan test devices with 18-bit universal bus transceivers | [pending](ttl_74xx/spec/chips/ttl_74x182512.md) |
| Unknown | 74x182646 | scan test devices with 18-bit transceivers and registers | [pending](ttl_74xx/spec/chips/ttl_74x182646.md) |
| Unknown | 74x182652 | scan test devices with 18-bit transceivers and registers | [pending](ttl_74xx/spec/chips/ttl_74x182652.md) |
| Unknown | 74x20245 | 20-bit dual supply bus transceiver | [implemented](ttl_74xx/spec/chips/ttl_74x20245.md) |
| Unknown | 74x22033 | 8-bit LVTTL-to-GTLP adjustable edge rate registered transceiver | [implemented](ttl_74xx/spec/chips/ttl_74x22033.md) |
| Unknown | 74x22501 | 8-bit universal bus transceiver and two 1-bit bus transceivers | [implemented](ttl_74xx/spec/chips/ttl_74x22501.md) |
| Unknown | 74x25244 | 25-Ω octal bus transceiver | [implemented](ttl_74xx/spec/chips/ttl_74x25244.md) |
| Unknown | 74x25245 | 25-Ω octal bus transceiver | [implemented](ttl_74xx/spec/chips/ttl_74x25245.md) |
| Unknown | 74x25642 | 25-Ω octal bus transceiver | [implemented](ttl_74xx/spec/chips/ttl_74x25642.md) |
| Unknown | 74x29821 | 10-bit bus interface flip-flops | [implemented](ttl_74xx/spec/chips/ttl_74x29821.md) |
| Unknown | 74x29825 | 8-bit bus interface flip-flops | [implemented](ttl_74xx/spec/chips/ttl_74x29825.md) |
| Unknown | 74x29827 | 10-bit bus buffer/driver | [implemented](ttl_74xx/spec/chips/ttl_74x29827.md) |
| Unknown | 74x29828 | 10-bit bus buffer/driver | [implemented](ttl_74xx/spec/chips/ttl_74x29828.md) |
| Unknown | 74x29841 | 10-bit bus interface D-type latches | [implemented](ttl_74xx/spec/chips/ttl_74x29841.md) |
| Unknown | 74x29843 | 9-bit bus interface D-type latches | [implemented](ttl_74xx/spec/chips/ttl_74x29843.md) |
| Unknown | 74x29854 | 8-bit to 9-bit parity bus transceiver | [implemented](ttl_74xx/spec/chips/ttl_74x29854.md) |
| Unknown | 74x29863 | 9-bit bus transceiver | [implemented](ttl_74xx/spec/chips/ttl_74x29863.md) |
| Unknown | 74x29864 | 9-bit bus transceiver | [implemented](ttl_74xx/spec/chips/ttl_74x29864.md) |
| Unknown | 74x32240 | 32-bit bus buffer/driver | [implemented](ttl_74xx/spec/chips/ttl_74x32240.md) |
| Unknown | 74x32244 | 32-bit bus buffer/driver | [implemented](ttl_74xx/spec/chips/ttl_74x32244.md) |
| Unknown | 74x32245 | 36-bit bus tranceiver | [implemented](ttl_74xx/spec/chips/ttl_74x32245.md) |
| Unknown | 74x32316 | 16-bit tri-port universal bus exchangers | [pending](ttl_74xx/spec/chips/ttl_74x32316.md) |
| Unknown | 74x32318 | 18-bit tri-port universal bus exchangers | [pending](ttl_74xx/spec/chips/ttl_74x32318.md) |
| Unknown | 74x32373 | 32-bit D-type latches | [implemented](ttl_74xx/spec/chips/ttl_74x32373.md) |
| Unknown | 74x32374 | 32-bit D-type flip-flops | [implemented](ttl_74xx/spec/chips/ttl_74x32374.md) |
| Unknown | 74x32501 | 36-bit universal bus transceiver | [implemented](ttl_74xx/spec/chips/ttl_74x32501.md) |
| Unknown | 74x32543 | 36-bit registered bus transceiver | [implemented](ttl_74xx/spec/chips/ttl_74x32543.md) |
| Unknown | 74x32973 | 16-bit bus transceiver and transparent D-type latch | [implemented](ttl_74xx/spec/chips/ttl_74x32973.md) |
| Unknown | 74x322244 | 32-bit buffer/driver | [implemented](ttl_74xx/spec/chips/ttl_74x322244.md) |
| Unknown | 74x322374 | 32-bit D-type flip-flops | [implemented](ttl_74xx/spec/chips/ttl_74x322374.md) |
| Unknown | 74x324245 | 32-bit dual supply bus transceiver | [implemented](ttl_74xx/spec/chips/ttl_74x324245.md) |
The 6507 year is historically reported as 1975; the exact manufacturer launch
notice remains unverified. Technical package behavior uses the MOS family
datasheet and photographed die ties. See the [6507 overview](mos_6507/README.md)
for sources and the [measured package report](mos_6507/report/final_report.md).

The 6510 entry uses a by-1982 bound from the manufacturer's November 1982
preliminary datasheet. See the [6510 history and source ledger](mos_6510/README.md)
and [measured report](mos_6510/report/final_report.md), including the
independent emulators' reset disagreement and sampled charge limitations.

The 6526 is documented by the November 1981 preliminary manufacturer sheet;
its exact launch remains unconfirmed. The [CIA overview](mos_6526/README.md)
separates the verified timer foundation from the remaining device work.

The Ricoh RP2A03 and RP2C02 entries record **1983**, the year the Family
Computer that introduced them launched in Japan
([history](https://en.wikipedia.org/wiki/Nintendo_Entertainment_System#History)).
No month-level chip date is asserted. Behaviour is sourced from the NESdev
wiki, which is compiled from the Visual 2A03/2C02 die simulations and
hardware tests; see the [2A03 overview](ricoh_2a03/README.md),
[2C02 overview](ricoh_2c02/README.md) and their measured reports.

The WDC W65C816S entry records **1984**, the year WDC sampled the part
after announcing it in 1983 ([history](https://en.wikipedia.org/wiki/WDC_65C816)).
The Ricoh 5A22, 5C77 and 5C78 and the Sony SPC700, S-SMP and S-DSP entries
record **1990**, the year the Super Famicom that introduced them launched in
Japan ([history](https://en.wikipedia.org/wiki/Super_Nintendo_Entertainment_System#History)).
No month-level chip date is asserted. Behaviour is sourced from fullsnes and
the SNESdev wiki; see each chip README and its measured report.

## Canonical family folders and chip tracking

Family issues own the corresponding root folder; physical chips use member sub-issues and member folders. Shared RTL is linked rather than copied. The historical chip index above retains each sourced introduction year.

- [amd_am25xx](amd_am25xx/README.md)
- [amd_am26xx](amd_am26xx/README.md)
- [amd_am29xx](amd_am29xx/README.md)
- [amd_am29xxx](amd_am29xxx/README.md)
- [amd_am486](amd_am486/README.md)
- [amd_am5x86](amd_am5x86/README.md)
- [amd_k5](amd_k5/README.md)
- [amd_k6](amd_k6/README.md)
- [intel_8086_8088](intel_8086_8088/README.md)
- [intel_80386](intel_80386/README.md)
- [intel_80387](intel_80387/README.md)
- [intel_i486](intel_i486/README.md)
- [intel_mcs4](intel_mcs4/README.md)
- [intel_mcs8](intel_mcs8/README.md)
- [intel_p6](intel_p6/README.md)
- [intel_pentium](intel_pentium/README.md)
- [mos_6502_family](mos_6502_family/README.md)
- [sun_sparc](sun_sparc/README.md)

The numbered 74-series parts stay in the single [ttl_74xx](ttl_74xx/README.md) library folder, which owns the RTL, formal and testbench files for every implemented 74xx number. The identified physical packages that a board actually used keep member profiles under [ttl_74xx/members/](ttl_74xx/members/README.md); those profiles link the shared model instead of copying it.

The [Apple II support-package library](apple_ii_chips/README.md) retains shared board models; their 74LS member profiles belong to the 74-series issue, and the remaining identified package profiles are children of the Apple II support tracker. An unqualified generic mask ROM is not treated as an identified physical chip.
