# PDP-10 (KA10) Am29xx — specification

## 1. Profile

* KA10 processor: 36-bit words, 18-bit addresses (256K words of core by
  default, SIMH's default size; 16K-256K selectable with `mem_size_i`,
  `--memk` on the simulator and the oracle), sixteen fast-memory accumulators at addresses 0-17, the
  KA10 single-precision floating point with the long (FxxL) forms, two-segment
  relocation and protection, the seven-channel priority interrupt (PI)
  system, the APR, and the console teletype (CTY, device 120).
* Behavioural reference: SIMH 4 `PDP10-KA` (`kx10_cpu.c` with `KA=1`,
  `kx10_cty.c`). Where SIMH and DEC documentation could differ, SIMH is the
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
  `sim_interval`.

## 4. Assumption ledger

| Id | Assumption |
| --- | --- |
| A1 | Core memory: combinational read, one-cycle write, no destructive-read timing. Power-up contents 0, as SIMH. |
| A2 | Fast memory is a separate register file, not a slice register file (sixteen 36-bit words would need a second slice array); it is written from the slice Y bus. |
| A3 | CTY output completes 10,000 counts after DATAO (SIMH `cty_unit[0].wait`). The front panel uses 100 counts (`tty_fast_i`). |
| A4 | The APR clock flag is set by a host tick input; SIMH runs its clock from calibrated wall time, so clock interrupts are tested functionally only. |
| A5 | Unknown I/O devices read 0 and ignore writes (SIMH with no device attached). |
| A6 | SIMH's arithmetic quirks are the contract: ASH/ASHC overflow detection uses 64-bit C shifts (random tests keep counts below 29), FADL's low word keeps a positive exponent, FDV/FDVM with a zero-fraction dividend store nothing. |
| A7 | No KA10 console address-stop, MA-trap or repeat switches; the panel offers start, stop, continue, single instruction, examine and deposit. |
| A8 | Microcycle counts per instruction are a property of this microcode, not of the KA10's timing. |
| A9 | A failed memory reference (protection or non-existent memory) abandons the instruction as SIMH's KA10 does: the referencing microword is replaced by a no-op that jumps to LAST, or for an instruction fetch to FABORT, which first takes a pending interrupt. The real KA10 timed out a non-existent reference and continued with zeros; DEC's diagnostics DAKAH and DAKBD behave the same on SIMH and on the RTL. |
| A10 | The CPA parity-interrupt enable (CONO PI bits 21/20, CONI PI bit 20) is a flag only; no parity errors occur. |
