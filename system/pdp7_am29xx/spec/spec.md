# PDP-7 Am29xx — specification

## 1. Profile

* PDP-7 with the Type 177 extended arithmetic element and Type 148 memory
  extension: 32K words of 18 bits, extend mode. The base 8K machine is a
  subset (programs that never execute EEM never leave field 0 addressing).
* Behavioural reference: SIMH 4 `PDP18B` built with `-DPDP7` (the
  `pdp18b_cpu.c` instruction loop, `pdp18b_stddev.c` devices). Where SIMH and
  DEC documentation could differ, SIMH is the contract because it is the
  oracle the tests run against.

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
