# Am29337 digital specification

Primary contract: AMD 1988 *Am29C300/29300 Data Book*, "Am29337 16-Bit
Bounds Checker" (Publication # 08546 Rev B, Amendment /0, Issue Date
June 1987; data book pages 3-104..3-114 = PDF pages 230-241 of
[the bitsavers scan](https://bitsavers.trailing-edge.com/components/amd/bitslice/1988_AMD_32-Bit_Microprogrammable_Products_Am29C300_29300_Data_Book.pdf)).
Tables 1/2, the block diagram and the timing waveforms were verified
against 200-dpi page renders (`work/am29xxx_refs/b37p*.png`); the OCR
text garbles the tables. Gate count 250, die 117 x 143 mil —
informational. No reset pin.

Two 16-bit limit registers (lower L, upper U) loaded from the D bus on
CP rising edges, and two comparators that qualify the D-bus input
against the stored limits — signed (two's complement) when SIGNED is
HIGH, unsigned when LOW. Outputs CO_L, CO_U and OOB are combinational
functions of the D input, the limit registers, the cascade carry
inputs and SIGNED (D-to-output 21 ns, CP-to-output 22 ns).

## Limit registers

ENL/ENU are **active-HIGH** load enables: a register captures the D bus
at the CP LOW-to-HIGH transition when its enable is HIGH, and holds
when LOW. Evidence: the "Loading the Limit Registers" waveform
(WF023040) raises ENL-ENU before the CP edge (setup tS1 = 12 ns) and
drops it after (hold tH1 = 0 ns), with D valid across the edge (setup
tS0 = 12 ns, hold tH0 = 2 ns); the pin-description prose gives no
polarity.

## Carry semantics (Table 1 — verbatim from the render)

CO_L chains the overall "above the lower bound" predicate; CO_U chains
"below the upper bound". The carry relaxes the strict comparison to a
non-strict one (equality propagation from lower slices):

| CI_L | CI_U | CO_L | CO_U |
| --- | --- | --- | --- |
| 0 | 0 | L < D | D < U |
| 0 | 1 | L < D | D ≤ U |
| 1 | 0 | L ≤ D | D < U |
| 1 | 1 | L ≤ D | D ≤ U |

D = the 16-bit D-bus input; L/U = the limit registers. The comparisons
are signed or unsigned per SIGNED. With CI_L = 1 (a lower slice
already established L < D), this slice contributes CO_L = (L ≤ D); the
cascade therefore computes the correct overall L < D when the MSB
slice's CO_L is taken as the overall result. CO_U chains D < U
symmetrically (CI_U = 1 relaxes D < U to D ≤ U for slices above the
point where a lower slice established D > U).

## Regions (Table 2 — verbatim from the render)

OOB = ¬(CO_L · CO_U) — the block diagram drives it from a NAND of the
two comparator results. The sixteen Table 2 rows give, for each
(CI_L, CI_U) group, the overall region that each (CO_L, CO_U) output
pair represents; (0, 0) is listed as an "Impossible Combination" for a
well-formed L < U window and flags OOB (reachable only when the loaded
limits are equal and D matches both).

| CI_L | CI_U | CO_L=0,CO_U=1 | CO_L=1,CO_U=0 | CO_L=1,CO_U=1 |
| --- | --- | --- | --- | --- |
| 0 | 0 | OOB=1: D ≤ L | OOB=1: U ≤ D | OOB=0: L < D < U |
| 0 | 1 | OOB=1: D ≤ L | OOB=1: U < D | OOB=0: L < D ≤ U |
| 1 | 0 | OOB=1: D < L | OOB=1: U ≤ D | OOB=0: L ≤ D < U |
| 1 | 1 | OOB=1: D < L | OOB=1: U < D | OOB=0: L ≤ D ≤ U |

## Cascading (Figure 1)

Comparison of words longer than 16 bits chains slices from the least
significant slice: its CI_L/CI_U are the overall chain inputs (0 for
the pure per-slice compare), and its CO_L/CO_U feed the next slice's
CI_L/CI_U; the most significant slice's CO_L/CO_U/OOB are the overall
outputs. The LSB slice runs with SIGNED tied LOW (magnitude compare of
the low slices); the MSB slice's SIGNED input selects the signed or
unsigned interpretation of the whole word. Figure 1 also documents the
reverse chaining (comparison starting from the most significant
slice), with the LSB slice presenting the overall outputs.

## Assumption ledger

- ASSUMPTION: the functional prose defines OOB as "COL' · COU"
  (OCR-lost overbar), which contradicts Table 2's region rows; Table 2
  and the block diagram's NAND gate govern: OOB = ¬(CO_L · CO_U). The
  prose and Table 2 agree on the in-bounds region L < D < U.
- ASSUMPTION: ENL/ENU are active-HIGH load enables per the WF023040
  waveform (EN high across the sampled CP edge, with EN setup/hold
  specs against CP); the prose does not state the polarity.
- ASSUMPTION: power-up state modeled as all-zero for both limit
  registers (no reset pin; the datasheet defines no power-up value).
- ASSUMPTION: the signed/unsigned selection applies to the whole
  cascaded word through the MSB slice's SIGNED input while the low
  slices compare magnitudes with SIGNED tied LOW, per the Cascading
  prose; the per-slice model verifies the slice contract, and the
  oracle check-table verifies the two-slice cascade against true
  32-bit comparisons (Figure 1 wiring, not board behavior).
- Electrical timing (propagation, setup/hold, drive currents) is
  outside the logical contract; the values are recorded in the
  transcription.

## Model scope

- Outputs combinational from D, CI, SIGNED and the stored limits;
  registers commit on CP rising edges with the active-HIGH enables.
- No AC timing; cycle-accurate at CP. Power-up all-zero (ledger).
