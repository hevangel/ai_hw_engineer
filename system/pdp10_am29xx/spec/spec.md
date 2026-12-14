# PDP-10 (KA10) Am29xx — specification

## 1. Profile

* KA10 processor: 36-bit words, 18-bit addresses (256K words of core by
  default, SIMH's default size; 16K-256K selectable with `mem_size_i`,
  `--memk` on the simulator and the oracle), sixteen fast-memory accumulators at addresses 0-17, the
  KA10 single-precision floating point with the long (FxxL) forms, two-segment
  relocation and protection, the seven-channel priority interrupt (PI)
  system, the APR, the console teletype (CTY, device 120), the paper-tape
  punch (PTP, 100) and reader (PTR, 104) with the console READ IN key, and
  the LP10 line printer controller (LPT, 124), and the TD10 DECtape control
  (DTC 320, DTS 324) with eight TU55/TU56 transports, the RP10 disk
  control (DP 250) with eight RP03 drives on a DF10 data channel, and the
  console address switches with ADDRESS BREAK and ADDRESS STOP.
* Behavioural reference: SIMH 4 `PDP10-KA` (`kx10_cpu.c` with `KA=1`,
  `kx10_cty.c`, `kx10_pt.c`, `kx10_lp.c`, `kx10_dt.c`, `kx10_dp.c`, `kx10_df.c`), at the commit pinned in
  `scripts/build_simh_oracle.sh` with its event-queue patch (A12). Where SIMH and DEC documentation could differ, SIMH is the
  contract because it is the oracle the tests run against. SIMH's quirks are
  reproduced where the tests can reach them and listed in the report.

## 2. Architecture

* Word `[35:0]`, bit 35 = DEC bit 0 (sign). Instruction: opcode `[35:27]`,
  AC `[26:23]`, I `[22]`, X `[21:18]`, Y `[17:0]`.
* Effective address: E = Y + (X ? C(X) right half : 0); while I, E comes
  from the word at E. A pending interrupt is taken between indirect levels.
* Flags (PC word left half, as JSP/JSR/PUSHJ save them): OVR, CRY0, CRY1,
  FOV, BYTI (first-part done), USER, USERIO, FXU, DCK, as SIMH.
* Floating point: sign, 8-bit excess-128 exponent (ones-complemented with
  the word for negative numbers), 27-bit fraction; negative numbers are the
  two's complement of the whole word. Modes (opcode bits 2-0): 0 AC,
  1 long, 2 memory, 3 both, 4-7 the same rounded, except 5, which uses
  E,,0 as the operand.
* UUOs: 001-037 store the instruction word with E at 40 and execute 41;
  000 and 040-077 (MUUO) do the same in exec mode; 100-127 and 247 go
  through 60/61.
* Relocation: DATAO APR loads PL, RL (low segment) and PH, RH (high segment,
  addresses with bit 0 set) and the high-segment write-protect flag. User
  references above the limits set the memory-protection flag; references
  to core that is not there set the non-existent-memory flag. Either way
  the instruction is abandoned (A9). Fast memory is never relocated.

## 3. Implementation

* Datapath: nine Am2901 slices = exactly 36 bits. Slice registers: AR (the
  instruction / effective-address word, then scratch), BR (a copy of
  C(AC) taken at dispatch), MB (the operand), T0-T12 scratch. The Q register
  holds the low word of double-length work: MUL/DIV, ASHC/ROTC/LSHC, and
  the low half of the floating-point working fraction.
* Slice-steering tricks of the period: `alux=MULQ` lets Q[0] turn A+B into
  0+B for an add-and-shift multiply step; `alux=DIVQ` chooses add or subtract
  from the divisor sign xor Q[0] for a non-restoring divide step. Shift fills
  come from glue (carry out, sign, Q MSB/LSB, a flag).
* Floating point: SIMH works on a 64-bit fraction AR. The microcode carries
  it as H (a slice register) = AR >> 34, sign-extended, and L (Q) =
  (AR & (2^34 - 1)) << 2, so a pair shift is one RAMQU/RAMQD microword and
  SIMH's rounding bit 33 is Q[35]. FMP is a 27-step add-and-shift multiply;
  FDV is a 29-step and FDVL a 27-step non-restoring divide.
* Glue registers sampled from the slices use `y_q` (the Y bus captured at
  the falling edge); words that read the previous result use `y_p` (the
  rising-edge copy), and the "carry of the previous word" (`cn=CYQ`) uses
  the rising-edge copy of the carry, `cy0_p`.
* Control store: 676 words of 122 bits, one pipeline register between the
  Am2910 output and the datapath. A 512-entry mapping PROM sends each opcode
  to its routine.
* Time base for devices: one count per executed instruction, per
  effective-address step and per core reference, where SIMH decrements
  `sim_interval`. A completion falls due a fixed number of counts after its
  start and happens at the next tick word (end of instruction or an
  effective-address step), where SIMH processes its event queue (A11).
* Paper tape: PT_WAIT = 10,000 counts per frame (SIMH `ptr_unit.wait`,
  `ptp_unit.wait`). The tape is host memory addressed by the reader's
  position; the punch hands frames to the host.
* READ IN (`readin_i` while halted; `--readin` on the simulator): as SIMH's `ptr_boot`, read the RIM10 block (pointer
  -n,,a-1, then n words, then the start instruction) in binary mode, store
  it, execute the last word, and leave the reader busy in binary mode with
  the next read started.
* Line printer: LP_WAIT = 100 counts per DATAO word (SIMH `lpt_unit.wait`).
  The controller passes five seven-bit characters per word to the host,
  which formats the page as SIMH's `lpt_svc` does: 132 columns, a 66-line
  form with a 6-line margin, tab, CR, LF, FF, VT (013) and the skip codes
  020-023, and DEL (177) printing the next character literally.
* DECtape (`pdp10_td10.sv`): status registers A and B, the data buffer, and
  per transport SIMH's motion state (end zone, block number, checksum, 128
  data words, checksum, block number) with its times: 15,000 counts per
  data word, 30,000 per mark word, 150,000 for the end zone, start, stop
  and turn-around, 1,000 after select and 10,000 after a start request. A
  function is taken from status A at the block-number and checksum marks.
  The tape is host memory (SIMH's 18b/36b image, 578 blocks of 128 words);
  reads arrive a cycle after the address, writes are a strobe. Functions:
  move, search, read, read all, write data; write all and write block take
  the timing of SIMH, which stores only the data words; write timing is
  illegal (as SIMH).
* Console address switches (`as_i`, `acond_i`, SIMH's AS and ACOND): a
  reference to the virtual address in the switches, not fast memory, whose
  kind is selected (instruction fetch, data fetch, write) sets the
  address-break flag (APR CONI bit 14, an APR interrupt, CONO APR 40000
  clears it) and/or stops the machine at the end of the instruction. A
  read the instruction writes back counts as a write, as SIMH's modify
  reads (the AOS/SOS, self and memory modes, the byte pointer of
  IBP/ILDB/IDPB, the byte word of DPB/IDPB): microcode field `rmw`. The stop
  is taken at the end-of-instruction tick (`misc=ASTOP`), SIMH's loop top,
  including after the first pass of ILDB/IDPB (A19).
* RP10 disk (`pdp10_rp10.sv`, device 250): CONO/CONI/DATAO/DATAI as SIMH's
  `dp_devio`, the drive service as `dp_svc` (seek, recalibrate, read, write,
  write header, clear, no-op), and the DF10 channel as `kx10_df.c`: the
  channel program at the initial control word address (ICWA) from DATAO,
  IOWD words (address 0 skips the words), jumps, the final control word
  stored at ICWA+1, and a missing-core reference (NXM, CONI bit 12 on the
  first fetch of a word). The DF10 has its own core port (A20). Drives are
  RP03s (406 cylinders, 20 surfaces, 10 sectors of 128 words) whose packs
  are host images in SIMH's format. Timing is SIMH's: 150 counts from
  DATAO, 50 to a sector's first word, 25 per word, and SIMH's stepped seek
  times. A service that references core holds the processor in the word
  after the tick (`cc=CHWAIT`) until the channel finishes (A21).

## 4. Assumption ledger

| Id | Assumption |
| --- | --- |
| A1 | Core memory: combinational read, one-cycle write, no destructive-read timing. Power-up contents 0, as SIMH. |
| A2 | Fast memory is a separate register file, not a slice register file (sixteen 36-bit words would need a second slice array); it is written from the slice Y bus. |
| A3 | CTY output completes 10,000 counts after DATAO (SIMH `cty_unit[0].wait`). The front panel uses 100 counts (`tty_fast_i`). |
| A4 | The APR clock flag is set by a host tick input; SIMH runs its clock from calibrated wall time, so clock interrupts are tested functionally only. |
| A5 | Unknown I/O devices read 0 and ignore writes (SIMH with no device attached). |
| A6 | SIMH's arithmetic quirks are the contract: ASH/ASHC overflow detection uses 64-bit C shifts (random tests keep counts below 29), FADL's low word keeps a positive exponent, FDV/FDVM with a zero-fraction dividend store nothing. |
| A7 | No KA10 console repeat switch; the panel offers start, stop, continue, single instruction, examine and deposit. The address switches and address condition switches are bench inputs (`--as`, `--acond`), not yet panel controls. |
| A8 | Microcycle counts per instruction are a property of this microcode, not of the KA10's timing. |
| A9 | A failed memory reference (protection or non-existent memory) abandons the instruction as SIMH's KA10 does: the referencing microword is replaced by a no-op that jumps to LAST, or for an instruction fetch to FABORT, which first takes a pending interrupt. The real KA10 timed out a non-existent reference and continued with zeros; DEC's diagnostics DAKAH and DAKBD behave the same on SIMH and on the RTL. |
| A10 | The CPA parity-interrupt enable (CONO PI bits 21/20, CONI PI bit 20) is a flag only; no parity errors occur. |
| A11 | Device completions happen only at tick words, SIMH's two event-check points; the interrupt check two words after the effective-address tick sees what a completion there raised. |
| A12 | The oracle is SIMH with its event catch-up fixed (`scripts/simh_event_catchup.py`): an event processed late no longer delays the events after it. Unpatched SIMH moves device completions by the lateness of its wall-clock events, which varies run to run. |
| A13 | A paper-tape read takes ASCII or binary according to the status register when it completes, as SIMH's `ptr_svc`; the RTL prepares both while the read is in progress. |
| A14 | DATAI PTR while the reader is not DONE leaves the instruction's word 0,,E (SIMH's device returns without writing the data). |
| A15 | A device unit started by DATAO counts from after the DATAO's memory read; one started by CONO, CONI or DATAI counts from before any memory write. This is where SIMH calls the device. |
| A17 | DECtape transports that fall due at the same event check run lowest unit first (SIMH: queue order); two run within the check, a third at the next tick. |
| A18 | DECtape write lock and the mark track are not modelled (SIMH keeps only data words and does not check the write-lock switch in its service routine). |
| A19 | The address stop is taken at the normal end-of-instruction tick and at the tick after ILDB/IDPB's first pass (SIMH's loop top). ASSUMPTION: a stop set by a UUO's write of 40, or by an interrupt instruction that goes straight on to the next fetch, waits for the next of those ticks; these paths are not compared with SIMH. As SIMH (which clears BYF5 on every start), continuing after a stop between ILDB's passes re-reads the pointer, so a data-fetch stop on the pointer repeats (compared). |
| A20 | The DF10 data channel has its own port on core (KA10 core memories had several ports, one of which a data channel used), so channel references never contend with the processor's. Only the first RP10 (250) is built; SIMH's second control (254) has no drives in its default configuration. Write protection (`wprt_i`) is tied off by the bench, as SIMH's unit has no write-lock switch in this path. |
| A21 | ASSUMPTION: a drive service that falls due at a tick runs in full before the processor's next microword (the processor waits while `busy_o`), so it is one step as in SIMH's event loop rather than interleaved with the processor as a real DF10 would be. Drives due at the same check run in unit order (SIMH: queue order). The READ IN words do not wait (no drive can be started before the read-in program runs). |
| A16 | The printer mechanism (columns, form, carriage control) is in the host bench, as SIMH formats in software; the LP10 controller and its status, interrupts and timing are in the RTL. The printer reports 96-character (C96) and no 128-character set. |
