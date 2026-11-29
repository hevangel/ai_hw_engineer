# Am29501(A/A) digital specification

Primary contract: the Am29501A datasheet, AMD publication 03564 Rev B
(Amendment /0, Issue Date May 1987; © 1987 AMD) — transcribed into
`work/am29xxx_refs/ds29501a.txt` from the page renders of the scanned
PDF (SHA256 in `../references/README.md`). Family provenance: the 1986
*Am29500 Family Handbook* page 129 carries the Am29501A as ADVANCED
INFORMATION and identifies it as a "speed improved version of the
Am29501"; its Chapter 4 array-processor design drives four Am29501s
(REAL LSB/MSB, IMAG LSB/MSB) cascaded through CIN/PG. No separate
original-Am29501 datasheet exists in the bound sources, so the
A-revision datasheet is the implemented contract for both issue #182
(Am29501) and issue #231 (29501A revision).

An 8-bit Byte-Slice(TM) register-ALU for pipelined array/DSP systems:
a six-register (A1-A3, B1-B3) pipeline register file, an 8-bit ALU with
full internal carry lookahead, and three byte-wide I/O ports (DIO and
MIO bidirectional, MI input). The part is controlled by 29 direct
microcode bits (I0-I28) with no instruction encoding: every bit drives
a multiplexer or the ALU directly, so all operation combinations are
available every cycle and multiple simultaneous data moves are legal.
Single 5 V TTL; plug-in compatible with the Am29501. No reset pin.

## Instruction bits (I0-I28, all direct selects)

| Bits | Function |
| --- | --- |
| I3, I2, I0 | DIO output select (Table 1) — I0 HIGH disables the DIO driver |
| I6, I5, I4, I1 | MIO output select (Table 2) — I1 HIGH disables the MIO driver |
| I8, I7 | A1 source (Table 3) |
| I10, I9 | A2 source (Table 4) |
| I12, I11 | A3 source (Table 5) |
| I14, I13 | B1 source (Table 6) |
| I16, I15 | B2 source (Table 7) |
| I18, I17 | B3 source (Table 8) |
| I22, I21, I20, I19 | ALU operating instruction (Table 9) |
| I25, I24, I23 | ALU R operand (Table 10) |
| I28, I27, I26 | ALU S operand (Table 11) |

## Output-port muxes (Tables 1-2)

- DIO output (three-state): source = A2 / A3 / B2 / B3 per (I3, I2) as
  00/01/10/11; I0 = 1 three-states the port. (L=0, H=1; "X X H"
  disables regardless of I3/I2.)
- MIO output (three-state): source = A1 / A2 / A3 / B1 / B2 / B3 / ALU
  / DI per (I6, I5, I4) = 000/001/010/011/100/101/110/111; I1 = 1
  three-states the port. DI is the DIO port's input value (the DIO
  pad input), so the two ports can pass data without touching the
  register file or ALU.

## Register-file sources (Tables 3-8; clocked on CP LOW-to-HIGH)

| Register | Source 00 | Source 01 | Source 10 | Source 11 |
| --- | --- | --- | --- | --- |
| A1 (I8, I7) | MSP (MI) | DI (DIO) | B3 | A1 hold |
| A2 (I10, I9) | LSP (MIO) | ALU | A1 | A2 hold |
| A3 (I12, I11) | MSP (MI) | ALU | A2 | A3 hold |
| B1 (I14, I13) | MSP (MI) | DI (DIO) | A3 | B1 hold |
| B2 (I16, I15) | LSP (MIO) | ALU | B1 | B2 hold |
| B3 (I18, I17) | MSP (MI) | ALU | B2 | B3 hold |

MSP is the MI port's input value (multiplier most-significant byte);
LSP is the MIO port's input value (multiplier least-significant byte).
Programming every register to its "preceding" register (A1 from B3,
A2 from A1, A3 from A2, B1 from A3, B2 from B1, B3 from B2) forms the
datasheet's pipelined ring. The ALU result is steered to A2, A3, B2,
B3 and the MIO port; DIO inputs enter at A1/B1; MI and MIO inputs
enter at the registers listed above. All six loads are independent and
simultaneous.

## ALU (Table 9)

Operand R (Table 10, I25-I23): A1/A2/A3/B1/B2/B3/SE_IN/ZERO — the two
top codes drive the R operand with the sign-extend input bussed to all
eight bits, or with arithmetic zero (all LOW). Operand S (Table 11,
I28-I26): A1/A2/A3/B1/B2/B3/MSP/LSP — the top codes select the MI and
MIO port input bytes. Note: the page-7 prose swaps the R and S
descriptions ("R can be ... MI or MIO", "S can be ... ZERO or SE_IN");
the Control Input Function Tables (and the register/port structure)
are authoritative — ledger.

Carry modes (I20, I19):

| Mode | COUT | P (active LOW) | G (active LOW) |
| --- | --- | --- | --- |
| 00 Normal Operating Mode | internal carry | internal P | internal G |
| 01 Inhibit Carry Mode | L | H | H |
| 10 Force Carry Mode | H | internal P | L |
| 11 Logic Operations | L | H | H |

Operations (I22, I21) within each mode:

| (I22, I21) | Arithmetic (modes 00/01/10) | Logic (mode 11) |
| --- | --- | --- |
| 00 | R + S + CIN | R XOR S |
| 01 | R − S − CIN | R AND S |
| 10 | R + CIN | not R |
| 11 | −R + S − CIN | R OR S |

- Normal mode COUT is the operation's internal carry and P/G are the
  internal carry generate/propagate outputs, for ripple (COUT → CIN)
  or Am2902A lookahead expansion. Inhibit mode forces COUT low and
  P/G high to de-cascade; force mode always asserts COUT and generate
  (G = L) for two's-complement multi-precision and 16-bit expansion.
- The input carry is a **true borrow**: CIN is programmed LOW
  (inactive) for both addition and subtraction; in R − S − CIN and
  −R + S − CIN a HIGH CIN borrows one. All three carry modes treat
  CIN the same way.
- Logic operations treat carries as inactive (COUT = L, P = H,
  G = H per Table 9's starred values).

## Status outputs

- **COUT**: per the carry-mode table above.
- **OVR**: Exclusive-OR of the carry into and the carry out of the
  ALU's most-significant bit — the two's-complement overflow test for
  the most-significant slice of an expanded word.
- **P, G** (active LOW): Am2902A carry-lookahead pair per the carry
  mode table.
- **SE_OUT**: the most-significant bit of the ALU S operand
  (combinational), for multi-precision sign extension.
- **ZERO**: open-collector output, HIGH when all eight ALU output bits
  are LOW (combinational).

## Model scope

- All 29 instruction bits are honored combinationally; registers
  commit on CP rising edges with their selected sources.
- Ports: DIO/MIO are modeled with the series pad-split convention
  (`*_i` pad inputs, `*_o`/`*_oe_o` driven value and output enable);
  the pad inputs are always readable as DI/LSP regardless of the
  output-enable state.
- No AC timing; cycle-accurate at CP with the datasheet's
  setup/hold/clock-to-out numbers recorded but not modeled.
- Power-up state modeled as all-zero (no reset pin; ledger).
- Gate count 850, die .211" x .159" — informational only.

## Assumption ledger

- ASSUMPTION: power-up state modeled as all-zero (no reset pin; the
  datasheet defines no power-up value).
- ASSUMPTION: normal-mode P/G pin values are the classic Am2902-style
  active-LOW lookahead pair, P = ~(R | S) and G = ~(R & S) computed on
  the ALU's effective adder operands (for subtraction the adder sees
  the complemented operand and the complemented carry: R − S − CIN is
  realized as R + ~S + ~CIN). The datasheet defines P/G only as
  "outputs of the internal ALU" with their mode-table overrides
  (inhibit H/H, force P/L); the classic pair is the standard circuit
  reading and only affects the P/G pin values, never the data flow.
- ASSUMPTION: OVR during Logic Operations is LOW (both involved carries
  are inactive per Table 9's starred values).
- ASSUMPTION: ZERO is a combinational function of the current ALU
  result (HIGH if all eight bits are LOW); the open-collector
  behavior is left to the pad (series convention).
- NOTE (source inconsistency): the page-7 functional text swaps the R
  and S operand descriptions relative to Control Input Function Tables
  10/11 ("Operand R can be ... MI or MIO", "Operand S can be ...
  ZERO, or a sign extend input"); the tables — which agree with the
  block diagram's S SOURCE MUX (MSP/LSP inputs) and the sign-extend/
  zero R-specials — are implemented.
- NOTE: the DIP pinout pairs adjacent pins for DIO bits (DIO0 on pins
  9-10, DIO1 on 11-12, ...); packaging only — the logical model is
  pin-order independent.
- NOTE: the Am29501A is documented as a speed-improved, plug-in
  compatible version of the Am29501 (1986 handbook p. 129); no
  function-level A-specific behavior is documented, so one model
  covers issue #182's Am29501 and issue #231's Am29501A, with the May
  1987 datasheet as the contract of record.
