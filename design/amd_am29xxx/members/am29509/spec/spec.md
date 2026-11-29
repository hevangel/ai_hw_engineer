# Am29509 digital specification

Primary functional contract: the **Am29C509 datasheet** (Publication #
04986 Rev E, Issue Date January 1988; SHA256 in
`../references/README.md`; page renders transcribed in the ignored
`work/am29xxx_refs/`). The CMOS datasheet is the contract of record
for the bipolar Am29509 (the family treats 29C derivatives as sharing
the bipolar contract; the 1986 *Am29500 Family Handbook* Am29509/L509
one-page chapter is the bipolar provenance and agrees with the CMOS
datasheet's architecture). No reset pin.

A high-speed 12 × 12-bit CMOS multiplier/accumulator (MAC): X and Y
input registers, a control register (TC, RND, ACC, SUB/ADD), a 24-bit
multiplier array output zero-filled or sign-extended to 27 bits, a
27-bit accumulator (3-bit extended product XTP + 12-bit MSP + 12-bit
LSP) with LOAD/ADD/SUBTRACT/PRELOAD functions, and three bidirectional
27-pin-wide three-state ports.

## Datapath

- **Input registers** (positive CLKX / CLKY edges): X[11:0], Y[11:0].
- **Control register** (positive edge of the CLKX|CLKY OR gate — the
  block diagram's OR gate; "clocked whenever the X or Y input
  registers are clocked"): TC, RND, ACC, SUB/ADD.
- **Multiplier array** (combinational from the registered operands):
  P24 = exact 24-bit product. TC=1: two's complement × two's
  complement (X and Y as TC data); TC=0: unsigned × unsigned. The
  24-bit product is **zero-filled (TC=0) or sign-extended (TC=1)** to
  the 27-bit path: P27 = TC ? sext23(P24) : zfill(P24).
- **Round** (registered RND): adds a bit with weight P11 (2^11) to the
  27-bit path — "the most significant 12 bits of the product can be
  rounded to the value nearest to the full 24-bit product"; during
  accumulation the same add rounds the most significant 15 bits of
  the accumulator toward the full 27-bit accumulation.
- **Accumulator** (Table 2; committed at the rising edge of CLKp):
  - PREL=0, ACC=0: **Load** — the (rounded) product is written into
    the accumulator.
  - PREL=0, ACC=1, SUB/ADD=0: **Add** — accumulator + product.
  - PREL=0, ACC=1, SUB/ADD=1: **Subtract** — accumulator − product.
  - PREL=1: **Preload** — the data on the P ports is loaded into the
    accumulator (per section, gated by the respective LEx/OEx pin
    HIGH; see Table 1).
  The accumulator is 27 bits (2's-complement wrap; the datasheet
  defines no saturation).
- **Ports** (Table 1; the dual-function LEx/OEx, LEM/OEM, LEL/OEL
  pins):
  - PREL=0: each pin is an **active-LOW output enable** — LOW drives
    the corresponding accumulator section (Q) onto its port; HIGH
    disables (Z).
  - PREL=1: each pin is an **active-HIGH preload enable** — HIGH puts
    the port in preload mode (PL: the buffer is disabled and the pin
    data is captured into the section at the CLKp edge); HIGH with
    PREL=0 would be Z; LOW with PREL=1 leaves the section Z (no
    preload capture for that section).
  - Sections: XTP = P24-P26 (3 bits), MSP = P12-P23 (12 bits), LSP =
    P0-P11 (12 bits).

## Assumption ledger

- ASSUMPTION: the control register (TC, RND, ACC, SUB/ADD) is clocked
  by the OR gate of CLKX and CLKY per the block diagram — a CLKY rise
  while CLKX is held HIGH produces no OR-gate edge and no control
  capture (same structure as the Am29C516A sibling).
- ASSUMPTION: the accumulator wraps modulo 2^27 (the datasheet defines
  no saturation or overflow flag).
- ASSUMPTION: rounding adds 2^11 to the 27-bit extended product before
  the accumulate operation ("format adjust" does not exist here; the
  RND weight P11 is the LSP MSB), matching both the product-rounding
  and accumulation-rounding prose.
- ASSUMPTION: power-up state modeled as all-zero for every register
  (no reset pin; the datasheet defines no power-up value).
- ASSUMPTION: the P-port input value seen by the preload capture is
  the vector's pad-input field; vectors that drive the ports in
  normal-output mode set the pad field to the expected driven value
  (wired-back convention).
- NOTE: the Am29C509/L509 CMOS/low-power variants and the bipolar
  Am29509 share this functional contract; speed grades only.

## Model scope

- Outputs combinational from the accumulator registers (or the
  preload-mode pad state) and the port pins; registers commit on
  positive clock edges per the enables.
- No AC timing; cycle-accurate at the three clock interfaces.
- Three-state pads modeled with the series `*_o`/`*_oe_o` pad-split
  convention (three port groups).
