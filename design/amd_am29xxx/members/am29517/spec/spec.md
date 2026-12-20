# Am29517 digital specification

Primary functional contract: the Am29C516A/Am29C517A datasheet
(Publication # 09130 Rev B, Issue Date February 1988; SHA256 and the
full transcription in `../am29516/references/README.md` and the ignored
`work/am29xxx_refs/ds29c516.txt`). Bipolar provenance: the 1986
*Am29500 Family Handbook* Am29516/17 Family chapter (ADVANCED
INFORMATION). The CMOS datasheet is the contract of record because the
bipolar Am29517's own datasheet is not in the bound sources; the
family treats 29C derivatives as sharing the bipolar contract. This
member models the **Am29517 variant: single clock with register
enables**; the independent-clock Am29516 variant is the sibling
member.

The datapath is identical to the Am29516 (see the sibling spec for the
multiply, format-adjust and rounding contract; the ledger below covers
the Am29517-specific structure):

- **Single CLK**: one clock input replaces CLKX/CLKY/CLKM/CLK L.
- **ENX** (active LOW): register enable for X[15:0], X_M, RND.
- **ENY** (active LOW): register enable for Y[15:0], Y_M, RND.
- **ENP** (active LOW): register enable for the entire product (both
  MSP and LSP registers).
- A rising CLK edge commits every register whose enable is LOW; RND
  captures when either ENX or ENY is LOW at the edge.
- FT feedthrough, FA format adjust, the MSPSEL multiplexer, and the
  OEP/OEL three-state port enables behave exactly as in the Am29516.

## Assumption ledger

- ASSUMPTION: FA is a combinational (unregistered) control, per the
  block diagram routing FA directly into the FORMAT ADJUST block.
- ASSUMPTION: the FA=0 transform is MSP_c = P32[30:15], LSP_c =
  {P32[31], P32[14:0]}; rounding adds 0x8000 to the adjusted word
  (format adjust before rounding) — same reading as the Am29516
  sibling, verified against the FA=0 output-format table and the
  (−1)×(−1) footnote.
- ASSUMPTION: power-up state modeled as all-zero for every register
  (no reset pin; the datasheet defines no power-up value).
- ASSUMPTION: the Y register samples the Y-pin input regardless of
  OEL; vectors that drive OEL active set the Y field to the expected
  LSP so the captured value models the wired-back case.
- NOTE: with a single clock, the Am29516's CLKX|CLKY OR-gate
  subtlety does not arise: RND captures at any CLK edge with ENX or
  ENY LOW.
- NOTE: unsigned-magnitude operation requires FA = HIGH; the random
  sweep keeps FA=0 rows to two's-complement operand modes.
- NOTE: A-suffix (speed) and L-suffix (power) variants share this
  contract.

## Model scope

- Outputs combinational from the output registers (or the live path
  under FT) and the port pins; registers commit on the CLK rising
  edge per the active-LOW enables.
- No AC timing; cycle-accurate at the CLK interface (EN setup 15 ns /
  hold 0 ns recorded but not modeled).
- Three-state pads modeled with the series `*_o`/`*_oe_o` pad-split
  convention.
