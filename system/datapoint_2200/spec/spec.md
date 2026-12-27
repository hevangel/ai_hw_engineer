# Datapoint 2200 Version I specification

Target: a Computer Terminal Corporation (later Datapoint) 2200 **Version I**,
serial processor, 8K bytes of shift-register memory (model 2200-108), built-in
80×12 display, keyboard and two cassette decks. No RAM memory, parallel
processor, interrupts or second register set: those are Version II.

## Evidence classes

| Class | Meaning here |
|---|---|
| VERIFIED | Checked in this repository against an original drawing's netlist or original software |
| CORROBORATED | Two independent sources agree |
| INFERRED | Read from one source, or derived from drawings, without an independent check |
| APPROXIMATED | Deliberately simplified; the difference is stated |
| UNKNOWN | No source found |

## Sources

No scan, tape image or netlist is committed. The table gives where each one is
and the SHA-256 of the file used. Copyright status of the Datapoint documents
and tapes is not stated by the archives; treat them as copyrighted.

| Id | Document | Where | SHA-256 |
|---|---|---|---|
| PM71 | *2200 Programmer's Manual*, August 1971, 166 pages, with the operating system listing | archive.org `bitsavers_datapoint2anAug71_13599491` | `56bca724341003524146691557d729c5f89f0710ea03aaae475cceea03df374d` |
| RM | *2200 Reference Manual, Version I & II* | archive.org `bitsavers_datapoint2ual_1859985` | `c133d2df0693a994b13a77ad9bd68257338b341ca7f2325896c739ebd31d1299` |
| DP | *2200 Drawing Package*, 98 sheets, revisions of 1970–73 | archive.org `bitsavers_datapoint2ge_21221924` | `6fad14545823a62fd0c0ac2ac9bbd8007de48cc5fc46023d7687909ec62b2ef9` |
| CTOS | *Cassette Tape Operating System*, May 1972 | archive.org `bitsavers_datapoints0CassetteTapeOperatingSystemMay1972_3471638` | `60f2bbbc9e34e7a576747513554c9d51a96aed8684993dd90b293c593e302bc0` |
| PL72 | Price list, July 1972 | archive.org `bitsavers_datapoint2stJul1972_99494` | `5cbf6dc307de0c7650db04d1acdb0f54f521198d517de50b3ace94c12596fd08` |
| NET | KiCad capture of the processor and decoder boards; Intel 1405A data sheet, June 1971; 1971 operating system source | [bread80/datapoint2200](https://github.com/bread80/datapoint2200) at `40bf36de` — **no licence**, so read only, nothing copied | git commit |
| SIM | Dumps of original cassettes. The repository also has an emulator, `dp2200sim`, used for one comparison by `tests/compare_emulator.py` | [MattisLind/dp2200](https://github.com/MattisLind/dp2200) at `557786db` — Apache-2.0 for the code | git commit |
| KS | Ken Shirriff, [From the Datapoint 2200 to the 8086](https://www.righto.com/2023/08/datapoint-to-8086.html) | web | – |
| B80 | [Datapoint 2200, 8008, 8080 and Z80 instruction sets compared](https://bread80.com/2022/07/09/comparing-datapoint-2200-8008-8080-and-z80-instruction-sets/) | web | – |

Drawings used: decoder 03-1-01-0017 rev N; processor 0019 rev M; memory 0020
rev K; keyboard logic 0021 rev J; display control 0011 rev K; demodulator 0032
rev K; modulator 0042 rev B; tape deck 0037; keyboard 0014.

**Dates.** RM section 1.1: "In early 1970, Datapoint Corporation introduced…"
the 2200, and "in early 1972" Version II. That is the maker's own statement,
printed later; no announcement of 1970 was available to confirm the month.

## Fidelity

| Level | State |
|---|---|
| 1. Instruction set | VERIFIED: every documented code against PM71, and all 256 codes against the processor board netlist |
| 2. Architecture | VERIFIED for the processor (bit-serial, recirculating memory, P in the address counter, stack scratch word); INFERRED from drawings for the peripherals |
| 3. Cycle timing | VERIFIED per clock phase for the processor against the netlist; display and tape rates follow the drawings and manual, not measurements |
| 4. TTL topology | Not reproduced. The RTL has the board's registers and control flip-flops but not its gates. The oracle simulates the package-level netlist; the machine does not |

## Clocks

`clk` is PHASE CLOCK, 4.92 MHz (203 ns). Forty clocks make one memory word of
8.13 µs: eight data steps and two gap steps of four phases, T0–T3 (DP 0017).
INTERFACE CLOCK is 153.75 kHz. The display has a 14.9 MHz crystal; here its
column rate, 7.45 MHz / 14, is divided from `clk` (APPROXIMATED: ±1 clock).

Reset `rst_n` is synchronous and stands for power-on.

## Memory

One to four 2K cards (parameter `CARDS`). Each has 32 Intel 1405 512-bit
recirculating registers: 64 bytes in bit-serial form per register. All cards
share the clocks, so one position counter says which word is at the outputs.
An address waits until its low six bits match. The processor stops the clocks
while it does not need the next word. A revolution takes 520 µs.

## Processor

Registers A, B, C, D, E, H, L; flags carry, zero, sign, parity; 13-bit P; a
16-word stack memory. The word the stack pointer selects is scratch space for P
during memory references, which leaves 15 return addresses.

Codes are octal; `s`,`d`: 0–6 = A,B,C,D,E,H,L, 7 = memory at HL; `c`: 0 carry,
1 zero, 2 sign, 3 parity. Times are in words from fetch to next fetch.

| Code | Operation | Words |
|---|---|---|
| 000, 001, 377 | HALT, leaving P after it | 2 |
| 002 / 012 | SLC / SRC, rotate A; carry gets the bit that went round | 2 |
| 0c3 / 0(c+4)3 / 007 | return if false / if true / always | 2, + the distance to the target if taken |
| 0p4 / 2ps | AD AC SU SB ND XR OR CP with immediate / register or memory | 2; memory 65 |
| 0d6 | load immediate | 2 |
| 3ds | load register, 37s store, 3d7 fetch | 2; memory 65 |
| 1c0 / 1(c+4)0 / 104 | jump if false / true / always | 3, + the distance if taken |
| 1c2 / 1(c+4)2 / 106 | call, the same | 3, + the distance if taken |
| 101 | INPUT | 2 |
| 121–177 odd | external commands | 2 |

Parity is set for an odd number of ones. ND, XR, OR clear carry. Undocumented
codes behave as the board's gates make them (lockstep, below).

## External devices

`EX ADR` latches A as the device address and selects status; `EX STATUS` and
`EX DATA` choose what `INPUT` reads. Codes: 121 ADR, 123 STATUS, 125 DATA, 127
WRITE, 131–137 COM1–4, 151 BEEP, 153 CLICK, 155 DECK1, 157 DECK2, 161 RBK, 163
WBK, 167 BSP, 171 SF, 173 SB, 175 REWIND, 177 TSTOP. 165 is wired as a write-EOF
strobe but undocumented and does nothing.

### Screen and keyboard, address 341

Status: bit 0 CRT write ready, 1 keyboard ready, 2 KEYBOARD key down, 3 DISPLAY
key down. DATA is the key code; reading it clears ready. WRITE stores a
character at the cursor. COM1: bit 1 erase to end of line, 2 erase to end of
frame, 3 roll up, 4 cursor on, 5 KEYBOARD light, 6 DISPLAY light. COM2 column,
COM3 line.

The 1024×7 refresh memory recirculates. Seven dots up and seven back make a
column, seven columns a character (13.15 µs), 96 characters a line, 12 lines
and a partial line over the 64 spare cells a frame; then the display waits for
the power line. A write or erase happens when its cell passes, so one character
a frame, 60 a second (PM71 gives the same rate).

### Cassettes, address 360

Status: bit 0 deck ready, 1 end of tape, 2 read ready, 3 write ready, 4
inter-record gap, 6 cassette in place. 3840 bits a second at 7.5 inches a
second; a character is sync 010 and eight bits, least significant first, 349
characters a second. A character counts only between two sync codes. A gap is
all ones. RBK and BSP stop at the gap after a record; SF and SB do not. Reverse
reading returns the bits reversed.

The delays are the one-shots on DP 0032 and 0042 (0.693 RC for a 74121, 0.32 RC
for a 74122), and TAPTIM 1.5 prints the same nominal values:

| Delay | One-shot | Here |
|---|---|---|
| DECK READY false after a deck select, and after motion ends | modulator Z1 | 101 ms |
| ones before the first written character | modulator Z4 | 168.2 ms |
| ones after the last written character | modulator Z3 | 138.6 ms |
| start of motion to read enable | demodulator Z3 | 74.5 ms |
| motion after the gap is seen, or TSTOP | demodulator Z4, Z10 | 138.6 ms |

### Restart

RESTART halts, rewinds deck 1 and copies its first record to memory from 0
without a program, then clears P and runs. With the restart tab punched out, a
halt or power-up does the same.

## Assumption ledger

| # | Class | Assumption | Basis and check |
|---|---|---|---|
| 1 | INFERRED | Flags, registers, stack pointer and memory start at zero; the originals power up at random | Repeatable simulation |
| 2 | INFERRED | An empty memory slot reads zero | Open-collector bus with inverting drivers |
| 3 | CORROBORATED | DECK READY is true on the clear leader. RM and PM71 section 7 say it is false | The gate on DP 0032 has no end-of-tape input; the 1971 system (NET) and TAPTIM 1.5 wait for DECK READY after a rewind before writing. Our first version followed the manual and TAPTIM hung |
| 4 | INFERRED | A rewind stops 0.2 inch inside the leader | The 1971 system writes the boot block directly after a rewind; the lead-in must reach the tape |
| 5 | APPROXIMATED | The tape is at full speed or stopped; start and stop are delays | Delay values from DP 0032 and 0042, CORROBORATED by TAPTIM 1.5's nominal values; a gap written here is 307 ms (PM71 table 7-1 gives 280 ms) |
| 6 | APPROXIMATED | FSK recording is modelled as bits, without carrier, bias, noise or drop-outs | – |
| 7 | UNKNOWN | Contents of the ZA5607/ZA5608 character ROMs. Glyphs are ordinary 5×7 ASCII written for this project | No dump found |
| 8 | INFERRED | A write whose cursor is outside 80×12 stays pending until the cursor returns | Comparators on DP 0011 |
| 9 | INFERRED | Roll-up shifts 80 more cells during the spare pass and blanks them | Counter decoding on DP 0011 |
| 10 | INFERRED | Stack depth 15. PM71 says seven calls | RM says 15, and so does the 16-word memory with one scratch word (netlist lockstep) |
| 11 | APPROXIMATED | The key matrix scan is replaced by a key code from the host; key repeat and RUN debouncing are absent | – |
| 12 | APPROXIMATED | A column's seven dots appear together | Drawing order within 0.9 µs |
| 13 | INFERRED | BEEP lasts 100 ms at 1500 Hz | RC values on DP 0017 |
| 14 | INFERRED | A halt with the restart tab out restarts as soon as the previous restart has ended | DP 0021 sheet 2 |

Corrected while building: PM71's and RM's texts were transcribed by OCR; every
number above was read again on the page image or tested.

## Host interface

Follows [HOST.md](../../HOST.md). Run unit: `clk` cycles, `real_rate`
4,920,000 per second. Port `DATAPOINT_2200_PORT`, default 8220. Commands:
`STATE`, `RUN n`, `STEP n` (instructions), `TRACE n`, `WORD n`, `UNTIL a n`,
`HALTED n`, `KEY code`, `HOLD kbd disp`, `RUNKEY`, `STOPKEY`, `RESTART`,
`POWER`, `TAPE deck protect tab path`, `BLANK deck protect tab`, `EJECT deck`,
`SAVE deck path`, `LOAD address path`, `POKE a v`, `MEM a n`, `STACK`, `FRAME`,
`TEXT`, `CAPTURE n`, `QUIT`. Drain: `beeps`.

Tape images are SIMH-style records (little-endian length, bytes, length). The
host turns one into bit cells with gaps and leaders, and back.

## Acceptance

1. RTL and board netlist agree on every phase for all 256 codes.
2. RTL and the PM71 model agree on every documented instruction, with timing.
3. The device tests pass.
4. Original cassettes boot through RESTART and work: CTOS 3.2, and Datapoint's processor, display, keyboard and
   tape-timing diagnostics.
5. Formal, lint, synthesis and mutation checks pass.
