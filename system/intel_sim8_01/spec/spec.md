# intel_sim8_01 specification

Status: Building (issue #448).

## Historical sources and provenance

The SIM8-01 was Intel's first development/prototyping system for the 8008
CPU, introduced with the MCS-8 microcomputer set (1972). It is a single
board microcomputer: 8008-1 CPU, 1K x 8 static RAM (1101), sockets for
2K x 8 PROM (1702/1702A), two input ports and four output ports (8 bits
each), a two-phase clock generator and TTL/transistor TTY interface
circuits for an ASR-33 teletype. The board supports expansion to 16K x 8
memory and to a full complement of 8 input / 24 output ports.

Primary sources used:

1. Intel MCS-8 User's Manual, Rev 4, November 1973 (scan transcription
   kept in `design/intel_mcs8/intel_8008/references/`; PDF of the same
   scan in the repository `references/` folder). Section VII describes the
   SIM8-01 in detail (specifications, block diagram, schematic on pages
   30-31, timing diagram, memory organization, interrupt/start procedure,
   READY single-step, I/O ports, TTY interface circuits and the full board
   pin description). Appendix IV documents the ASR-33 modifications;
   Appendix V contains the original Intel example programs used here.
2. Intel MCS-8 User's Manual, Rev 2, November 1972 (Internet Archive copy
   of the bitsavers scan, item `bitsavers_intelMCS88ov72_6148793`).
   Contains an additional "SIM8-01 MEMORY ORGANIZATION" figure, the
   detailed bootstrap/memory-loader operating procedure and a listing of
   the bootstrap loader control program (tapes A0860, A0861, A0862,
   October 2, 1972).
3. Intel application note / MP7-03 PROM programmer documentation
   (DeRamp MFE archive) which confirms the tape numbers of the control
   programs used with the SIM8-01 and the optional MP7-03 PROM programmer
   board.

The example programs run in this system are transcribed from the source
listings in the two manuals above:

- A0800 TTY and tape reader control program (Appendix V B).
- A0801 memory chip select decodes and output test program (Appendix V C).
- A0802 RAM test program (Appendix V D).
- A0860 / A0861 / A0862 (Oct 2, 1972) and A0860 / A0861 / A0863
  (Nov 16, 1972) bootstrap loader control programs (Appendix V E and
  Rev 2 section IX). The bootstrap loader is the MCS-8 "operating
  system" PROM monitor: it loads 256-byte RAM banks from the TTY paper
  tape reader in a BNPF-like octal format and executes programs in RAM.

The machine code for the transcribed programs is produced by a small
8008 assembler written for this repository (see `scripts/asm8008.py`).
The assembler opcode table is generated from the verified
`design/intel_mcs8/intel_8008/spec/opcode_ledger.md`.

### Introduction date

The MCS-8/8008 was introduced in spring 1972; the SIM8-01 was sold from
late 1972 (manual Rev 2, Nov 1972, documents it). The exact first-sale
month is not sourced within this repository; the board is dated to 1972
with the note that Rev 2 of the manual (Nov 1972) already describes the
board and its October 1972 revision note ("SIM8-01 boards built prior to
October, 1972 must be modified ...") fixes a lower bound for early
boards.

## Hardware and integration

### Board scope (base SIM8-01)

The base SIM8-01 board is modeled:

- CPU: Intel 8008-1, pin-level model
  (`intel_8008_native`), multiplexed 8-bit bus, S0-S2 state outputs,
  SYNC, READY, INTERRUPT, T1I interrupt cycle and the STOPPED state.
  The CPU core is the verified `intel_8008` design (issue #318).
- Clock: two-phase non-overlapping clock generator, 500 kHz (2 us
  period) primary phase 1/phase 2 as documented (9602 one-shots on the
  board; alternate clock connector pins on the schematic). The design
  models the system clock at 500 kHz; the 8008-1 permits up to 800 kHz,
  but all Intel TTY software is synchronized to 500 kHz.
- Memory: 8 sockets for 256-byte 1702/1702A PROMs (ROM 0-7) and
  4 banks of 256-byte 1101 static RAM (RAM bank 0-3). Factory memory map:
  ROM 0x000-0x7FF (2K), RAM 0x800-0xBFF (1K), expansion from 0xC00.
  Jumper boxes C/D/E allow re-arrangement; the model parameterizes the
  decode and defaults to the factory map.
- I/O: two input ports (0, 1) and four output ports (0-3), each 8 bits.
  Output ports latch data and complement it (documented: "all output
  ports complement data"). Port decode on the 8008 I/O bus:
  - INP 0 (input port 0, bits 0-7) - bit 0 is DATA IN from the TTY
    receiver (J2-83 to J1-11).
  - INP 1 (input port 1) - used by the optional MP7-03 PROM programmer;
    reads 0 on the base board.
  - OUT 8 (output port 0) - binary output latch (test display).
  - OUT 9 (output port 1) - TTY character display latch.
  - OUT 10 (output port 2) bit 0 - DATA OUT to the TTY transmitter
    (J1-84 to J2-36).
  - OUT 11 (output port 3) bit 0 - READER CONTROL for the paper tape
    reader relay (J2-27 to J2-44).
  - Output ports 12-31 decode on expansion only (no effect on the base
    board), matching the documented "full complement of twenty-four
    output ports" expansion path.
- Teletype: ASR-33 (full duplex, 20 mA loop), modified per Appendix IV:
  internal current source 1450 ohms, full-duplex wiring, 20 mA receiver,
  relay on the paper tape reader drive. The TTY serial format is the
  documented 11-bit frame: idle (mark), start bit (space), 8 data bits
  LSB first, stop/idle bits, 9.09 ms per bit at 110 baud.
- Interrupt / start-up: interrupt latch (A33) reset by T1I; the
  interrupt input port (data bus) jams an instruction during T1I. Two
  interrupt paths via jumper box B: direct (J1-1 to A3 pin 4, factory)
  and through A15 (interrupt recognized only in STOPPED state) used to
  sense the TTY start character. Documented start procedure: power on,
  reset with an INTERRUPT on RST, change the interrupt port instruction
  to NOP, start with an INTERRUPT.
- READY: buffered, active-low at J1-30; used for single-step control
  (the host front panel holds the CPU in WAIT between machine cycles).

### Not modeled / out of scope

- The MP7-03 PROM programmer board and its 3204/3205 programming path
  (expansion; documented in the manuals, not part of the base board).
- The A0864+ full "SIM8 Hardware Assembler" PROM set (Appendix I) and
  the BNPF tape generator (A0848-A0850); their listings are not fully
  reproduced here and their binaries are not available.
- Physical board details (layout, power supply, switches/LEDs beyond the
  functional front panel), and the ASR-33 mechanics (paper tape punch).
- Expansion memory above 0xC00 (memory bank switching via output port).

### Clocks and reset

- System clock `clk` runs the 8008 native model at 500 kHz equivalent
  (one phase per clock; two clocks per state; the native model documents
  this abstraction).
- `rst_n` active-low (synchronous per repo convention).
- The CPU leaves reset in the STOPPED state (`BOOT_STOPPED=1`) as the
  silicon does; execution starts through the documented interrupt
  procedure.

### System bus

Board-side bus interface follows `intel_8008_bus` semantics (address
latches at T1/T2, cycle code CC0/CC1, T3 commit strobes). The model
retains the SIM8-01-style 3404 address latches and 3205 state decoder
for the address path (as in the 8008 design's native SIM8-path test).

## Firmware (ROM images)

The control PROM images and example programs are built by
`scripts/asm8008.py` from the manual listings:

- `images/monitor_a0862.hex` - bootstrap loader control program
  A0860/A0861/A0862, address 0x000-0x2FF (3 x 256-byte PROMs).
- `images/a0800_tty.hex`, `images/a0801_cstest.hex`,
  `images/a0802_ramtest.hex` - example programs built for RAM loading
  at bank start (0x800/0x900/0xA00/0xB00).
- `images/loader_tape_*` - paper tape images in the documented octal
  BNPF-ish format used by the monitor to load RAM banks.

## Host interface

- Front panel: a web UI over the RTL simulator (functional-first)
  controlling reset, interrupt-start (jam RST/NOP), READY single-step,
  run/pause, memory read, output port lamps (LEDs), CPU state display
  (PC, A, flags), and the TTY/tape media bridge.
- ASR-33 emulation: keyboard input feeds the serial receive line; printer
  output decodes the transmit serial line to ASCII; the paper tape reader
  is fed from a tape image, with READER CONTROL on output port 3.
- Waveform capture: VCD file of the board signals for Surfer (run in
  batch mode; a running web session exposes VCD download).

### Verification environment

Commands used to build and run everything (run from this folder):

```
./scripts/run_all.sh          # lint + sim + synth + report checks
./scripts/run_sim.sh          # all testbenches
./scripts/run_host.sh         # build the host simulator and start the web UI
```

## Acceptance criteria

1. The base SIM8-01 board boots with the authentic bootstrap loader
   (A0860/A0861/A0862) using the documented interrupt- jam start
   procedure (RST reset, NOP start).
2. The bootstrap loader loads the original Intel example programs from a
   paper tape image (octal format) into RAM banks and executes them:
   - A0801 chip-select/output test walks RAM and lights output latches;
   - A0802 RAM test runs the full RAM pattern walk (no error);
   - A0800 TTY control program echoes/transmits characters on the TTY.
3. TTY serial I/O is exercised at the documented 110 baud/500 kHz timing,
   including start-character interrupt wake-up from STOPPED.
4. The public API and web front end expose the front panel, memory/port
   readout, tape loading and waveform capture with reproducible evidence.
5. Lint (verilator --lint-only -Wall), simulation and Yosys synthesis all
   pass for the RTL in this folder.
