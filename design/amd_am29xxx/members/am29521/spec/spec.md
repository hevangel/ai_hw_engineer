# Am29521 digital specification

Primary functional contract: the **HSP9520/HSP9521 datasheet** (Harris
Semiconductor, February 1994, File Number 2811.4; SHA256 in
`../am29520/references/README.md` — this member shares the sibling's
sources). The AMD 1986 *Am29500 Family Handbook* Am29520/29521
one-page chapter (ADVANCED INFORMATION, page 133) is the bipolar
provenance. This member models the **Am29521 overwrite variant**; the
Am29520 move variant is the sibling member. No reset pin.

The datapath is identical to the Am29520 (four 8-bit
positive-edge-triggered registers A1/A2/B1/B2, one 8-bit input, the
two-bit instruction, the Table 2 output mux, OE-gated Y port); the
difference is the first-level load semantics:

## Instruction control (Table 1; committed at the rising CLK edge)

| I1 I0 | Am29521 |
| --- | --- |
| 0 0 | A1←D, A2←A1, B1←A2, B2←B1 (single 4-level push; same as the '9520) |
| 0 1 | B1←D (B2 holds — overwrite) |
| 1 0 | A1←D (A2 holds — overwrite) |
| 1 1 | ALL REGISTERS HOLD |

("In the Am29521 these instructions simply cause the data in the first
level to be overwritten. Transfer of data to the second level is
achieved using the 4-level shift instruction (I=0)." — AMD 1986
one-pager.)

## Output mux (Table 2)

Identical to the Am29520: S1 S0 = 00→B2, 01→B1, 10→A2, 11→A1, gated
by OE (active LOW).

## Assumption ledger

- ASSUMPTION: power-up state modeled as all-zero for every register
  (no reset pin; the datasheets define no power-up value).
- ASSUMPTION: the HSP9521 (CMOS, Feb 1994) is functionally identical
  to the bipolar Am29521; its Table 1 '9521 column (first-level
  overwrite without a move on I=1/I=2) is the authoritative
  instruction semantics, agreeing with the AMD prose.
- NOTE: the output mux is combinational from the register outputs.
- NOTE: OE only gates the output buffer.

## Model scope

- Registers commit at the rising CLK edge per the instruction decode;
  the Y port is combinational from the selected register (or Z under
  OE) — pad-split `y_o`/`y_oe_o`.
- No AC timing; cycle-accurate at CLK.
- Power-up state modeled as all-zero (ledger).
