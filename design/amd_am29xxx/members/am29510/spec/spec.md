# Am29510 digital specification

Primary functional contract: AMD **Am29510/L510** datasheet (**Publication # 03563B**, *1985 Bipolar Microprocessor Logic and Interface Data Book*, pp. 7-26..7-32), cross-checked against second-source pin/function equivalents TRW **TMC2010/TDC1010** (`TMC2010_198403.pdf`) and IDT **IDT7210L**, plus the AMD 1986 *Am29500 Family Handbook* p. 131 (`03563C`). All primary sources agree on every documented point. No reset pin.

A high-speed 16 × 16-bit multiplier/accumulator (MAC): X and Y input
registers, a control register (TC, RND, ACC, SUB/ADD), a 32-bit
multiplier array output zero-filled or sign-extended to 35 bits, a
35-bit accumulator (3-bit extended product XTP + 16-bit MSP + 16-bit
LSP) with LOAD/ADD/SUBTRACT/PRELOAD functions, and three bidirectional
35-pin-wide three-state ports.

## Datapath

- **Input registers** (positive CLKX / CLKY edges): X[15:0], Y[15:0].
- **Control register** (positive edge of the CLKX|CLKY OR gate — the
  block diagram's OR gate; "clocked whenever the X or Y input
  registers are clocked"): TC, RND, ACC, SUB/ADD.
- **Multiplier array** (combinational from the registered operands):
  P32 = exact 32-bit product. TC=1: two's complement × two's
  complement; TC=0: unsigned × unsigned. The 32-bit product is
  **zero-filled (TC=0) or sign-extended (TC=1)** to the 35-bit path.
- **Round** (registered RND): adds a bit with weight 2^15 (the LSP
  MSB) to the 35-bit path — "adds '1' to the most significant bit
  position of the least significant half of the product. Subsequent
  truncation of the 16 least significant bits produces a result
  correctly rounded to 16-bit precision."
- **Accumulator** (committed at the rising CLKp edge):
  - PREL=0, ACC=0: **Load** — the (rounded) product is written into
    the accumulator.
  - PREL=0, ACC=1, SUB/ADD=0: **Add** — accumulator + product.
  - PREL=0, ACC=1, SUB/ADD=1: **Subtract** — **product − accumulator**
    ("When High, the accumulator contents are subtracted from the
    multiplier product and the result written back into the
    accumulator", `03563B` pp. 7-28/7-29; confirmed in `TMC2010` p. 2-3
    and `IDT7210L` p. 2).
  - PREL=1: **Preload** — the data on the P ports is loaded into the
    accumulator (per section, gated by the respective LEx/OEx pin
    HIGH; see Table 1).
  The accumulator is 35 bits (two's-complement wrap; no saturation is
  defined).
- **Ports** (Table 1; the dual-function LEx/OEx, LEM/OEM, LEL/OEL
  pins):
  - PREL=0: each pin is an **active-LOW output enable** — LOW drives
    the corresponding accumulator section (OUT) onto its port; HIGH
    disables (Z).
  - PREL=1: each pin is an **active-HIGH preload enable** — HIGH puts
    the port in preload mode (PL: the buffer is disabled and the pin
    data is captured into the section at the CLKp edge); LOW with
    PREL=1 leaves the section Z (no preload capture for that
    section).
  - Sections: XTP = P32-P34 (3 bits), MSP = P16-P31 (16 bits), LSP =
    P0-P15 (16 bits).

## Assumption ledger

- ASSUMPTION: the control register (TC, RND, ACC, SUB/ADD) is clocked
  by the OR gate of CLKX and CLKY per the block diagram — a CLKY rise
  while CLKX is held HIGH produces no OR-gate edge and no control
  capture (same structure as the verified Am29509 sibling).
- ASSUMPTION: the accumulator wraps modulo 2^35 (no saturation or
  overflow flag is defined).
- ASSUMPTION: rounding adds 2^15 to the 35-bit extended product before
  the accumulate operation (the LMA1010's "most significant bit
  position of the least significant half of the product"), matching
  the verified Am29509 convention scaled to the 16-bit LSP.
- ASSUMPTION: power-up state modeled as all-zero for every register
  (no reset pin; the datasheets define no power-up value).
- ASSUMPTION: the P-port input value seen by the preload capture is
  the vector's pad-input field; vectors that drive the ports in
  normal-output mode set the pad field to the expected driven value
  (wired-back convention).
- ASSUMPTION: ACC LOW with SUB HIGH is undefined per the LMA1010
  datasheet ("ACC LOW and SUB HIGH is undefined"); the model applies
  the LOAD-when-ACC-LOW reading (matching the Am29509's Table 2) and
  the directed vectors stay within the defined space.
- NOTE: the Am29L510 CMOS/low-power variants and the bipolar Am29510
  share this functional contract; speed grades only.
- NOTE: the Am29510's own datasheet is a one-page PRELIMINARY chapter;
  the detailed tables come from the LMA1010 datasheet (a functional
  replacement for the Am29510 per its manufacturer).

## Model scope

- Outputs combinational from the accumulator registers (or the
  preload-mode pad state) and the port pins; registers commit on
  positive clock edges per the enables.
- No AC timing; cycle-accurate at the three clock interfaces.
- Three-state pads modeled with the series `*_o`/`*_oe_o` pad-split
  convention (three port groups).
