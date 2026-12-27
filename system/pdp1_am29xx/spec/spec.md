# PDP-1 Am29xx bit-slice reconstruction — specification

Status: implementation in progress. This document is the contract for
`system/pdp1_am29xx/`. It follows the owning issue
[#184](https://github.com/hevangel/ai_engineer/issues/184) and the Am29xx
family tracker [#7](https://github.com/hevangel/ai_engineer/issues/7).

## 1. What this machine is

A functional reconstruction of a **DEC PDP-1** built from five AMD Am2901
four-bit processor slices, one Am2910 microsequencer and qualified glue
logic, with a synthesizable SystemVerilog datapath. It executes the 1961
PDP-1 instruction set from a microcode control store, drives an 18-bit
architectural register file, 4096 to 65,536 words of core memory, the standard
console and the standard I/O devices, and exposes a web front panel with
register, paper-tape, typewriter, display and waveform views.

The physical machine is **not** a copy of a PDP-1. The original 1959–1961
PDP-1 was built from DEC 5000-series discrete modules; the Am2900 family was
introduced in 1975, more than a decade later. This system answers the
owner-requested question "could the PDP-1 architecture be built from Am29xx
bit-slice parts, and would it then run its own software?" It makes no claim
of transistor-level, electrical or package-level fidelity to either machine.

## 2. Sourced machine profile

Selected profile: **PDP-1 as documented by the 1961 handbook and the
September 1961 instruction list, with the standard one-channel sequence
break system, standard paper-tape reader and punch, standard typewriter and
the Type 30 point-plot display.**

| Item | Selected value | Source |
| --- | --- | --- |
| Word length | 18 bits, one's complement, bit 0 (MSB) is sign | F-15B §II "Number System" |
| Memory | 4096 18-bit core words, 5 µs cycle; optionally up to 16 banks (64K) behind the Type 15 memory extension control | F-15B §II "Operating Speeds"; SIMH `pdp1_cpu.c` (`extm`, `EPCMASK`) |
| Memory extension | PC<0:3> (numeric 15:12) is the bank of every direct address and counts within its bank; EEM/LEM (IOT 74, bit 6) set/clear extend mode, in which an indirect word is a 16-bit address in one level (otherwise indirection is multi-level within the bank); JSP, JDA, CAL, LAP and the break save OV'EXT'PC (OV bit 0, extend bit 1, 16-bit PC); CAL uses 100/101 of the current bank; a break clears extend mode, `JMP I` 4l+1 (in bank 0, one-level indirect) restores OV, extend mode and the 16-bit PC; memory beyond the fitted banks reads 0 and ignores writes | SIMH `pdp1_cpu.c` |
| Opcode | bits 0–4, indirect bit 5, address 6–17 | F-15B §II "Instruction Format" |
| Instruction times | 5 µs augmented; 10 µs two-cycle memory reference; +5 µs per indirect step | F-15B §II "Operating Speeds" |
| Instruction set | 27 legal opcodes of Table "Instruction List" | F-16 (Sept 1961) |
| Arithmetic | one's complement with end-around carry; overflow flip-flop | F-15B "Add"/"Subtract" |
| Extended arithmetic | `mus` (multiply step), `dis` (divide step) | F-15B pp. 12 |
| Console | extension and address (16), test word (18), sense switches (6), EXTEND, program flags (6); START (up or down), STOP, CONTINUE, EXAMINE, DEPOSIT, READ IN; single instruction | F-15B "Operating Push Buttons"; F-15D "Console Lever Switches", "Console Toggle Switches" |
| Sequence break | one or 16 channels (SIMH `pdp1_cpu.c`): block B = 4*level (B = 0 for one channel); AC→M[B], OV'PC→M[B+1], IO→M[B+2], PC←B+3, OV←0; JMP I B+1 dismisses and restores OV; IOT 050-053 DSC/ASC/ISB/CAC (16-ch), 054/055/056 off/on/clear | F-15B §III; SIMH `pdp1_cpu.c` sbs path |
| I/O devices | reader 01/02/030, typewriter 03/04, punch 05/06, display 07, status 033, ESM 055 / LSM 054 | F-16 "In-Out Transfer Group" |
| Display | Type 30 point plot: X from AC[17:8], Y from IO[17:8], intensity from IOT pulse bits | F-16 `dpy 730007`; SIMH `pdp1_dpy.c` |

Deliberately **not** in this profile: PDP-1D extensions (`lch`, `dch`,
`tad`, field relocation, ring/restrict mode), the hardware multiply-divide
option (SIMH `MDV`), the Type 30 display-list processor revision and card
equipment. The options that are built (16-channel sequence break, memory
extension, DECtape, line printer, drums, clock, light pen, control boxes) are
listed in the README. Opcodes 00, 05, 06, 17 and 36 are illegal in
this profile and halt the machine with an illegal-instruction indication.

### Primary references

- DEC, *F-15B PDP-1 Handbook* (1961), scans:
  <https://bitsavers.org/pdf/dec/pdp1/F15B_PDP1_Handbook_1961.pdf>.
- DEC, *F-15D PDP-1 Handbook* (October 1963): console keys, extension
  switches, READ IN, <https://bitsavers.org/pdf/dec/pdp1/F15D_PDP1_Handbook_Oct63.pdf>.
- DEC, *F-17 PDP-1 Maintenance Manual* (1962): section 9-6 names the
  typewriter, <https://bitsavers.org/pdf/dec/pdp1/F17_PDP1Maint_1962.pdf>.
- DEC, *F-16 PDP-1 Instruction List* (September 1961),
  <https://bitsavers.org/pdf/dec/pdp1/F-16_PDP-1_Instruction_List_196109.pdf>.
- DEC, *F-25 PDP-1 Input-Output Manual* (device codes and I/O timing),
  <https://bitsavers.org/pdf/dec/pdp1/F25_PDP1_IO.pdf>.
- SIMH PDP-1 simulator source (`PDP1/pdp1_cpu.c`, `pdp1_dpy.c`), pinned by
  commit in `spec/reference/simh_commit.txt`; used as the **independent
  external oracle** for instruction-level state and I/O encodings.
- Spacewar! 4.1 source and RIM image, `sw41f.mac` / `sw41f.rim`,
  <https://bitsavers.org/bits/DEC/pdp1/from_peter_samson/>, modified for the
  CHM restoration (header: "spacewar 4.1 mod for CHM, 2005-06-01 … 2005-11-28";
  original revision "spacewar 4.1 2/20/63 dfw ; pt1").
- Computer History Museum PDP-1 restoration exhibition,
  <https://www.computerhistory.org/pdp-1/introduction>: PDP-1 launch in 1959,
  DEC's first computer, about 50 built, Spacewar! created on it.

The first PDP-1 deliveries are usually dated December 1959; the CHM
exhibition states the 1959 launch but not a month, so this document does not
assert a month.

## 3. Physical implementation

### 3.1 Slice chain and the 18-bit architectural boundary

Five Am2901 slices provide a 20-bit ALU chain.

```
 slice 4        slice 3        slice 2        slice 1        slice 0
 [19:16]        [15:12]        [11:8]         [7:4]          [3:0]
  ^ RAM3 in                                                   RAM0 out
```

- Architectural word: bits **[17:0]**. Bits **[19:18]** are *guard bits*.
- Every write to an architectural register forces the guard bits to zero.
  The guard bits exist only so that a carry out of bit 17 is visible as
  bit 18 of the ALU result.
- `cn_i` of slice 0 is a glue-selected constant (0 or 1) or the
  *end-around-carry* input for two's-complement-corrected operations.

### 3.2 One's complement arithmetic

The PDP-1 adds with end-around carry (EAC): `A + B + carry_out(bit 17)`.
The slices expose only slice-group carries, not bit 17's carry. With both
operand guard bits zero, the 20-bit sum's bit 18 *is* the carry out of bit
17, so the microcode implements:

1. `F ← A + B` with `cn = 0`, guard bits zero.
2. If `F[18] = 1`, `F ← F + 1` in a fix-up micro-op that itself loops if a
   new carry appears (at most two iterations: only `0777777 + 1` re-carries).

Subtraction is `A + ~B` with the same rule, so that the EAC term is exact
for one's complement. The explicit deviation from a hypothetical 18-bit
EAC adder is: one extra micro-op per addition that carries, and a
documented fix-up loop. Microcode performs this in `ADD_EAC` / `SUB_EAC`
subroutines, and the datapath never relies on the slice's `cn4` output.

**Overflow** is computed in glue, from the A-operand (`Y[17]`), the
effective D-operand (`D[17] ^ d_inv`) and the result: `ov ← (Y17 ^ F17) &
(D17eff ^ Y17)` for arithmetic destinations. It is *not* taken from the
slice `OVR` pin, because that pin observes bit 19, which is always zero in
this boundary.

**Zero** for `sza` is the architectural register comparison
`AC[17:0] == 0`, registered whenever AC is written; the slice open-collector
`ZERO` pins are wired together as an independent ALU-level check and are
asserted equal to the same condition in formal properties.

### 3.3 Registers

| Register | Bits | Location | Notes |
| --- | --- | --- | --- |
| AC | 18 | slice RAM word 0 | architectural accumulator |
| IO | 18 | slice RAM word 1 | in-out register |
| TMP0, TMP1 | 18 | slice RAM words 2, 3 | microcode scratch |
| ZERO | 18 | slice RAM word 4 | constant; written once by the reset microcode (the slice RAM powers up undefined) |
| PC | 16 | glue | incrementer (low 12 bits, within the bank), load |
| MA | 16 | glue | memory address, bank in the top 4 bits |
| IR | 18 | glue | instruction register (fetched word) |
| MB | 18 | glue | memory buffer / operand |
| OV, PF1–6, HALT, SBS, IOS | 1/6 | glue | status flip-flops |
| TW | 18 | console input | test-word switches |
| SS | 6 | console input | sense switches |
| EXT_A, EXT_B | 1 | glue | shift edge capture |

### 3.4 Shift and rotate network

The Am2901 shift destinations are not used for the architectural shift,
because the 18-bit field is offset by two guard bits in one direction and by
none in the other; a 20-bit shift would misplace the fill bit by two
positions. The machine therefore uses an external 18-bit shift network, as
the original PDP-1 used discrete shift gates, while arithmetic still flows
through the slices:

- The A port presents the source register on `Y` with destination field
  code 2 ("F into B, Y ← A").
- Glue shifts `Y` one place left or right with a selected fill (zero, sign,
  or the captured edge bit) and drives it onto the slice D bus.
- The same microcycle writes `B ← F = D`, so one shift step is one
  microcycle for a single register.
- Combined AC/IO operations pipeline the two registers: the AC phase
  captures AC's shifted-out edge, the IO phase consumes it and captures
  IO's edge for the next iteration. Count `N = popcount(IR[8:0])` is
  computed in glue; a microcode loop with a 4-bit counter repeats `N`
  times. Invalid shift subcodes (0, 4, 8 and 12; octal 00, 04, 10, 14) halt as
  illegal when the count is not zero.

### 3.5 Microsequencer and control store

- Microsequencer: the repository's verified `amd_am2910` (12-bit addresses,
  five-entry stack).
- Control store: 4096 × 88-bit words, generated from
  `src/microcode/pdp1_uc.uc` by `scripts/ucasm.py`; the generated
  `src/microcode/pdp1_uc.sv` is committed and the assembler is reproducible.
- Address map:

| Range | Use |
| --- | --- |
| `0x000–0x02F` | reset, fetch, indirect loop, PC/skip helpers |
| `0x030–0x0FF` | subroutines: EAC add/sub, memory read/write, shifts, I/O |
| `0x100–0x1FF` | 32 opcode slots, 8 microinstructions each (`0x100 + 8*op`) |
| `0x200–0x2FF` | I/O device handlers (dispatch through `IOTDISP`) |
| `0x300–0x3FF` | dispatch/condition tables and reserved |

- Dispatch: after fetch, a 32-entry dispatch ROM maps the 5-bit opcode to
  the slot base; the microcode executes Am2910 `JMAP` with that address on
  `D`. I/O devices are dispatched the same way from the 6-bit device field
  through a second ROM.
- Reset: `JZ` clears the stack and jumps to microaddress 0; the machine
  starts at `PC ← 0`; the START key starts at the address switches instead.
- Console keys: a halted machine loops in `HALT_WAIT` and takes a pressed key
  from there (`KEYS` in the microcode). START loads PC from the extension and
  address switches, clears overflow, loads the extend flip-flop from the
  EXTEND switch and enters (pushed up) or leaves (pushed down) the sequence
  break mode. EXAMINE puts the addressed word in AC and MB. DEPOSIT writes
  the test word. READ IN is described in §5. STOP halts at the next
  instruction boundary (A17). The keys do nothing while the machine runs; the
  host presses STOP first.
- Wait states: memory and I/O handshakes are explicit. Each memory access
  is two microinstructions (address setup, then data use). `iot` with the
  wait bit set stalls the sequencer in a `WAIT_IO` microinstruction until
  the device asserts completion.
- Sequencing primitives used: `JMAP` (dispatch), `CJP` (conditional jump),
  `CJS`/`CRTN` (microcode subroutines), `LDCT`/`RFCT` (shift loops),
  `CONT`. `LOOP` is not used because its return address must already be on
  the stack; the shift loops decrement a glue counter with `RFCT`.

### 3.6 Timing model

Wall-clock microcycles are a reconstruction, not the original machine's
internal clocking. The panel and the trace expose **two** numbers:

- `microcycles`: microinstructions executed (implementation detail).
- `core_cycles` and `machine_us`: the documented visible timing:
  fetch = 1 core cycle; each memory access = 1; each indirect step = 1;
  augmented instructions = 1; 5 µs per core cycle.

This separates the visible memory/instruction timing from the internal
microcycle count, as the issue requires. No claim is made that the original
machine's internal state sequence is reproduced.

## 4. Instruction contract used by the microcode

Bit numbering in this table is the hardware's numeric one (`IR[11:0]` is
the address field, `IR[12]` the indirect bit, `IR[17:13]` the opcode).
DEC documentation numbers bit 0 as the most significant bit, so DEC bit
`i` is hardware bit `17 - i`.

| Opcode (octal) | Mnemonic | Action |
| --- | --- | --- |
| 01 | and | AC ← AC & M[Y] |
| 02 | ior | AC ← AC \| M[Y] |
| 03 | xor | AC ← AC ^ M[Y] |
| 04 | xct | execute M[Y] |
| 07 (I=0) | cal | M[0100] ← AC; AC ← PC; PC ← 0101 |
| 07 (I=1) | jda | M[Y] ← AC; AC ← PC; PC ← Y+1 |
| 10 | lac | AC ← M[Y] |
| 11 | lio | IO ← M[Y] |
| 12 | dac | M[Y] ← AC |
| 13 | dap | M[Y][11:0] ← AC[11:0] |
| 14 | dip | M[Y][17:12] ← AC[17:12] |
| 15 | dio | M[Y] ← IO |
| 16 | dzm | M[Y] ← 0 |
| 20 | add | AC ← AC + M[Y] (EAC) |
| 21 | sub | AC ← AC − M[Y] (EAC) |
| 22 | idx | AC ← M[Y] ← M[Y] + 1 |
| 23 | isp | AC ← M[Y] ← M[Y] + 1; skip if the result's sign is clear (AC[17]=0, so +0 skips) |
| 24 | sad | skip if AC ≠ M[Y] |
| 25 | sas | skip if AC = M[Y] |
| 26 | mus | if IO[0]: AC ← AC + M[Y]; {AC,IO} ← {AC,IO} >> 1, AC[17] ← 0 |
| 27 | dis | {AC,IO} ← rotate left 1; IO[0] ← ~AC[17]; if IO[0]: AC ← AC − M[Y] else AC ← AC + M[Y] + 1 |
| 30 | jmp | PC ← Y |
| 31 | jsp | AC ← PC; PC ← Y |
| 32 | skp | skip group, address field selects conditions, IR[12] inverts |
| 33 | shift/rotate | subcode IR[12:9]; count = popcount(IR[8:0]) |
| 34 | law | AC ← IR[11:0] (IR[12]=0) or AC ← ~IR[11:0] (IR[12]=1) |
| 35 | iot | device = IR[5:0], pulse = IR[10:6], C = IR[11], W = IR[12] |
| 36 | opr | operate group, address field selects |

Skip-group bits (address field):

| Field bit | Condition |
| --- | --- |
| 0o0001–0o0007 | program flag 1–7 (7 = all) is zero |
| 0o0010–0o0070 | sense switch 1–6 (7 = all six) is zero |
| 0o0100 | AC = +0 |
| 0o0200 | AC ≥ 0 |
| 0o0400 | AC < 0 |
| 0o1000 | OV = 0, then clear OV |
| 0o2000 | IO ≥ 0 |

Operate-group bits: 0o0200 CLA, 0o0400 HLT, 0o1000 CMA, 0o2000 LAT,
0o4000 CLI, 0o0001–0o0007 CLF n (7 = all), 0o0011–0o0017 STF n
(7 = all). Combinations perform the union; HLT stops after the
microinstruction retires.

Shift subcodes (`IR[12:9]`): 1 RAL, 2 RIL, 3 RCL, 5 SAL, 6 SIL, 7 SCL,
9 RAR, 10 RIR, 11 RCR, 13 SAR, 14 SIR, 15 SCR.

## 5. I/O and peripherals

| Device (octal) | Function | Implementation |
| --- | --- | --- |
| 01, 02, 030 | paper-tape reader: `rpa` one 8-channel frame, `rpb` one word from three frames with channel 8 (others skipped), `rrb` reads the buffer | host tape of 8-bit frames. With a completion pulse (`rpa i`, `rpb i`) the processor waits and gets the word in IO; without one the reader runs on, then sets its flag (check-status bit 1) and requests a break, and `rrb` takes the word and clears the flag (SIMH `ptr`/`ptr_svc`) |
| 03 | typewriter output (IBM Model B with a Soroban encoder and decoder) | six-bit FIO-DEC codes to the host typewriter, which holds case (074/072) and ribbon (034/035) and acts on carriage return, tab and backspace (`host/fiodec.py`) |
| 04 | typewriter keyboard input | the host offers one six-bit code at a time (the bench types ASCII with SIMH's FIO-DEC table and case shifts); each code goes to the keyboard buffer, sets the keyboard flag (status bit 3) and program flag 1 and requests a break (SIMH `tti_svc`); `tyi` returns the buffer and clears the flag; `tyi` with wait waits for the flag (SIMH stops instead) |
| 05, 06 | paper-tape punch | `ppa` punches IO bits 10-17 as a frame; `ppb` punches IO bits 0-5 with channel 8 (a binary frame); host punch file (`--ptp`) |
| 07 | Type 30 display point plot | X = AC[17:8], Y = IO[17:8], intensity = pulse bits |
| 032 | clock: 1 ms counter 0-59999 (host tick), returned in IO | SIMH `pdp1_clk.c` |
| 01 (pulse 03-07) | Type 550 DECtape: MSE, MLC, MRD, MWR, MRS; one TU55 as unit 1; time base = instructions | SIMH `pdp1_dt.c` |
| 045 | Type 64 line printer: pulse 1x fill, 2x space, 0 print | SIMH `pdp1_lp.c` |
| 061-064 | Type 24 serial drum: DRD/DWR, DBL/DCN, DTD skip, DSE/DSP skip | SIMH `pdp1_drm.c` |
| 061-063 (`drp_sel_i`) | Type 23 parallel drum in place of the Type 24: DIA/DBA, DWC/DRA, DCL; 32 fields of 4096 words, read and write fields together, break on address; position from the instruction time base (A12) | SIMH `pdp1_drm.c` (`drp`) |
| 033 | check status | SIMH's `iosta` positions: reader flag (bit 1), typewriter out done (bit 2, always set), keyboard (bit 3), serial drum done (bit 5), sequence break on (bit 6), parallel drum busy (bit 17) |
| 054 / 055 | leave / enter sequence break mode | SBS enable flip-flop |
| 011 | control word (Spacewar!) | the players' control boxes into IO, as SIMH `spacewar_switches`. Custom hardware, not a DEC device: see below |
| 007 (pen) | light pen | a plot within 16 units of the pen sets program flag 3 |

Sequence break: when enabled and a device raises a break request, the
machine finishes the current instruction and executes the documented
break sequence: `M[B] ← AC`, `M[B+1] ← OV'EXT'PC`, `M[B+2] ← IO`, `PC ← B+3` (bank 0), extend mode off. Drum transfer end, line-printer
print/space end, the clock's 32 ms tick, typewriter output, punch, keyboard input and a reader word taken without a completion pulse request a
break (level 0 on the 16-channel system, only when that level is active).
The 16-channel option is selected with the `sbs16_i` strap.

Read-in mode (F-15D "Read-In Mode"): the READ IN key starts the reader in the
binary mode. Words 1, 3, 5, ... from the tape are instructions: `dio Y`
stores the next word at Y, `jmp Y` ends the read-in and starts the program at
Y. Y is in the memory module of the extension switches. Any other instruction
stops the machine with the illegal-instruction indication (A16). The
microcode does this with the reader of IOT 02; the words pass through IO.
Every historic `.rim` tape loads this way without a program in memory.

Typewriter: the profile's on-line typewriter is the one F-17 section 9-6
names: "The PDP-1 typewriter is an IBM Model B equipped with a Soroban
electromechanical encoder and decoder." It uses the six-bit Concise Code only
(F-17 section 5); six solenoids decode a character, and the typewriter
control decodes the ribbon colours. F-25 gives 9.5 characters per second, a
completion pulse about 105 ms after `tyo`; this timing is not modelled (A11).
The Friden Flexowriter (FIO-DEC code, with a parity bit) is the off-line tape
preparation machine and is not part of this system.

Spacewar! control boxes (IOT 011): **custom hardware, not a DEC product.** The
MIT players wired their own boxes to the PDP-1 (J. M. Graetz, "The Origin of
Spacewar", *Creative Computing*, August 1981); F-15B and F-15D list no device
011. The program is the interface definition. The comment in `sw41f.mac` reads:
"high order 4 bits, rotate ccw, rotate cw, (both mean hyperspace) fire
rocket, and fire torpedo. Low order 4 bits, same for other ship", and the
normal control routine is marked "normally iot 11 control". The numeric bits
are therefore:

| Action | Ship on the low bits | Other ship |
| --- | --- | --- |
| rotate counterclockwise | 000010 | 400000 |
| rotate clockwise | 000004 | 200000 |
| fire rocket (thrust) | 000002 | 100000 |
| fire torpedo | 000001 | 040000 |

Both rotate bits together mean hyperspace. Started at 5 instead of 4, the
program reads the same layout from the test word switches, so it plays on a
PDP-1 without the boxes. The box's electrical design is not modelled.

## 6. Verification contract

1. **External oracle**: SIMH `pdp1` (pinned commit) runs the same memory
   image and emits per-instruction history (PC, IR, AC, IO, OV). The RTL
   testbench emits the same fields at instruction retirement. The comparison
   is exact and is run over directed instruction tests plus authentic
   programs; this is an independent implementation, not a transcription of
   this RTL.
2. **Directed arithmetic**: one's complement edges — positive zero,
   negative zero (`777777`), EAC chains (`777777 + 1`), overflow pairs,
   `sub` with borrow, `idx`/`isp` wrap at `777777`.
3. **Shift/rotate**: all 12 subcodes, counts 0–9, direction, arithmetic
   fill, combined AC/IO linkage; each expected value derived from the
   handbook rule and cross-checked against SIMH.
4. **Authentic software**: Spacewar! 4.1 (`sw41f.rim`) and at least one DEC
   diagnostic or historical program run on the RTL; exact PC/state checked
   for the first N instructions against SIMH, then the program's own
   behavior (display list, typewriter output) is checked.
5. **Formal** (`scripts/run_formal.py`, properties in `formal/`): one
   arbitrary instruction with arbitrary AC, IO, operand and address, run from
   reset on the real microcode, Am2910 and Am2901 slices, must give the
   specified AC, IO, OV, PC, program flags and memory write. `xct`, `iot`,
   extend mode, sequence breaks and more than one indirect step are outside
   the proof. Cover and mutant jobs show it is not vacuous.
6. **Synthesis**: Yosys elaboration and cell count for the full machine,
   excluding the memory array, with latch-free check.
7. **Lint**: `verilator --lint-only -Wall` clean.

## 7. Assumption ledger

Every item below is behavior the primary documentation does not explicitly
settle; each has an `ASSUMPTION:` comment in the RTL where it is applied,
and is validated by the oracle comparison where observable.

| # | Assumption | Why it is needed | Validation |
| --- | --- | --- | --- |
| A1 | The 18-bit field occupies bits [17:0] of the 20-bit chain and guard bits are always written zero. | Five 4-bit slices give 20 bits; the PDP-1 has 18. | Instruction results checked by `run_formal.py`; SIMH agreement. |
| A2 | EAC is applied by a conditional `+1` micro-op, looping at most twice. | Slice carry pins do not expose bit 17's carry. | Directed vectors `777777+1`, `777777+777777`, `-0 + -0`; SIMH agreement. |
| A3 | Overflow is derived from operand/result signs, not the slice OVR pin. | OVR observes bit 19 (always zero). | `run_formal.py` (`prove_add`, `prove_sub`, `prove_index`); SIMH agreement on overflow cases. |
| A4 | Shift/rotate uses an external 18-bit network rather than the slice shift pins. | Two guard bits would displace the fill bit. | All 12 subcodes × counts 0–9 vs. handbook rule and SIMH. |
| A5 | `isp` skips when the incremented word's sign is clear, so a result of +0 skips. | The handbook says "positive"; SIMH tests the sign bit. | `tests/index.pdp1` and fuzz against SIMH; `run_formal.py` (`prove_index`). |
| A6 | `mus`/`dis` are the 1961 multiply/divide *step* instructions, not the later hardware multiply-divide option. | SIMH implements both and uses the step form unless `MDV` is set. | Fuzz against SIMH without `MDV`; `run_formal.py` (`prove_mus`, `prove_dis`). |
| A7 | Display `dpy` is the point-plot IOT of the 1961 list, with X/Y from the high 10 bits of AC/IO. | The display-list revision and the point-plot revision differ; the authentic Spacewar! CHM build is written for the point-plot interface. | Display word stream vs. the program's expectations; panel rendering. |
| A8 | Sequence break occurs between instructions only, and the machine completes the current instruction first. | Documentation describes the trap sequence, not exact arbitration. | Directed SBS test, `M[0]`/`M[1]`/`PC` check. |
| A9 | Unused opcodes (00, 05, 06, 17, 36) and shifts with an undefined subcode (00, 04, 10, 14) and a nonzero count halt with an illegal-instruction indication, whether fetched or reached through `xct`. | The 1961 list marks them unused. | `test_illegal.py`: 28 cases; `run_formal.py`. SIMH also halts on opcode 00; the others stop there only with STOP_INST set. |
| A10 | Memory is modeled with one-microcycle read latency and unlimited endurance. | Core memory's destructive read and 5 µs cycle are not reproduced electrically. | Documented limit; visible timing is modeled in `core_cycles`. |
| A11 | The typewriter, reader and punch are functional models with no mechanical timing: the punch-done status bit is set by the punch IOT itself, the typewriter-out bit is always set, and the reader takes one frame every other clock once started. | The originals are electromechanical. | Documented limit; `test_cks.py` reads the bits after completion waits, where SIMH agrees. |
| A14 | The light-pen status bit (CKS bit 0) shows whether the pen saw the last point plotted: each display IOT sets or clears it. | SIMH sets and clears a status bit the same way on each plot, but its code uses the typewriter-in bit (an apparent slip); the handbook names bit 0 the light pen. | `test_pen.py`: bit set only after the plot under the pen. |
| A15 | The memory size is a strap (`mem_banks_i`, host `--mem K`, 4K to 64K in 4K steps, default 4K, the 1961 machine) fixed for a run, and the extend-mode logic of the Type 15 control is always present, as in SIMH (which has extend mode at every memory size). An address beyond the fitted memory reads 0 and ignores writes, for the processor and for both drums. | The extension was an option; SIMH is the oracle and models it this way. | `test_ext.py`: an 8K machine against SIMH `set cpu 8K`, instruction by instruction and in all of memory; a break in bank 1 in extend mode. |
| A12 | The Type 23 drum is always attached (error flag clear) and its transfer is one step between instructions, the processor waiting in the microcode's DRPW word while the words move, as SIMH moves them at one event. Its rotational position is SIMH's: instruction count / 2 modulo 512. | SIMH is the oracle; the real drum moved a word every 8.5 µs while the processor ran. | `test_drp.py`: memory, drum image, DRA positions and the break PC identical to SIMH. |
| A16 | In the read-in mode `dac Y` is taken as `dio Y`, and any instruction other than `dio`, `dac` and `jmp` stops the machine with the illegal-instruction indication. | The handbook says the words "must be either" `dio` or `jmp`, not what others do. SIMH accepts `dac` (some Macro tapes have it) and stops on the rest. | `test_console.py` |
| A17 | STOP halts between instructions, not between the two memory cycles of an instruction, and frees an instruction that waits for a device. It also ends a read-in. | The handbook halts "at the completion of the current memory cycle"; this machine's unit is the instruction. | `test_console.py` |
| A18 | The data words of a read-in pass through IO, which holds the last one afterwards. | The instruction is `dio`, deposit in-out; the handbook does not describe the registers. SIMH's `boot ptr` leaves IO alone. | Documented limit. |

## 8. Fidelity limits (stated, not implied)

- Not transistor-level: the Am2901/Am2910 models are the repository's
  digital contracts, not bipolar electrical models.
- Not cycle-exact against a real PDP-1: microcycles are a reconstruction;
  only the documented instruction times (5/10 µs + indirect) are modeled.
- No PDP-1D modes, no hardware multiply-divide option, no display-list
  processor revision, no analog CRT persistence.
- The Am2901's internal RAM is 16 words; the architectural registers are
  mapped into four of them plus glue registers, which is a design choice,
  not a claim about how DEC or AMD would have wired such a machine.
- FPGA acceptance is a separate issue.

## 9. Acceptance mapping (issue #184)

| Issue requirement | This system |
| --- | --- |
| Pin original DEC references, machine/options profile, assumption ledger | §2, §7 |
| Review five-slice wiring, 18-bit masks, EAC, signed zeros, overflow, shift linkage | §3.1–3.4, §7 A1–A4, formal + directed tests |
| Am2910 control-store format, map, dispatch, reset, wait states, I/O sequencing | §3.5 |
| Sliced/sequencer RTL plus memory/peripheral adapters, not a behavioral CPU | §3, `src/` |
| Independent external oracle and authentic diagnostics; exact PC/state incl. ±0 | §6.1–6.3 |
| Authentic loader/diagnostic and Spacewar! on the RTL backend with provenance | §6.4, README |
| Web front panel: registers, tape load, console/typewriter, display, waveforms | README "Web interface and waveform" |
| Formal, simulation, synthesis and real-software evidence plus limits | `report/final_report.md` |
