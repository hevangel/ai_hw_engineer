# Am29325 digital specification

Primary contract: the Am29325 datasheet in the AMD 1988 *Am29C300/29300
Data Book* (pages 4-24 through 4-56; SHA256s in `../references/README.md`),
which carries the full functional description, Tables 1-5, Figures 1-19,
Appendices A (IEEE-mode differences), B (DEC/VAX differences) and C
(Newton-Raphson division). Supplemental contract: the 1985 *Am29300 Family
Handbook* Am29325 advanced-information datasheet (family provenance). The
Am29C325 CMOS derivative shares this contract.

A 32-bit floating-point processor: two registered input buses (R, S), one
registered output bus (F), each with an independent active-low clock enable
(ENR/ENS/ENF) and feedthrough controls (FT0 makes R/S transparent, FT1
makes F and the flag register transparent); an eight-operation floating-point
ALU; six status flags (INVALID, INEXACT, NAN, OVERFLOW, UNDERFLOW, ZERO)
registered with F; and three I/O datapath modes. There is no reset pin;
the model defines an all-zero power-up state (ledger).

## Operation select (I2..I0, Table 1)

| I2 I1 I0 | Operation | F |
| --- | --- | --- |
| 000 | R PLUS S | R + S |
| 001 | R MINUS S | R − S |
| 010 | R TIMES S | R × S |
| 011 | 2 MINUS S | 2 − S (R unused) |
| 100 | INT-TO-FP | fp(R as 32-bit two's-complement integer) |
| 101 | FP-TO-INT | int(R as floating-point) |
| 110 | IEEE-TO-DEC | DEC(R) = R interpreted IEEE |
| 111 | DEC-TO-IEEE | IEEE(R) = R interpreted DEC |

The IEEE-TO-DEC and DEC-TO-IEEE operations work identically in either
IEEE/DEC mode. Rounding never affects the conversions.

## Formats

- **IEEE** (IEEE/DEC high): sign, 8-bit biased exponent (bias 127), 23-bit
  fraction, value = (−1)^s · 2^(e−127) · 1.f. e=0/f=0 → ±0; e=0/f≠0 →
  denormal (the ALU treats a denormal input as a zero of the same sign and
  flushes a rounded result < 2^−126 to a signed zero — no gradual
  underflow, Appendix A); e=255/f=0 → ±∞; e=255/f≠0 → NAN (signalling:
  fraction bit 22 = 1; quiet: bit 22 = 0 with at least one of bits 21-0
  set, Figure 7).
- **DEC** (IEEE/DEC low): sign, 8-bit biased exponent (bias 128), 23-bit
  fraction, value = (−1)^s · 2^(e−128) · .1f. e=0/s=0 → zero (always +0);
  e=0/s=1 → DEC-reserved operand. No denormals, no infinities.
- **Integer** (both modes): 32-bit two's complement.

## ALU port structure

ALU R port = register R (the R bus when FT0 = 1). ALU S port = register S,
or register F when I3 = 1 (Table 2). Register R's input = the R bus, or the
ALU F port when I4 = 1. With FT0 = 1, I4 must be kept low (registers
transparent, R tracks the bus); with FT1 = 1, I3 must be kept low. The F
register and the flag register both clock on CLK (ENF gates F) and are
transparent when FT1 = 1. The F bus is three-stated when OE is high.

## I/O modes (Table 3)

| S16/32 | ONEBUS | Mode |
| --- | --- | --- |
| 0 | 0 | 32-bit, two-input-bus: R ← R bus, S ← S bus at each rising edge |
| 0 | 1 | 32-bit, single-input-bus: the S operand is captured from the (tied) input bus into a holding register on the HIGH-to-LOW CLK transition and transferred to register S on the LOW-to-HIGH transition; R is clocked from the bus on the rising edge. FT0 must be low |
| 1 | 0 | 16-bit, two-input-bus: the 16 LSBs of each operand are captured into holding registers on the HIGH-to-LOW transition; on the rising edge the MSBs are clocked in and the held LSBs are transferred. The F bus presents F[15:0] while CLK is high and F[31:16] while CLK is low. FT0 must be low; I4 changes only while CLK is high |
| 1 | 1 | Illegal selection |

## Rounding (Table 5: RND1 RND0 = 00 nearest, 01 toward −∞, 10 toward +∞, 11 toward 0)

Applied to the infinitely precise result when it does not fit the
destination format; per the manual's Figures 9-16 examples. IEEE
round-to-nearest ties go to the value with an LSB of zero; **DEC
round-to-nearest ties go to the value with the larger magnitude** (the one
DEC-specific rounding difference). Integer destination rounds under the
same four modes.

## Exceptions and flags (IEEE mode)

- **Invalid** (Table 4): R PLUS S (+∞)+(−∞) / (−∞)+(+∞); R MINUS S
  (+∞)−(+∞) / (−∞)−(−∞) (projective mode only — affine mode outputs the
  R operand's infinity, see ledger); R TIMES S (±0)×(±∞) (both modes);
  any input a signalling NAN (fraction bit 22 = 1); FP-TO-INT of a
  signalling or quiet NAN, or of a value with rounded magnitude > 2^31−1
  or < −2^31. Final result: quiet NAN **7FA00000** (input NANs instead
  quiet the R-port NAN, below). With INVALID high: OVERFLOW, UNDERFLOW,
  ZERO and INEXACT are low; NAN is high.
- **Input NAN handling**: an input NAN is quieted by forcing fraction
  bit 22 low and bit 21 high; two NAN inputs select the R port's NAN; the
  final NAN's sign is 0 (manual examples: 7FC12345 → 7FA12345;
  FFF11111 → 7FB11111; FF800001 → 7FA00001). A signalling NAN input also
  sets INVALID.
- **Overflow**: rounded magnitude ≥ 2^128 (IEEE) / ≥ 2^127 (DEC) →
  ±∞ (IEEE) / DEC-reserved 80000000 (DEC); OVERFLOW + INEXACT high (DEC
  adds NAN). Integer overflow (FP-TO-INT) → 7FA00000 (IEEE) / 80000000
  (DEC) with INVALID + NAN only — OVERFLOW and INEXACT stay low.
- **Underflow**: rounded magnitude in 0 < |r| < 2^−126 (IEEE) / < 2^−128
  (DEC) → signed zero (IEEE) / 00000000 (DEC); UNDERFLOW + INEXACT + ZERO.
  Never occurs for an integer destination.
- **Denormal input** (IEEE): treated as a zero of the same sign.
- **Inexact**: final result ≠ infinitely precise result (for R PLUS S, R
  MINUS S, R TIMES S, 2 MINUS S, INT-TO-FP, FP-TO-INT); high whenever
  underflow or overflow is high.
- **Zero**: final result is zero.
- **NAN flag**: final result is a NAN (IEEE) / DEC-reserved operand (DEC).
- DEC input reserved operand → passed through as the final result (the
  R port's when both are reserved); NAN flag high. DEC zero input → the
  operation sees a true zero.
- Infinity inputs (IEEE): valid for R PLUS S/R MINUS S/R TIMES S/2 MINUS S
  except the Table 4 invalid rows; valid-infinity results are presumed
  exact (INEXACT low). 2 MINUS S with S = 2 → −0 in round-toward −∞, +0
  in the other modes.

## Zero-sign rules (IEEE)

+x + (−x) and −x + (+x); +x − (+x) and −x − (−x): the zero sign follows the
rounding mode — 0 (positive) in nearest, toward +∞ and toward 0; negative
in round-toward −∞. +0 − (−0) → +0; −0 − (+0) → −0. +0 + (+0) → +0;
−0 + (−0) → −0. Multiplication zero results take the XOR of the operand
signs.

## Model scope

- All three I/O modes are modeled at the register level: the S/R holding
  registers capture on the falling CLK edge and transfer on the rising
  edge; the 16-bit F-bus LSB/MSB mux follows the CLK level.
- Flags and F are registered, gated by ENF for F, transparent under FT1;
  R/S are gated by ENR/ENS and transparent under FT0.
- No AC timing; cycle-accurate at the CLK interface with half-cycle
  (falling-edge) holding-register behavior.
- Power-up state modeled as all-zero (no reset pin; bring-up by loading
  registers — ledger).

## Assumption ledger

- ASSUMPTION: power-up state modeled as all-zero (no reset pin; the
  datasheet defines no power-up value).
- ASSUMPTION: NAN classification follows Figure 7 — signalling ⟺ fraction
  bit 22 = 1; quiet ⟺ bit 22 = 0 with at least one of bits 21-0 set. The
  Example 2 text labels 7FC22222 "quiet" although its bit 22 is 1; the
  example's checked outcomes (R-port NAN selection, INVALID from the other
  operand being signalling) are consistent with the bit-22 rule under
  either label, so the figure rule is implemented.
- ASSUMPTION: the Table 4 affine-mode column (partially garbled OCR) is
  read as: the R PLUS S/R MINUS S infinity-conflict rows output the **R
  operand's signed infinity** in affine mode (R wins), while the
  projective column unambiguously outputs quiet NAN 7FA00000 with INVALID
  + NAN. Only the projective behavior is exercised by checked vectors
  beyond the R-wins reading.
- ASSUMPTION: the ALU's infinitely precise arithmetic is exact
  (unbounded integer/rational math in the oracle; the RTL computes via
  exact operand expansion), so INEXACT is derived by comparing the final
  result against that exact value, as the manual defines it.
- ASSUMPTION: with FT0 = 1 the register R input mux is held at the R bus
  (I4 must be kept low per the datasheet); the model ignores I4 when FT0
  = 1 rather than modeling an unspecified interaction. Same for I3 under
  FT1 = 1 (ALU S port = register S).
- ASSUMPTION: the flag register has no clock-enable input; it updates
  every rising edge from the live ALU status and is transparent when
  FT1 = 1 (the datasheet ties its timing to register F, which is gated by
  ENF; the model updates the flags unconditionally on the edge).
- ASSUMPTION: the 16-bit illegal mode selection (S16/32 = ONEBUS = 1) is
  not modeled; harnesses never drive it.
- ASSUMPTION: the status flags reflect the most recent operation (no
  IEEE-style sticky accumulation) per Appendix A "Resetting of Flags".
