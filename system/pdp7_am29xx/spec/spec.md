# PDP-7 Am29xx — specification

## 1. Profile

* PDP-7 with the Type 177 extended arithmetic element and Type 148 memory
  extension: 32K words of 18 bits, extend mode. The base 8K machine is a
  subset (programs that never execute EEM never leave field 0 addressing).
* Behavioural reference: SIMH 4 `PDP18B` built with `-DPDP7` (the
  `pdp18b_cpu.c` instruction loop, `pdp18b_stddev.c` devices). Where SIMH and
  DEC documentation could differ, SIMH is the contract because it is the
  oracle the tests run against. The exceptions are in the assumption ledger.

### Primary references

DEC's manuals, scanned at bitsavers (<https://bitsavers.org/pdf/dec/pdp7/>):

| Manual | Covers |
| --- | --- |
| F-75, *PDP-7 Users Handbook* (June 1965), [`F-75_PDP-7userHbk_Jun65.pdf`](https://bitsavers.org/pdf/dec/pdp7/F-75_PDP-7userHbk_Jun65.pdf) | section 3 instructions; 4 auto-indexing and program interrupt; 5 Type 177 EAE; 6 Type 148 memory extension; 7 Type 649 teletype, Type 444B reader, Type 75D punch; 8 Type 647 printer; 9 Type 550 DECtape and Type 24 drum; 10 Type 340 display; 14 operator console and RIM loader; Figure 16, the IORS status word (A7) |
| F-77A, *PDP-7 Maintenance Manual* (1966), [`F-77A_pdp7maint_1966.pdf`](https://bitsavers.org/pdf/dec/pdp7/F-77A_pdp7maint_1966.pdf) | the original machine's logic and console; background, since this machine does not copy its circuits |
| F-78A, *PDP-7 Interface and Installation Manual* (March 1966), [`PDP-7_InterfMan.pdf`](https://bitsavers.org/pdf/dec/pdp7/PDP-7_InterfMan.pdf) | the I/O bus: device select, IOT pulses, skip and status lines |
| DIGITAL-7-13-I, *Read-In-Mode Loader* (July 1965), [`DIGITAL-7-13-I_RIM_Loader_Jul65.pdf`](https://bitsavers.org/pdf/dec/pdp7/DIGITAL-7-13-I_RIM_Loader_Jul65.pdf) | the loader in `tests/rim_loader.img` and the RIM tape format |
| DIGITAL-7-54-M, *MAINDEC 701 Instruction Test* (March 1966), and DIGITAL-4-15A-M, *CONTEST II* | the diagnostics of `scripts/run_maindec.sh` |

Handbook features that are not built:

* I/O trap mode (F-75 section 4, `ITON` 700062). SIMH has it; here 700062
  does not turn on the trap.
* The READ-IN key (F-75 section 14), which loads a tape without a loader. The
  RIM loader is toggled in instead, the handbook's other method.
* The DEPOSIT NEXT and EXAMINE NEXT keys; the panel's DEPOSIT and EXAMINE step
  the address switches instead.

## 2. Architecture

* Word: `[17:0]`, bit 17 = DEC bit 0 (sign). Instruction: `IR[17:14]` opcode,
  `IR[13]` indirect, `IR[12:0]` address within the current 8K field.
* Effective address (SIMH `Ia`): direct = field of the instruction's address
  + `IR[12:0]`; indirect is one level; a pointer in 10-17 of a field is
  incremented and written back first; in extend mode the pointer supplies 15
  bits, otherwise 13 bits within the pointer's field. `JMP I` with EMIR
  pending leaves extend mode if the pointer's bit 16 (numeric) is 0.
* ADD is one's complement with end-around carry; overflow
  (`((~AC^M)&(AC^r))` bit 17) sets the link. TAD is two's complement; the
  carry complements the link. AND is `AC & M` (link kept). LAW loads the
  instruction word.
* JMS/CAL/interrupt save `L<<17 | EM<<16 | PC` (SIMH `Jms_word`). CAL goes
  through 20 of the current field (20 absolute in extend mode).
* XCT: the executed word's field comes from the XCT target address, and the
  ION delay counts each executed word (SIMH `xct_instr`).
* OPR: the skip (SMA 0100, SZA 0200, SNL 0400, inverted by 01000) is tested
  first; then CLA 010000 / CLL 04000, then CMA 01 / CML 02, then OAS 04, then
  RAL 010 / RAR 020 (twice with 02000, both set: no rotate), the skip, HLT 040.
* IOT: device `IR[11:6]`, pulses `IR & 067` act independently in the order
  001, 002, 004; `IR` bit 010 clears AC first. The device returns AC with its
  data ORed in and a skip request.
* EAE: prefix bits 020000 (L <- AC sign), 010000 (MQ <- 0), 04000 (take the
  sign), 02000 (MQ |= AC, else complement a negative AC), 01000 (AC <- 0);
  then command `IR[8:6]` with step count `IR[5:0]`, exactly as SIMH.

## 3. Implementation

* Datapath: five Am2901 (20 bits; bits 19:18 are guard bits that carry the
  carry/borrow for the link). Registers: AC = 0, MQ = 1, TMP0 = 2, ZERO = 4.
* Shift network: external one-place shifter fed from the slices' A-port Y
  output (destination code 2), filled from the link, AC bit 0, MQ bit 17, the
  EAE link-initial flip-flop or the complement of the divide quotient bit.
* Y register: the slice Y outputs are captured at mid-cycle. Glue that acts
  at the rising edge (link, EA, memory write data, the sequencer's Y
  conditions) uses this copy, because the slice RAM write of the low phase
  reopens through the transparent A latch at the next rising edge.
* Sequencer: Am2910; 16 opcode slots at 0x100 + 8*IR[17:14], 8 EAE command
  slots at 0x180 + 8*IR[8:6], power-up vector 0x0F8 (JZ).
* Type 24 drum (devices 60-62, SIMH `pdp18b_drm.c`): 256 tracks of two
  256-word sectors. DRLR/DRLW (60, pulse 06/46) load the memory address
  from AC; DRSS (61 pulse 04) loads the sector from AC<8:0> and starts;
  DRCS (62 pulse 04) restarts the same sector; DRCF (61 pulse 02) and DRCS
  clear done. The position is (instructions / 10) mod 512 and a start falls
  due ((sector & 1) x 256 - position, plus 512 when not positive) x 10
  instructions later; a start while one is pending does not move it. When
  due, the 256 words move at the boundary with the CPU held, then done
  (IORS 000001, an interrupt) is set and the sector advances. Words for
  memory addresses above 77777 are dropped on a read and written as 0.
* Type 647 printer (devices 65, 66, SIMH `pdp18b_lp.c`): LPCB (65 pulse
  02, subcode 00) clears the line buffer and sets done 1000 instructions
  later; LPB3/LPB2/LPB1 (65 pulse 04, subcodes 40/20/60) put three, two or
  one 6-bit characters from AC, high first, into the 120-character buffer
  and set done; LPPB/LPLS/LPPS (66 pulse 04, subcodes 00/20/40) print,
  space (code AC<2:0>) or both, done 100 instructions later. Print, space
  and the initialisation share one timer: a start while it runs does not
  move it, and an LPCB in that time turns the pending print into the
  initialisation. Done is IORS 000004 and an interrupt; the error status
  (IORS 000002, LPSE) is 1 when no printer is fitted, and then the
  devices do nothing (A9). The line buffer is
  in the printer, outside the RTL: loads, clears and print commands go to
  the host as strobes.
* Type 550 DECtape (devices 75, 76, SIMH `pdp18b_dt.c`): 75 pulse 01
  MMDF (41: MMEF), 02 MMRD, 04 MMWR; 76 pulse 01 MMBF, 02 MMRS, 44 MMSE,
  04 MMLC; pulses combine in SIMH's order. The tape engine (motion, position,
  search/read/write, headers, checksum) is the PDP-1 system's `pdp1_dt.sv`,
  which follows the same SIMH model, extended to eight drives (unit field
  1-7 is drive 1-7, 8 is drive 0, 0 and 9-15 select no drive); each drive
  keeps its own motion state, position and pending event. MMSE to another
  drive deselects the old one: at speed it continues to the end of the tape
  in its direction and runs off the reel (SIMH `DTS_OFR`), and while
  accelerating it does so once at speed. A drive past either end of the tape
  is detached; if selected, it sets a select error. MMLC gives a select error
  for no drive, write mark, write or write-all on a write-locked drive, and a
  drive with no tape. Interrupt: data flag, block end or
  error; IORS 000200: data flag or error. CAF decelerates every accelerating
  or moving drive (one drive per cycle, the processor held meanwhile) and
  clears status A and B. Every device result is ORed into AC, as SIMH's
  `LAC = LAC | iot_data`.
* Type 340 display with the Type 341 interface and the Type 342 symbol
  generator (devices 05, 06, 07, 10; SIMH `pdp18b_dpy.c` and
  `display/type340.c`, PDP-7 build: no Type 343 or 347): 05 pulse 01 skip on
  vertical edge, 02 OR the display address (DAC) into AC, 04 clear the
  light-pen hit and resume; 06 pulse 01 skip on stopped, 02 DAC <- 0, 04
  DAC <- AC<6:17> and resume (02 and 04 clear all status and select
  parameter mode); 07 pulse 01 skip on light-pen hit, 04 clear all status;
  10 pulse 01 skip on horizontal edge, 02 ORs 0 (no Type 347 save register).
  The display fetches its words from field 0 through its own read port
  (`pdp7_dpy.sv`) and fetches only while no status bit is set: a stop, an
  edge violation or a light-pen hit holds it until the processor clears the
  status. Modes: parameter (mode, light-pen enable, stop and stop interrupt,
  scale 1/2/4/8, intensity 0-7), point (x or y, intensify), slave and
  subroutine (stop), character (three 6-bit codes per word, SIMH's Type 342
  table, with line feed, carriage return, shift in/out, escape, non-spacing,
  descender, backspace, subscript and superscript), vector and vector
  continue (7-bit signed deltas times the scale, clamped at the raster edge
  with HEDGE for x and VEDGE for y), increment (four moves per word, an
  escape on leaving the raster). A dot off the raster is not shown and
  raises VEDGE (x) or HEDGE (y). CAF resets position, scale, mode, shift
  and status and stops the display (SIMH `dpy_reset`); intensity and DAC
  are kept. Plotted points leave the machine as (x, y, intensity) strobes.
* Time base for devices: one tick per executed word (SIMH `sim_interval`).
  A due completion is processed at the next instruction boundary, before the
  interrupt test and the fetch.

## 4. Assumption ledger

| Id | Assumption |
| --- | --- |
| A1 | Core memory: combinational read, one-cycle write; no destructive-read timing. Power-up contents 0. |
| A2 | Teleprinter output: 1000 instructions for the first character after power-up, 100 thereafter (SIMH console behaviour, not the 10 cps Model 33). |
| A3 | Reader/punch: 100 instructions per frame (SIMH `SERIAL_IN/OUT_WAIT`). |
| A4 | Clock and keyboard are paced by the host (SIMH uses wall time and console polling). |
| A5 | IORS bit 000002 reads 1 when no Type 647 printer is fitted (no `--lpt`), as SIMH reports an unattached printer. |
| A6 | Unknown IOT devices are no-ops (SIMH `stop_inst = 0`). |
| A7 | IORS bit 7 (002000) reads 1 while the clock is enabled (CLON), as in the PDP-7 Users Handbook (F-75, Figure 16) and as DEC's CONTEST II checks. SIMH defines `IOS_CLKON` but never sets it, so this is the one IORS bit where the RTL and SIMH differ; no lockstep test reads IORS with the clock on. |
| A8 | The drum is always attached and never write-locked, so its error flag stays clear and DRSN always skips (SIMH sets the error only for an unattached drum or a locked track). A drum write from a memory address above 77777 stores 0 (SIMH reads past its memory array there). |
| A9 | Whether a line printer is fitted is fixed for a run (the host's `--lpt`). A fitted printer never reports an error. With none fitted the control is absent: devices 65 and 66 do nothing and only IORS 000002 reads 1. SIMH's unattached printer still sets done 1000 instructions after LPCB; DEC's CONTEST II clears all flags with LPCB (at 17225) and then halts at 17311 if IORS shows printer done, so the diagnostic expects the absent control. |
| A10 | DECtape: which drives hold a tape and which are write-locked is fixed for a run (the host's `--dtN` and `--dtwlk`). A drive that runs off the reel stays unattached until the end of the run (SIMH detaches it; there is no operator to remount it). When several drives have an event due at the same instruction boundary the lowest-numbered drive is served first; SIMH serves them in the order they were scheduled. No test has two drives due at the same instruction. |
| A11 | Type 340 timing: one display word per 57 instructions (SIMH's 100 us service time at the 1.75 us cycle), dots generated one per clock. SIMH turns the 100 us into instructions with its calibrated host rate, so its interleaving of display words and instructions changes from run to run; the oracle comparison is of the plotted points (position, intensity, order), the final registers and memory, not of timing. Edge flags raised during a word become visible when the word ends, as SIMH executes a word at once. The processor should not reload DAC while a word is being drawn (SIMH cannot show that case). |
| A12 | Type 340 vectors are drawn with SIMH's `lineTwoStep` dot pattern: both end points, then four dots per step, two from each end inwards. The 340's analogue vector generator is not documented closely enough to model, and the comparison needs SIMH's dot order. The RTL step tables match `lineTwoStep` dot for dot, in order, on 2.36 million vectors (all vectors of up to 300 raster units in x and y, plus 2 million random ones). |
| A13 | No light pen (Type 370) is fitted: the light-pen hit flag never sets and the light-pen enable bit has no effect. |
| A14 | The Type 342 character table is SIMH's (`src/pdp7_dpy_font.svh`, generated by `scripts/gen_dpy_font.py`; licence in `ref/simh_type340_license.txt`). Codes 00-77 follow DEC's 7-13 Type 340 Display Programming Manual; SIMH made up the shapes of 100-177 (lower case and symbols), and its comment marks them incomplete. Character size 6 x 11 raster units times the scale, as SIMH. |
