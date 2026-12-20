# 2026-12-02 — 386DX: write data duplication missing

**Design:** `design/intel_80386/intel_80386dx/src/intel_80386dx_bus.sv` (386DX bus unit).
**Found by:** review while writing the bus-unit formal harness, which models a
16-bit device on D15-D0 behind BS16#. The datasheet check confirmed it.

## What broke

The Intel386 DX datasheet (231630, section 5.4) says a write cycle with only
BE2#/BE3# active also drives D31-D16 on D15-D0. The 386DX does this whether
or not BS16# follows. It lets a 16-bit device wired to D15-D0 take the upper
half of a write. The bus unit drove only the enabled lanes, so D15-D0 carried
stale data in those cycles. A 16-bit memory or I/O device behind BS16# would
have stored wrong bytes for every upper-half write (for example a word store
to an address with A1 = 1).

## Why verification missed it

The lockstep bench's pin-level memory model takes each byte from its own lane
(D31-D16 for BE2#/BE3#), as if every device were 32 bits wide, including the
cycles where it asserts BS16#. No check compared D15-D0 with D31-D16, so the
missing duplication was invisible. The rule was not in the spec either, so
nothing required it.

## Fix and re-verification

- Bus unit: `wdup()` copies D31-D16 onto D15-D0 when a write cycle enables
  no lower lane. It is applied in the first cycle, the second doubleword
  (both the pipelined and the T1 path) and the upper-half rerun after BS16#.
- Spec: the rule is stated in the bus-units entry (`spec/spec.md`).
- Bench (DX): counts upper-half writes and fails on any write where
  D15-D0 differs from D31-D16. When BS16# is asserted, a 16-bit device takes
  the upper half from D15-D0. Before the fix, the first 3M instructions of the
  DOS scenario reported missing duplication (for example `be=c d=d8340000`).
- Formal: `formal/intel_80386dx_bus.sby` checks the pin-level data path
  against a memory with a 16-bit device on D15-D0.

## Prevention

- A pin-level memory model must model the narrowest device the pins allow
  (here a 16-bit device on D15-D0), not an ideal 32-bit one.
- Datasheet bus-behaviour tables (byte enables, duplication, dynamic sizing)
  go into the spec as rules before the RTL, each with a bench or formal check.
