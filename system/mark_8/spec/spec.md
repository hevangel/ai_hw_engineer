# Mark-8 specification

Status: implemented and verified at RTL level (see `report/final_report.md`).

The Mark-8 is the Intel 8008-based "Personal Minicomputer" that Jonathan A.
Titus described in the July 1974 issue of *Radio-Electronics*. This folder
reconstructs its board-level behavior in SystemVerilog and provides a
historically styled browser front panel over the RTL simulation.

## Historical sources and provenance

- *Radio-Electronics*, July 1974, "Build the Mark 8 Minicomputer", by Jon
  Titus, pages 29-33, plus the 52-page construction booklet sold by the
  magazine. The cover and article text are archived at
  [worldradiohistory.com](https://www.worldradiohistory.com/Archive-Radio-Electronics/70s/1974/Radio-Electronics-1974-07.pdf).
- The construction booklet is the primary source for board parts lists,
  memory jumper charts and panel operation. Scans are published at
  [8008chron.com](https://www.8008chron.com/mark8.pdf),
  [bytecollector.com](https://bytecollector.com/m8_docs.htm) and
  [8008.classiccmp.org](http://8008.classiccmp.org//Mark-8.pdf). The
  bytecollector "Const-NEW" scan is searchable and was used for this
  reconstruction.
- Jon Titus's own account: [The Mark-8 and Me](https://www.jameco.com/Jameco/workshop/MyStory/mark8-designer.html)
  and the [Blinkenlights interview](https://blinkenlights.com/titustalks.shtml).
- Reproduction board and documentation notes: [mark-8.com](https://mark-8.com/),
  [kalinchuk.com](https://www.kalinchuk.com/product-page/mark-8-minicomputer-reproduction-pcb-set),
  [Bryan's Old Computers](https://bytecollector.com/m8_docs.htm).
- The [Intel 8008](../../design/intel_mcs8/intel_8008/README.md) design in this
  repository supplies the tested CPU RTL and its MCS-8 user-manual
  transcription.

### Licensing

The article, the construction booklet, board artwork and scanned manuals are
copyrighted (Gernsback Publications / Radio-Electronics and Jon Titus). They
are **not** redistributed here. Local reference copies live only in the
git-ignored `work/references/` directory. `spec/reference/README.md` records
where to obtain them. All text, RTL and tests in this folder are original.

## Hardware and integration

The Mark-8 is six double-sided boards on a common backplane plus a front
panel. The reconstructed machine uses the repository's tested
`intel_8008_native` CPU (multiplexed bus, `S0-S2`, `SYNC`, `READY`,
`INTERRUPT`) and implements the Mark-8 board logic around it:

- **CPU board** - Intel 8008, two-phase clock generation, state decoder,
  `IN`/`OUT` steering and bus buffers. The 8008 is the only chip from
  `design/`; the TTL glue is modeled functionally.
- **Memory Address/Manual Control board** - 8-bit HI and LO address latches
  built from SN74193 programmable counters, monostable-shaped manual pulses,
  and the LAH/LAL/DEPOSIT/EXAMINE controls.
- **Memory board** - Intel 1101 (256 x 1) static RAM, 32 sockets per board for
  1 KiB, up to four boards (4 KiB). A SN7442 decodes 256-word blocks.
- **Input Multiplexer board** - selects memory or one of the two external
  input ports, and the interrupt instruction port, onto the CPU bus.
- **Output Ports board** - 7475 quad latches, 7442 port decoder. Four latches
  per board, up to eight with a second board.
- **LED Register Display board** - 32 LEDs showing HI address, LO address,
  memory data and output port 0.
- **Front panel** - eight switch-register switches, LAH, LAL, DEPOSIT,
  EXAMINE, INTERRUPT/JAM, RUN/SINGLE STEP, INTERRUPT, SINGLE STEP, a power
  LED, and the 32-LED readout.

The article's parts list specifies a 4.000 MHz crystal on the CPU board and a
"2 phase 500 kHz clock" drawn in the construction section. At that clock the
article quotes about 50,000 instruction steps per second. The two-phase
waveform, the 7476 divider and the 74123 pulse shaping are abstracted: the
simulation clock input is the resulting 500 kHz CPU phase clock and the CPU's
internal phase sequencing is supplied by `intel_8008_native`.

### Memory map

The 8008 has a 14-bit address space (16 KiB). The article documents a maximum
of four 1 KiB memory boards. The reconstruction implements the fully populated
4 KiB configuration:

| Address range | Board | Contents |
| --- | --- | --- |
| `0000-03FF` | Memory 1, blocks A-D | 1101 RAM |
| `0400-07FF` | Memory 2, blocks A-D | 1101 RAM |
| `0800-0BFF` | Memory 3, blocks A-D | 1101 RAM |
| `0C00-0FFF` | Memory 4, blocks A-D | 1101 RAM |
| `1000-3FFF` | none | reads 0, writes ignored |

The 256-word block is selected by address bits 9:8 and the board by bits 11:10
(`addr[11:10]` board, `addr[9:8]` block, `addr[7:0]` word). The article states
that boards must be added in numerical order and blocks in A, B, C, D order to
avoid gaps. The exact numeric board base addresses are inferred from the
jumper chart and that ordering, since the scanned text does not print a
numeric map.

### I/O map

The 8008 places the port field of an I/O instruction on the bus during T2.
The Mark-8 decodes it with a 7442.

| Code (MMM) | Direction | Mark-8 function |
| --- | --- | --- |
| 0 | INP | external input port 0 |
| 1 | INP | external input port 1 |
| 2-7 | INP | not wired; reads 0 |
| 0 | OUT | decoder output 0, unused by the default jumpers |
| 1 | OUT | latch A / "output port 0" on the LED readout |
| 2-4 | OUT | latches B-D (basic Output Ports board) |
| 5-7 | OUT | latches E-G (second Output Ports board; the eighth latch is not usable) |
| 8-31 | - | not decoded |

The article calls the display latch "output port 0" while its instruction is
`01 010 001` (octal 121, 8008 port 8, MMM = 1). The reconstruction keeps that
naming: panel port 0 is latch code 1. The 8008 core reports the T2 port word as
`io_port`, from which the Mark-8 code is `io_port - 7` for outputs and
`io_port` for inputs; this arithmetic is an artifact of the core's 5-bit port
encoding (see the assumption ledger).

### Interrupt

The 8008 interrupt cycle (`T1I`) executes an instruction jammed onto the bus.
On the Mark-8 the interrupt instruction port is the eight switch-register
switches, so the operator can enter any one-byte instruction (normally
`RST 0-7`, `HLT` or `NOP`). An interrupt request is held until the CPU enters
T1I. `RST n` points to `HI = 00`, `LO = n*8` (the article's table lists
`005 -> 000`, `015 -> 010`, ... `075 -> 070` octal).

### Manual operation

With `INTERRUPT/JAM` in JAM and `RUN/SINGLE STEP` in SINGLE STEP:

- `LAH` loads the switch register into the HI address latch.
- `LAL` loads the switch register into the LO address latch.
- `DEPOSIT` writes the switch register to the addressed memory word and
  increments the 14-bit address.
- `EXAMINE` increments the address without writing.

The LED readout shows the HI and LO latches, the memory data at that address,
and output port 0. `SINGLE STEP` advances one complete 8008 machine cycle;
`RUN` lets the CPU run continuously. The article's switch-mode requirements
are enforced by the RTL (`deposit`/`examine` are ignored unless `jam` is set
and `run` is clear).

## Feature classification

| Feature | Status | Basis |
| --- | --- | --- |
| Intel 8008 CPU, 14-bit address, 8-bit data | VERIFIED | Article, Intel MCS-8 manual, existing RTL |
| 4.000 MHz crystal, 500 kHz two-phase clock | VERIFIED | CPU board parts list, clock schematic caption |
| Six boards and their chip lists | VERIFIED | Construction-booklet parts lists |
| 1101 RAM, 256 x 1, 8 chips minimum | VERIFIED | Article text |
| 1 KiB per memory board, four boards maximum | VERIFIED | Article text, jumper chart |
| Two input ports | VERIFIED | Article text |
| Four output latches, eight with a second board | VERIFIED | Article text, parts list |
| 32-LED readout (HI, LO, memory, output 0) | VERIFIED | LED board parts list, article text |
| Switch register, LAH, LAL, DEPOSIT, EXAMINE | VERIFIED | Article controls section |
| Address auto-increment on DEPOSIT/EXAMINE | VERIFIED | Article text |
| Interrupt instruction port = switch register | VERIFIED | Article interrupt section |
| Board base addresses `0000`, `0400`, ... | INFERRED | Jumper chart + required board/block order |
| Exact SPDT/momentary assignment of each panel control | INFERRED | Parts list counts switches; article describes functions |
| Two-phase waveform, 7476 divider, 74123 timing | APPROXIMATED | Clock frequency and phase abstraction modeled; analog timing not |
| 1101 access timing and refresh behavior | APPROXIMATED | Zero-wait-state RAM; 1101 is static |
| TTL fan-out, loading, rise times, power supply | UNKNOWN / not modeled | Digital functional model only |
| Physical board layout, wiring, backplane pinout | UNKNOWN | Not reconstructed; no board artwork reproduced |
| ASCII keyboard / TV Typewriter interface | CORROBORATED, optional | Article describes it; not part of this reconstruction's panel |

## Assumption ledger

- `ASSUMPTION:` The 4 MHz crystal is divided by eight to make the documented
  500 kHz two-phase clock. The article prints both numbers but the extracted
  text does not show the divider equation; 4 MHz / 8 = 500 kHz is the only
  simple division that matches.
- `ASSUMPTION:` Four fully populated 1 KiB boards are implemented. The article
  allows a 256-word minimum and 4 KiB maximum; the full configuration is the
  most useful and covers every documented address.
- `ASSUMPTION:` Memory board N (1-4) occupies `0400*(N-1)` through
  `0400*N-1`, and blocks A-D are consecutive 256-word blocks. This follows
  the article's "add boards in numerical sequence" and "blocks in A, B, C, D
  sequence" rules.
- `ASSUMPTION:` Output latch code 1 is the LED display latch the article calls
  output port 0; codes 2-7 are latches B-G. The article's default jumper note
  (`A=1, B=2, C=3, D=4`) and its OUT 121 example pin this mapping; one later
  sentence calls MMM = 3 "output port 3", which is inconsistent with zero-based
  latch naming and is treated as a code number, not a latch name.
- `ASSUMPTION:` The 8008 core's `io_port` encoding is `op[5:1]`; therefore
  Mark-8 output code = `io_port - 7` and input code = `io_port`. This is
  verified against the core's opcode ledger and the Mark-8's OUT 121 example.
- `ASSUMPTION:` The interrupt switch is a momentary request latched until the
  CPU enters T1I. The article's hardware uses the External Interrupt line; the
  exact latch is not legible in the scan.
- `ASSUMPTION:` Single-step advances one machine cycle (the article says
  "a complete computer cycle"), not one whole instruction; several presses
  are needed for a multi-cycle instruction.
- `ASSUMPTION:` Bits 7:6 of the HI latch are CPU cycle-control bits, so manual
  address increment preserves them and only the 14 address bits count.
- `ASSUMPTION:` The 1101 memory is modeled as a flat zero-wait-state RAM. No
  1101 refresh or access-time limit is needed (the 1101 is static), but its
  electrical timing is not modeled.

## Unsupported behavior

- No analog clock generation (crystal, 7476 divider, 74123 monostables), no
  TTL loading, rise times, power supply or backplane wiring.
- No ASCII keyboard/TV Typewriter hardware; only the two generic input ports
  and the output latches they would attach to.
- No paper-tape, cassette or other third-party peripherals.
- No physical FPGA or original-hardware validation.
- The eighth output latch of the second Output Ports board is not usable, as
  the article states.
- Memory above 4 KiB is not implemented.

## Acceptance criteria

- Panel can load an address, deposit and examine bytes, with automatic address
  increment and the four LED groups following the selected address.
- `INP 0` / `OUT 8` (Mark-8 input port 0 / display port 0) and `HLT` execute on
  the 8008 and drive the output latch.
- An interrupt with a switch-register `RST` instruction restarts a halted
  program and the new program run completes.
- Single-step advances exactly one machine cycle.
- Memory decode covers all four boards and leaves `1000-3FFF` unmapped.
- The browser front panel drives the RTL only; JavaScript contains no CPU or
  peripheral logic.
- The documented commands and results are reproducible in the project tool
  image; limitations above are stated in the report.

## References

- [Mark-8 construction and sources](reference/README.md)
- [Implementation plan](../plans/implementation_plan.md)
- [Test plan](../plans/testplan.md)
- [Final report](../report/final_report.md)
