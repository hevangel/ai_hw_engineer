# Am29516 digital specification

Primary functional contract: the Am29C516A/Am29C517A datasheet
(Publication # 09130 Rev B, Issue Date February 1988; SHA256 in
`../references/README.md`, transcription in the ignored
`work/am29xxx_refs/ds29c516.txt`). Bipolar provenance: the 1986
*Am29500 Family Handbook* Am29516/17 Family chapter (ADVANCED
INFORMATION), whose functional description is the same architecture.
The CMOS datasheet is the contract of record because the bipolar
Am29516's own datasheet is not in the bound sources; the family
treats 29C derivatives as sharing the bipolar contract (am29323/
am29325 precedent). This member models the **Am29516 variant:
independent register clocks** (CLKX, CLKY, CLKM, CLK L); the
single-clock Am29517 variant is the sibling member.

A high-speed 16 x 16-bit parallel multiplier: two 17-bit input
registers (operand + mode control), a multiplier array producing a
32-bit product, a format-adjust/round path, two 16-bit output
registers (MSP, LSP) with feedthrough, and two three-state ports (the
multiplexed product port and the LSP-through-Y-port). No reset pin.

## Datapath

- **Input registers** (positive CLKX / CLKY edges): X[15:0] with X_M
  and Y[15:0] with Y_M. X_M/Y_M HIGH = two's complement, LOW =
  unsigned. The registers are 17 bits wide (operand + mode) so the
  array handles −2^15 × −2^15 correctly.
- **RND register**: captures RND at a CLKX edge **or** a CLKY edge
  ("entered whenever either input register is clocked"; the block
  diagram ORs CLKX/CLKY into the control register). X_M rides CLKX,
  Y_M rides CLKY.
- **Multiplier array** (combinational from the registered operands):
  P32 = exact 32-bit product. Two's complement × two's complement →
  two's complement; unsigned × unsigned → unsigned; mixed → two's
  complement. (−2^15) × (−2^15) = +2^30 is representable; the FA=0
  fractional format reads it as −1.0 (datasheet footnote).
- **Format adjust** (combinational, FA pin — the block diagram routes
  FA into the FORMAT ADJUST block between the array and the output
  registers):
  - FA = 1: {MSP_c, LSP_c} = P32.
  - FA = 0: the 31-bit product P32[30:0] is left-shifted one bit with
    the product's sign bit replicated in the LSP MSB:
    MSP_c = P32[30:15], LSP_c = {P32[31], P32[14:0]}. The MSP value is
    doubled as the functional description states, and the (−1)×(−1)
    overflow reads −1.0 (footnote). FA must be HIGH for unsigned
    operation.
- **Round** (after format adjust): RND adds a binary one to the MSB of
  the LSP — rounded = shifted + (RND ? 32'h8000 : 0) — so the MSP
  rounds on the carry.
- **Output registers** (positive CLKM edge → MSP register, CLK L edge
  → LSP register): capture MSP_c / LSP_c. FT = 1 makes both registers
  transparent (the ports see the live format-adjust/round path).
- **Product port** (P0-P15 pins; three-state, OEP active LOW): the
  MSPSEL mux — LOW = MSP (the TRW MPY16HJ-compatible function; the
  MPY16HJ grounds this pin), HIGH = LSP.
- **Y port** (Y0-Y15 pins; bidirectional, three-state, OEL active
  LOW): as an input it feeds the Y register; OEL LOW drives the LSP
  onto the port (separate three-state buffer).

## Assumption ledger

- ASSUMPTION: FA is a combinational (unregistered) control, per the
  block diagram routing FA directly into the FORMAT ADJUST block; the
  prose registers only RND ("entered whenever either input register is
  clocked") and the mode controls with their operands.
- ASSUMPTION: the FA=0 transform is MSP_c = P32[30:15], LSP_c =
  {P32[31], P32[14:0]} ("the value of the MSP is doubled, i.e.,
  shifted left one bit" + "sign bit replicated in the LSP"), verified
  against the FA=0 output-format table and the (−1)×(−1) footnote
  (product reads −1.0).
- ASSUMPTION: rounding adds 0x8000 to the (already format-adjusted)
  32-bit product word, i.e. "adding a binary one to the MSB of the
  LSP" with "format adjust tak[ing] place on a product before it is
  rounded".
- ASSUMPTION: power-up state modeled as all-zero for every register
  (no reset pin; the datasheet defines no power-up value).
- ASSUMPTION: the Y register samples the Y-pin input regardless of
  OEL; vectors that drive OEL active set the Y field to the expected
  LSP so the captured value models the wired-back case.
- NOTE: unsigned-magnitude operation requires FA = HIGH (functional
  description); the random sweep keeps FA=0 rows to two's-complement
  operand modes.
- NOTE: the datasheet's switching note 1 ("new data may not be entered
  into the input registers before the output registers have been
  clocked") is a system timing rule, not a functional constraint; the
  model allows any clock phasing.
- NOTE: A-suffix (speed) and L-suffix (power) variants share this
  contract.

## Model scope

- Outputs combinational from the output registers (or the live path
  under FT) and the port pins; registers commit on positive edges.
- No AC timing; cycle-accurate at the four clock interfaces with the
  datasheet's setup/hold values recorded but not modeled.
- Three-state pads modeled with the series `*_o`/`*_oe_o` pad-split
  convention.
