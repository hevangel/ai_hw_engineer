# Pentium II member specification

Target [#423](https://github.com/hevangel/ai_hw_engineer/issues/423)
is the 1997 desktop SL264. Keep later model 5 and mobile parts separate.

## Manufacturer evidence

- Intel [243335-001](https://datasheets.chipdb.org/Intel/x86/Pentium%20II/24333501.PDF),
  April 1997, cover and section 1. The Slot 1 S.E.C. cartridge has a
  dedicated half-core-speed cache bus. Separate instruction and data L1
  caches hold 16 KiB each. The unified L2 holds 512 KiB. Section 2,
  table 4 and appendix A describe the GTL+ system bus, A[35:3]# and
  D[63:0]#. The nominal core voltage is 2.80 V.
- Intel [243337-011](https://datasheets.chipdb.org/Intel/x86/Pentium%20II/SpecUpdate/24333711.pdf),
  Basic Pentium II Processor Identification Information, SL264 row.
  C0, family 6 model 3 stepping 3 (0633h), T6/B0 tag RAM, non-ECC
  cache and 233/66 MHz core/bus. The 512 column is labelled L1 in
  this revision. We follow the datasheet and AP-485 for cache levels.
- Intel [AP-485](https://kib.kiev.ua/x86docs/Intel/AppNote485/241618-012.pdf)
  section 3.7 and table 9 give the model 3 cache and TLB example.
  Both L1 caches and L2 use four ways and 32-byte lines.
- Intel [243007-002](https://kib.kiev.ua/x86docs/Intel/MMX/243007-002.pdf),
  MMX Programmer's Reference Manual, chapter 5 and appendix D, specifies
  the integer operations and opcodes used below.

## Model boundary and assumptions

Plan a processor cartridge with reset, interrupts, APIC, split requests,
snoop responses and 64-bit data beats. Model the 3.5 core clocks per
bus clock and alternate core clocks for L2 with enables. Exact latencies,
clock phase, arbitration and errata require further verification. Electrical
signaling, board logic and thermal behavior are outside the model.

The first unit is combinational. After an unprefixed 0F escape, opcode
is the second byte. Inputs a and b are the old MMX destination and
source, with lane zero in the least significant bits. A memory operand
must already have been fetched. Recognized two-operand packed arithmetic,
multiply, logic, compare, pack, unpack and variable shift operations
produce valid and a 64-bit result. Other codes return valid low and
zero. The caller owns instruction legality, immediate shift group
decoding, MOVD/MOVQ, EMMS, x87 state and retirement. This boundary
does not imply a one-cycle multiplier.

Saturation clamps each lane independently. Pack narrows a before b,
and unpack places a in the even lanes. Variable shifts use the entire
unsigned 64-bit count. Overshifts clear the lane or repeat the sign.
PMADDWD wraps pair sums to 32 bits including the double minimum case.
