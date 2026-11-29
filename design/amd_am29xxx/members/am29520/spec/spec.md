# Am29520 digital specification

Primary functional contract: the **HSP9520/HSP9521 datasheet** (Harris
Semiconductor, February 1994, File Number 2811.4; SHA256 in
`../references/README.md`) — "pin for pin compatible replacements for
the AM29520 and AM29521" per its own Description. The AMD 1986
*Am29500 Family Handbook* Am29520/29521 one-page chapter (ADVANCED
INFORMATION, page 133, Order # 03569A) is the bipolar provenance: the
same logic diagram and the prose stating the Am29520-vs-29521
difference and the I=3 NO-OP. The Harris datasheet's Table 1
(Instruction Control) register-flow diagrams are the authoritative
instruction semantics; its Table 2 (Register Select) is the output-mux
contract. No reset pin.

Four 8-bit positive-edge-triggered registers (A1, A2, B1, B2),
operable as a dual 2-level pipeline (A1→A2 and B1→B2) or a single
4-level push-only stack (A1→A2→B1→B2 with D entering A1). One 8-bit
input (D0-D7); the output mux (S1, S0) selects any of the four
registers to the 8-bit three-state Y port, gated by OE (active LOW;
"internal latching or transfer of data is not affected by this pin").

## Instruction control (Table 1; committed at the rising CLK edge)

| I1 I0 | Am29520 | Am29521 |
| --- | --- | --- |
| 0 0 | A1←D, A2←A1, B1←A2, B2←B1 (single 4-level push; both parts) | same |
| 0 1 | B1←D, B2←B1 (B pipeline load-with-move) | B1←D (B2 holds) |
| 1 0 | A1←D, A2←A1 (A pipeline load-with-move) | A1←D (A2 holds) |
| 1 1 | ALL REGISTERS HOLD | ALL REGISTERS HOLD |

The Am29520-vs-29521 difference is exactly the first-level
load-with-move (Am29520) versus overwrite (Am29521) for the I=1/I=2
instructions, per both documents' prose.

## Output mux (Table 2)

| S1 | S0 | Y port |
| --- | --- | --- |
| 0 | 0 | B2 |
| 0 | 1 | B1 |
| 1 | 0 | A2 |
| 1 | 1 | A1 |

Y is the mux output through the OE (active LOW) three-state buffer.

## Assumption ledger

- ASSUMPTION: power-up state modeled as all-zero for every register
  (no reset pin; the datasheets define no power-up value).
- ASSUMPTION: the HSP9520/9521 (CMOS, Feb 1994) is functionally
  identical to the bipolar Am29520/29521; its Table 1/2 flow diagrams
  and pinout are taken as the AMD parts' contract. The AMD one-pager
  prose agrees on every documented point (4-level instruction, I=3
  NO-OP, the '9520-move/'9521-overwrite difference, the multiplexed
  output).
- NOTE: the output mux is combinational from the register outputs —
  the datasheet's register-select timing (Mux Select to Data Out
  tSELD 20 ns) shows Y tracking S0/S1 without a clock edge.
- NOTE: OE only gates the output buffer ("internal latching or
  transfer of data is not affected by this pin").
- NOTE: the '9521 cover in the formal suite asserts that the
  overwrite is observably different from the sibling's move (A1 ≠ B1
  at a B-load edge).

## Model scope

- Registers commit at the rising CLK edge per the instruction decode;
  the Y port is combinational from the selected register (or Z under
  OE) — pad-split `y_o`/`y_oe_o`.
- No AC timing; cycle-accurate at CLK.
- Power-up state modeled as all-zero (ledger).
