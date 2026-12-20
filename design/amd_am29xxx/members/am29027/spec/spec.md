# Am29027 digital specification

Primary contract: the **Am29027 datasheet**, Publication # 09114 Rev. C
Amendment /0, October 1989, in the 1990 *29K Family Data Book* (SHA256
in `../references/README.md`; PDF pages 117-189 of the archive copy,
rendered `a27p117..190.png`, text extracted `am29027_ds.txt` in the
ignored `work/am29xxx_refs/`). The chip is a high-speed floating-point
arithmetic accelerator that connects directly to the Am29000 processor
buses. Single CMOS clock (SYSCLK-derived), asynchronous RESET, no
other reset pin.

## Interfaces

Direct Am29000 connection (datasheet Figure 2):

- **R31-R0, I31-I0, F31-F0** connect to the Am29000 data bus D31-00;
  **S31-S0** connects to the Am29000 address bus A31-A0. A 32-bit
  instruction, two 32-bit operands, or one 64-bit operand can be
  transferred in a single clock; a 32-bit result returns in a single
  clock.
- **Transaction request inputs** (synchronous): R/W, OPT2-OPT0,
  DREQT1, DREQT0, DREQ, BINV.
- **Transaction status outputs** (three-state): CDA, DRDY, DERR;
  plus EXCP (three-state, optional trap line).
- **OE** (asynchronous input, test): High forces every output except
  MSERR to high impedance and disables the master/slave comparison.
- **SLAVE** (synchronous input): Low selects Slave mode — all outputs
  except MSERR go high impedance. High selects Master mode.
- **MSERR** (output, never three-stated): master/slave comparator
  result (see Model scope).
- **CLK**, **RESET** (asynchronous, active-Low).

## Transaction protocol

A transaction request is recognized at a rising CLK edge only when
**DREQT1=High, BINV=High, DREQ=Low** (Table 1, page 1-133). R/W and
OPT2-OPT0 select among 13 requests:

| R/W | OPT2 OPT1 OPT0 | Request |
| --- | --- | --- |
| 0 | 000 | Write Operand R |
| 0 | 001 | Write Operand S |
| 0 | 010 | Write Operands R, S |
| 0 | 011 | Write Mode |
| 0 | 100 | Write Status |
| 0 | 101 | Write RF Precisions |
| 0 | 110 | Write Instruction |
| 0 | 111 | Advance Temp Registers |
| 1 | 000 | Read Result MSBs |
| 1 | 001 | Read Result LSBs |
| 1 | 010 | Read Flags |
| 1 | 011 | Read Status |
| 1 | 100 | Save State |

DREQT0 modifies execution: on operand/instruction write requests it
starts an operation (the accompanying data is written directly to the
working registers R/S/instruction register, and the temp contents are
transferred to the working registers); on result/status/flag reads it
suppresses DERR; on write status it retimes the current operation
(flow-through) or invalidates the ALU pipeline (pipeline mode).

### Write transactions (with operation in progress per next-clock-cycle)

Write Operand R: 64-bit operand, MSB half on bus R, LSB half on bus S.

| DREQT0 | op in progress next cycle | data written to | R-Temp valid | OPP |
| --- | --- | --- | --- | --- |
| No | X | R-Temp | Set | Unchanged |
| Yes | No | R-Temp, R | Reset | Reset |
| Yes | Yes | R-Temp | Set | Set |

Write Operand S: same table with S-Temp/SVA.

Write Operands R, S: two 32-bit operands; R-bus word to R/R-Temp,
S-bus word to S/S-Temp, each written to **both halves** of the target
register.

| DREQT0 | op in progress | data written | valid bits | OPP |
| --- | --- | --- | --- | --- |
| No | X | R-Temp, S-Temp | Set, Set | Unchanged |
| Yes | No | R-Temp, S-Temp | Reset, Reset | Reset |
| Yes | Yes | R, S, R-Temp, S-Temp | Set, Set | Set |

Write Mode: 64-bit word; LSB half on bus R, MSB half on bus S.
DREQT0 don't care. Mode changes take effect immediately.

Write Status: 32-bit word on bus R. With DREQT0 asserted:
flow-through — retime the operation currently described by the
instruction register (results not written to status/register file);
pipeline — invalidate the ALU pipeline.

Write RF Precisions: 32-bit word on bus R (RF7-RF0 precision bits;
ARL bits 31-24 read-only; reserved bits 23-8 must be 0).

Write Instruction: 32-bit instruction from bus I. Same
DREQT0/in-progress table shape as Write Operand R (I-Temp/instruction
register, IVA/OPP).

Advance Temp Registers: R-Temp→R, S-Temp→S, I-Temp→instruction
register. Used in state restoration.

### Read transactions

The Am29027 places data on F and asserts DRDY (DERR may also assert
if an unmasked exception exists; DREQT0 suppresses DERR for reads).
Reads made while the requested result is not yet available are held
off (DRDY/DERR inactive) until it is.

- Read Result MSBs: 32 MSBs of Register F on F.
- Read Result LSBs: 32 LSBs of F on F this cycle, MSBs the next
  request; must be followed by Read Result MSBs (which then responds
  in a single cycle).
- Read Flags: flag register; F31-F7 Low.
- Read Status: status register; F31-F11 Low.
- Save State: a 30-request sequence (order below). Sequence restarts
  after any non-Save-State request. Error reporting suppressed.

Save State order: 1 Instruction, 2 I-Temp, 3 R LSBs, 4 R MSBs,
5 S LSBs, 6 S MSBs, 7 R-Temp LSBs, 8 R-Temp MSBs, 9 S-Temp LSBs,
10 S-Temp MSBs, 11 Status, 12 Precision, 13-28 RF0 LSBs/MSBs … RF7
LSBs/MSBs, 29 Mode LSBs, 30 Mode MSBs. (Saving alters the contents of
the instruction register and Registers R and S per the datasheet
note; the mechanism is the save-state read sequencing itself.)

### Status responses

- **CDA** (writes only): normally active-Low. Goes High when an
  operation is in progress and a completely specified pending
  operation waits in the temps, or when halted (HE mode). Write
  mode/status/RF-precisions/advance-temp requests complete in one
  cycle regardless (CDA temporarily asserted the cycle after the
  request). Halted accelerator answers data-writing requests with
  DERR one cycle after the request, target registers unchanged.
- **DRDY** (reads only): data available on F. Minimum one cycle after
  the request except Read-LSBs→Read-MSBs back-to-back.
- **DERR**: unmasked exception present. Writes (operand R/S, operands
  R,S, instruction) get DERR only if HE mode enabled; reads get DERR
  unless DREQT0 suppresses; write mode/status/precisions,
  advance-temp and save state never get DERR.
- **EXCP**: Low when an unmasked exception exists and mode bit EX is
  High; forced High otherwise.

## Register model

Thirteen 64-bit operand registers: R, S, R-Temp, S-Temp, F, RF7-RF0.
FP values: sign in bit 63, single precision uses the 32 MSBs (LSBs
don't care). Integers: LSB-aligned, single precision uses 32 LSBs
(MSBs don't care). 32-bit I and I-Temp instruction registers.

### Mode register (64-bit, Figure 3)

| Bits | Field | Meaning |
| --- | --- | --- |
| 63-47 | — | Reserved, must be 0 |
| 46 | EX | EXCP enable |
| 45 | HE | Halt on error |
| 44 | AD | Advance DRDY one cycle in flow-through mode |
| 43-40 | MVTC | MOVE P timer count (3-15) |
| 39-36 | MATC | (P×Q)+T timer count (3-15) |
| 35-32 | PLTC | Generic timer count (3-15 flow, 2-15 pipeline) |
| 31-28, 21, 10, 19-17 | — | Reserved, must be 0 |
| 27..22 | ZMSK, XMSK, UMSK, VMSK, RMSK, IMSK | Exception masks (High = masked) |
| 20 | PL | Pipeline mode select |
| 16-14 | RMS | 000 nearest-IEEE, 001 −inf, 010 +inf, 011 zero, 100 nearest-DEC, 101 away-from-zero, 11X illegal |
| 13-12 | MF | Integer multiply output: 00 LSBs, 01 LSBs format-adjusted (left shift 1), 10 MSBs, 11 MSBs format-adjusted |
| 11 | MS | Integer multiply signed (High) / unsigned |
| 9 | BU | IBM underflow: biased exponent +128 normalized result vs true zero |
| 8 | BS | IBM significance: exponent-unchanged zero vs true zero |
| 7 | SU | IEEE sudden underflow: denormal results replaced by signed zero |
| 6 | TRP | IEEE trapped operation (SU/SAT ignored; underflow exponent +192/+1536; overflow exponent −192/−1536) |
| 5 | AP | IEEE affine (∞±∞ of like sign OK) / projective (invalid) |
| 4 | SAT | Saturate overflow to largest finite same-sign value |
| 3-2 | AFF | Alternate FP format (00 IEEE, 01 DEC F/D, 10 DEC F/G, 11 IBM) |
| 1-0 | PFF | Primary FP format (same encoding) |

### Status register (32-bit, Figure 4; all cleared by reset)

bit 10 OPP (operation pending), 9 IVA (I-Temp valid), 8 SVA,
7 RVA, 6 ES (exception status = any unmasked exception in bits 0-5),
5 ZEX, 4 XEX, 3 UEX, 2 VEX, 1 REX, 0 IEX. Exception bits latch until
cleared by the Am29000 (write status) or reset. Mode masks do not
prevent latching, only ES/DERR/EXCP reporting.

### Flag register (Figure 5)

7 operation-dependent flags FL6-FL0 in bits 6-0, per Table 11
(transcribed in full below). Transparent in flow-through mode.

Table 11 (flag placement; dash = Low):

| Format | Operation | CO | F6 | F5 | F4 | F3 | F2 | F1 | F0 |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| IEEE | F'=P' | 00000 | S | Z | X | U | V | R | I |
| IEEE | F'=P'+T' | 00001 | S | Z | X | U | V | R | I |
| IEEE | F'=P'×Q' | 00010 | S | Z | X | U | V | R | I |
| IEEE | Compare P,T | 00011 | S | = | > | < | # | R | I |
| IEEE | Maximum P,T | 00100 | S | Z | – | W | – | R | I |
| IEEE | Minimum P,T | 00101 | S | Z | – | W | – | R | I |
| IEEE | Convert T to Integer | 00110 | S | Z | X | – | V | R | I |
| IEEE | Scale T to Integer | 00111 | S | Z | X | – | V | R | I |
| IEEE | F'=(P'×Q')+T' | 01000 | S | Z | X | U | V | R | I |
| IEEE | Round T to Integral Value | 01001 | S | Z | X | – | V | R | I |
| IEEE | Reciprocal Seed of P | 01010 | S | Z | – | U | V | R | I |
| IEEE | Convert T to Alt Format | 01011 | S | Z | X | U | V | R | I |
| IEEE | Convert T from Alt Format | 01100 | S | Z | X | U | V | R | I |
| DEC D | F'=P' | 00000 | S | Z | X | U | V | R | – |
| DEC D | F'=P'+T' | 00001 | S | Z | X | U | V | R | – |
| DEC D | F'=P'×Q' | 00010 | S | Z | X | U | V | R | – |
| DEC D | Compare P,T | 00011 | S | = | > | < | # | R | – |
| DEC D | Maximum P,T | 00100 | S | Z | – | W | – | R | – |
| DEC D | Minimum P,T | 00101 | S | Z | – | W | – | R | – |
| DEC D | Convert T to Integer | 00110 | S | Z | X | – | V | R | I |
| DEC D | Scale T to Integer | 00111 | S | Z | X | – | V | R | I |
| DEC D | F'=(P'×Q')+T' | 01000 | S | Z | X | U | V | R | – |
| DEC D | Round T to Integral Value | 01001 | S | Z | X | – | V | R | – |
| DEC D | Reciprocal Seed of P | 01010 | S | Z | – | U | V | R | I |
| DEC D | Convert T to Alt Format | 01011 | S | Z | X | U | V | R | I |
| DEC D | Convert T from Alt Format | 01100 | S | Z | X | U | V | R | I |
| DEC G | same 13 rows as DEC D | | | | | | | | |
| IBM | F'=P' | 00000 | S | Z | X | – | V | – | – |
| IBM | F'=P'+T' | 00001 | S | Z | X | U | V | – | – |
| IBM | F'=P'×Q' | 00010 | S | Z | X | U | V | – | – |
| IBM | Compare P,T | 00011 | S | = | > | < | – | – | – |
| IBM | Maximum P,T | 00100 | S | Z | – | W | – | – | – |
| IBM | Minimum P,T | 00101 | S | Z | – | W | – | – | – |
| IBM | Convert T to Integer | 00110 | S | Z | X | – | V | – | – |
| IBM | Scale T to Integer | 00111 | S | Z | X | – | V | – | – |
| IBM | F'=(P'×Q')+T' | 01000 | S | Z | X | U | V | – | – |
| IBM | Round T to Integral Value | 01001 | S | Z | X | – | V | – | – |
| IBM | Reciprocal Seed of P | 01010 | S | Z | – | – | V | – | I |
| IBM | Convert T to Alt Format | 01011 | S | Z | X | U | V | R | – |
| IBM | Convert T from Alt Format | 01100 | S | Z | X | U | V | R | I |
| Integer | F=P | 00000 | S | Z | – | – | V | – | – |
| Integer | F=P+T | 00001 | S | Z | – | – | V | – | C |
| Integer | F=P×Q | 00010 | S | Z | – | – | V | – | – |
| Integer | Compare P,T | 00011 | S | = | > | < | V | – | C |
| Integer | Maximum P,T | 00100 | S | Z | – | W | – | – | – |
| Integer | Minimum P,T | 00101 | S | Z | – | W | – | – | – |
| Integer | Convert T to FP | 00110 | S | Z | X | – | – | – | – |
| Integer | Scale T to FP | 00111 | S | Z | X | U | V | R | – |
| Integer | F=P OR T | 10000 | S | Z | – | – | – | – | – |
| Integer | F=P AND T | 10001 | S | Z | – | – | – | – | – |
| Integer | F=P XOR T | 10010 | S | Z | – | – | – | – | – |
| Integer | Shift P Logical Q | 10011 | S | Z | – | – | – | – | – |
| Integer | Shift P Arithmetic Q | 10100 | S | Z | – | – | V | – | – |
| Integer | Funnel Shift PT Q | 10101 | S | Z | – | – | – | – | – |
| (both) | MOVE P | 11000 | S | – | – | – | – | – | – |

Status update rule: at operation completion (flow-through) or
operation start (pipeline), each status exception bit updates only if
the operation reports that exception with a flag (mapping flag→bit:
I→IEX, R→REX, V→VEX, U→UEX, X→XEX, Z→ZEX; C/W/=/>/</# never touch
status).

### Precision register (Figure 6)

Bits 7-0: RF7-RF0 precision (High = single). Bits 31-24: ARL
(accelerator release level, read-only). Bits 23-8 reserved (0 when
written).

### Instruction register (Figure 7)

| Bits | Field | Meaning |
| --- | --- | --- |
| 31 | RF | Register file write enable |
| 30-28 | RFS | Register file target RF7-RF0 |
| 27-24 | PMS | P operand mux select |
| 23-20 | QMS | Q operand mux select |
| 19-16 | TMS | T operand mux select |
| 15 | IPR | Input (R/S) precision: High = single |
| 14 | RPR | Result precision: High = single |
| 13-12 | SIP | P sign-change select |
| 11-10 | SIQ | Q sign-change select (and F-sign source with SIF) |
| 9-8 | SIT | T sign-change select |
| 7-6 | SIF | F sign-change select |
| 5 | IF | Integer (High) / floating-point (Low) |
| 4-0 | CO | Core operation |

## ALU

Three 64-bit operand ports P/Q/T through sign-change blocks; 64-bit
core output F' through an output sign-change block (Figure 8).
Operand mux select (Table 7, per port): 0000 Register R, 0001
Register S, 0010 constant 0, 0011 constant 0.5 (FP) / −1 (int),
0100 constant 1, 0101 constant 2, 0110 constant 3, 0111 constant π
(FP) / −2^63 (int), 1000-1111 RF0-RF7. Constants are supplied as
double-precision values in the format selected by PFF (FP ops) or as
64-bit integers (Table 8 hex values):

- IEEE: 0=0000000000000000, 0.5=3FE0000000000000, 1=3FF0000000000000,
  2=4000000000000000, 3=4008000000000000, π=400921FB54442D18
- DEC D: 0, 0.5=4000000000000000, 1=4080000000000000,
  2=4100000000000000, 3=4140000000000000, π=41490FDAA22168C2
- DEC G: 0, 0.5=4000000000000000, 1=4010000000000000,
  2=4020000000000000, 3=4028000000000000, π=402921FB54442D18
- IBM: 0, 0.5=4080000000000000, 1=4110000000000000,
  2=4120000000000000, 3=4130000000000000, π=413243F6A8885A31
- Integer: 0=0, −1=FFFFFFFFFFFFFFFF, 1=1, 2=2, 3=3, −2^63=8000000000000000

Sign-change selects (Tables 3-6): SIP/SIQ/SIT select for each input —
00 keep sign, 01 invert, 10 set 0, 11 set 1. For FP operands this
manipulates the sign bit; for integer operands the equivalent value
operation is performed (01 = two's-complement negate, 10 = absolute
value, 11 = negative of absolute value). The F output block selects
by (SIQ, SIF): for F'=P (FP) IN11=0,IN10=X,IN7=0,IN6=0 → SIGN(F');
F=P (integer) IN11=0,IN7=0,IN6=1 → ¬SIGN(F'); OR IN11=0,IN7=1,IN6=0 → 0;
Maximum P,T IN11=0,IN7=1,IN6=1 → 1; IN11=1,IN10=0 → SIGN(P);
Minimum P,T IN11=1,IN10=1 → SIGN(T); all other base operations use
SIF alone: 00 SIGN(F'), 01 ¬SIGN(F'), 10 → 0, 11 → 1.

### Base operations (Table 2)

Floating-point (IF=0): CO 00000 F'=P; 00001 F'=P'+T'; 00010 F'=P'×Q';
00011 Compare P,T; 00100 Max P,T; 00101 Min P,T; 00110 Convert T to
Integer; 00111 Scale T to Integer by Q; 01000 F'=(P'×Q')+T'; 01001
Round T to Integral Value; 01010 Reciprocal Seed of P; 01011 Convert
T to Alternate F.P. Format; 01100 Convert T from Alternate F.P.
Format.

Integer (IF=1): CO 00000 F=P; 00001 F=P+T; 00010 F=P×Q; 00011
Compare P,T; 00100 Max P,T; 00101 Min P,T; 00110 Convert T to
Floating-Point; 00111 Scale T to Floating-Point by Q; 10000 F=P OR T;
10001 F=P AND T; 10010 F=P XOR T; 10011 Shift P Logical Q Places;
10100 Shift P Arithmetic Q Places; 10101 Funnel Shift PT Logical Q
Places.

Special (IF=X): CO 11000 MOVE P (no exceptions detected or signaled).

Semantics highlights:

- All operations execute in double-precision internally; single
  inputs are converted to double at operation start, single results
  converted from double at operation end. Flags/exceptions pertain to
  source and destination precisions (a single-precision overflow is
  reported even if the double-internal result fits).
- The operands in R and S must have the same precision (IPR);
  register-file operands carry their own precision via the precision
  register. Constants are always double-precision.
- Compare P,T: output = P − T (subtraction result), one comparison
  flag set (>, =, <, #; # only for IEEE/DEC).
- Max/Min select the most positive/negative operand; W flag High =
  T selected.
- Scale T to Integer by Q / Scale T to Floating-Point by Q: unbiased
  exponent of operand Q (a floating-point operand in PFF format) is
  added to T's exponent before conversion (×2^e for IEEE/DEC, ×16^e
  for IBM).
- Integer multiply: 32-bit or 64-bit multiply, signed (MS) or
  unsigned; output MSBs or LSBs per MF, with optional format-adjust
  (left shift by one before selection). Integer OR/AND/XOR
  sign-extend 32-bit inputs to 64 bits first.
- Shifts cannot run in mixed precision; result precision = P
  precision. Shift length: two's-complement value from the LSBs of Q,
  −64..+63 (double) or −32..+31 (single); logical shift fills 0,
  arithmetic shift replicates the MSB on right shift; funnel shift
  forms the triple-width P-T-P arrangement with the result field
  initially aligned to T and logically right-shifts.
- Convert T to Integer: two's-complement result, 32-bit (single) or
  64-bit (double) per RPR. Convert T to/from Alternate: PFF↔AFF.

### Data formats (Appendix A)

- IEEE SP: sign, 8-bit exponent (bias 127), 23-bit fraction; denormals
  supported (gradual underflow); NaN signaling (fraction MSB 0, another
  bit 1) vs quiet (MSB 1); ±∞; e=255,f≠0 reserved; e=0,f≠0 denormal.
- IEEE DP: bias 1023, 52-bit fraction; same special rules.
- DEC F: sign, 8-bit exponent bias 128, 23-bit fraction, hidden bit
  weight 2^-1 (0.1f mantissa, no implicit bit — value = (−1)^s ×
  2^(e−128) × 0.1f); s=1,e=0 is a DEC reserved operand; s=0,e=0 is 0.
- DEC D: same with 55-bit fraction (56-bit mantissa). DEC G: 11-bit
  exponent bias 1024, 52-bit fraction. All stored left-aligned in the
  64-bit register word (bit 63 = sign; the VAX subfield byte-swapping
  is NOT used — the Am29027's arrangement differs from VAX per
  Appendix C Table C1).
- IBM SP: sign, 7-bit exponent bias 64 (base 16), 24-bit fraction
  with weight 2^-1 (value = (−1)^s × 16^(e−64) × 0.f). True zero =
  all fields 0; floating-point zero = fraction 0 with nonzero
  sign/exponent. IBM DP: 56-bit fraction.
- Integer 32/64-bit two's complement (unsigned option for multiply).

### Rounding (Appendix B)

Six modes per RMS (nearest-IEEE ties-to-even, −inf, +inf, zero,
nearest-DEC ties-away, away-from-zero). Any mode may be used with any
format.

### IEEE mode interactions

- TRP (trapped): SU and SAT ignored; underflowed result biased exponent
  +192 (SP) / +1536 (DP) with significand unchanged; overflowed result
  biased exponent −192/−1536, significand unchanged.
- SU (sudden underflow, TRP=0): denormal results replaced by signed
  zero.
- SAT (TRP=0): overflowed results replaced by the largest finite
  same-sign value; otherwise format overflow convention (IEEE: ±∞).
- AP: projective mode makes ∞+(−∞)/∞+∞ (like-sign adds, opposite-sign
  subtracts produce invalid in affine too — affine permits like-sign
  adds and opposite-sign subtracts) invalid.

Wait, precise AP wording (page 1-130): "If AP is High, IEEE addition
or subtraction operations having infinite input operands are performed
in affine mode... In affine mode, it is permissible to add infinities
of like sign or subtract infinities of opposite sign, producing an
infinite result with the appropriate sign. In projective mode these
operations will produce an invalid operation exception."

### IBM specifics (Appendix C, mode bits BU/BS)

- BU (bit 9): for F'=P'+T', Convert T to Alt, Compare P,T, F'=(P'×Q')+T'
  and Scale T to FP — underflowed IBM operations produce a normalized
  result with biased exponent +128 if BU High, else true zero.
- BS (bit 8): for F'=P'+T' and Compare P,T — intermediate results of 0
  produce final zero with biased exponent unchanged if BS High, else
  true zero.
- Additions are always renormalized (no unnormalized results).
- The internal format carries more guard bits than IBM standard —
  results can be more accurate than a standard IBM processor for
  add/compare-based instructions.

## Operation sequencing

### Flow-through mode (PL=0)

Operation starts on the first cycle after a write operand R/S/RS or
write instruction with DREQT0 High when no operation is in progress:
temps transfer to working registers (only temps written as part of
this specification), the accompanying datum is written directly to
its working register, and the operation runs for PLTC cycles
(MATC for F'=(P'×Q')+T', MVTC for MOVE P). At the last cycle the
status exception bits update and the result is written to the
register file/precision register if RF=1. Register F and the flag
register are transparent (flow-through programmer model, Figure 9/15).

Operations already in progress park a new specification in the temps
until completion (with the DREQT0 write tables above: when an
operation is in progress the next cycle, data goes to the temps and
OPP/valid bits set). Reads of results are held off until the (most
recently completely specified) operation completes; a completely
specified pending operation's completion provides the results
(delayed-read semantics — reading returns the newest completed
operation's result).

### Pipeline mode (PL=1)

ALU divided into 2 stages (all ops) or 3 stages (multiply-accumulate,
P/Q enter stage 1, T enters stage 2 — the T source comes from the
*following* instruction's TMS). F and flags non-transparent. At each
operation start, the last stage's output transfers to F/flags/
register file and the status updates; other stages write their
pipeline registers. PLTC = cycles per stage (2-15). The pipe is
"pushed" at operation start. A new operation waits in the temps until
the previous operation completes its first stage. Save state is
disabled in pipeline mode.

Pipeline invalidation (automatic): results are marked invalid (no
status/register file/precision update) when (a) switching from
flow-through to pipeline mode — data in the ALU at switch time is
invalid; (b) a MAC operation is preceded by a non-MAC operation — the
spurious result from the inserted third stage is invalid. Manual
invalidation: write status with DREQT0 (pipeline mode).

## Master/slave and MSERR

Each output has comparison logic between the internal value and the
driven pad value; MSERR asserts High on any discrepancy of an enabled
driver. A slave unit (SLAVE Low) three-states its outputs so an
external comparison can catch open circuits. In the RTL model there
is no separate internal/driven divergence, so MSERR is tied Low and
documented as a modeling limit.

## Initialization and reset

RESET (asynchronous Low) clears the status register, selects
flow-through mode, activates CDA, deactivates DRDY/DERR, and
initializes operation-timing circuitry. Operand/instruction register
contents are NOT initialized (mode register also not cleared —
mode "should be initialized after hardware reset" via write mode).

## Model scope

- Cycle-accurate at the CLK/transaction level; no AC timing.
- Master-mode operation is the modeled behavior; SLAVE=Low three-states
  the outputs exactly as specified (the slave still computes
  internally, enabling the external comparison), MSERR tied Low
  (internal-vs-driven comparison not observable in the RTL model).
- OE forces Z on all outputs except MSERR (asynchronous, test pin).
- Power-up state: status register cleared by reset assertion in the
  testbench; mode register unspecified at power-up (mode must be
  written before use — the harness writes it).
- The R, S, I buses are independent inputs (the Am29000 harness wires
  them); F is a three-state output bus modeled with the *_o/*_oe_o
  pad-split convention.

## Assumption ledger

- ASSUMPTION: integer sign-change block semantics (invert = two's
  complement negate; set Low = absolute value; set High = −|x|) — the
  datasheet defines the selects for floating-point sign bits and
  states "the sign of an input operand may be left unchanged,
  inverted, set Low, or set High" without per-format integer detail;
  Table 9's directed rows (int −P via SIF=01, int ABS(P) via SIF=10)
  pin invert/absolute-value; set High is taken as the negative
  absolute value.
- ASSUMPTION: operand register contents are not initialized by reset
  (the datasheet states this for "the operand and instruction
  registers"); the mode register is likewise not stated as cleared,
  and must be written after reset; the RTL models both as holding
  their previous contents through reset.
- ASSUMPTION: Reciprocal Seed of P — "an accurate sign, a
  fully-accurate exponent and a mantissa that is accurate to only one
  place." The exact seed mantissa algorithm is not defined in the
  datasheet. The implemented seed derives from the predecessor
  Am29325's documented reciprocal-seed table (1988 Am29C300/29300 Data
  Book); the exact table and its Am29027 applicability are recorded in
  the oracle and flagged as the member's principal verification limit.
- ASSUMPTION: DEC D/G and IBM DP fraction bit counts follow Appendix A
  (55/52/56-bit fractions); DEC F/D/G hold the mantissa as 0.1f with
  no implicit leading bit; IBM as 0.f with no implicit bit.
- ASSUMPTION: single-precision operand register words occupy the 32
  MSBs (FP) or 32 LSBs (integer) of the 64-bit register; the unused
  half is don't-care on write and the ALU reads only the meaningful
  half (per "the value of these unused bits is a don't care" the RTL
  and oracle both ignore it consistently).
- ASSUMPTION: for single-precision results the 32 LSBs of Register F
  are driven as zero on the F bus (the datasheet does not state the
  LSB value for single results; the harness checks only the MSBs for
  single-precision reads).
- ASSUMPTION: the save-state sequence's 30 words are returned with
  DRDY per word; the datasheet's "process of saving state alters the
  contents of the instruction register and Registers R and S" is
  modeled as the save-state read pointer overwriting those registers
  per the sequence order (the read of R LSBs then MSBs etc. rewrites
  the working registers through the output path).
- ASSUMPTION: pipeline-stage boundary placement (Figure 17) — stage 1
  computes the operand-mux + sign-change + first-stage portion, stage
  2/3 complete the operation; the RTL implements the functional
  equivalent: each started operation occupies the pipe for the
  documented number of stage transitions and produces results in F
  per the invalidation rules. Exact internal stage datapath is not
  observable at the pins beyond result timing and invalidation
  behavior.
- ASSUMPTION: MVTC/MATC/PLTC are treated as functional latency
  counters (operation duration), not analog pipe delays; the
  datasheet's minimum-value relationships ([6]≤MATC×[1] etc.) are AC
  timing, out of model scope.
- ASSUMPTION: the CDA "temporarily assert during the cycle after the
  request" behavior for write mode/status/precisions/advance-temp is
  modeled as CDA active (Low) for exactly the request cycle and the
  following cycle, per Appendix D figures.
- ASSUMPTION: internal datapath width — 3200-bit add alignment window
  (covering the worst-case DP product top 2^2048 down to a DP denormal
  LSB at 2^-1074 with guard), 118-bit normalized fraction, 62-bit
  decoded operand fraction. The datasheet specifies double-precision
  internal operation; Appendix C documents the IBM-mode guard count
  only (37/4 guard bits) and no IEEE/DEC internal width.
- ASSUMPTION: Reciprocal Seed exponent for denormal operands uses the
  stored unbiased exponent convention (emin; the mantissa is kept
  unnormalized), the same convention the scale operations use for Q;
  the binary seed mantissa carries an explicit leading one so the
  denormal encode path shifts real bits.
- ASSUMPTION: IEEE gradual underflow truncation — a denormal fraction
  that rounds up out of the denormal range wraps to a zero field (no
  carry to the min normal), matching the reference model's field-mask
  arithmetic; Z stays Low in that case (the rounded magnitude was
  nonzero) while X reports the lost bits.
- ASSUMPTION: DEC rounding-carry-into-overflow — a fraction rounding
  carry that pushes the exponent past emax is re-checked and delivers
  the SAT clamp or the reserved operand exactly like an explicitly
  overflowing result (the characteristic field would otherwise wrap).
- ASSUMPTION: IBM BU-High underflow delivers characteristic+128
  unmasked; the sum may go negative or overflow the characteristic
  field and wraps across the field boundary into the register's high
  bits (including the sign bit position), per the reference model's
  field arithmetic.
- ASSUMPTION: compare of two infinities — affine mode with like-sign
  (post-input-block) operands delivers an infinity of P's sign;
  everything else delivers the invalid quiet NaN. The comparison flags
  (=/</>) read the raw operands; R is set; I never (the Table 11 row
  carries no I position for the compare).
- ASSUMPTION: IEEE inf x finite (nonzero finite) is an
  unsuitable-operand reserved delivery rather than an infinity — only
  inf x inf (infinity of the XOR sign) and inf x zero (invalid, I+R)
  have IEEE-style results. This follows the model's mul_core rule.
- ASSUMPTION: Scale T to Integer by Q with an unsuitable scale factor
  (NaN/inf/reserved Q) delivers zero with I (+R for NaN/reserved); a
  zero Q is a plain zero exponent.
- ASSUMPTION: Table 10 input sign-change field marking, as verified by
  the aligned models and randomized differential stimulus: P's SIP is a
  value operation for CO 0/1/2/3/4/5/8/10 (X — raw P — for the T-only
  operations 6/7/9/11/12, including Reciprocal Seed's accurate-sign
  row); Q's SIQ for CO 2/4/5/8 (X where Q is unused); T's SIT for CO
  1/3/4/5/8 (X where T is unused AND for the scale / convert / round /
  seed operations 7/6/9/10/11/12 that consume T directly — the scaled
  or converted operand passes raw). Integer operations mirror this:
  SIP acts for CO 0/1/3/4/5, SIT for CO 1/3/4/5, the output block
  (SIQ/SIF) for CO 0/1/4/5.
- ASSUMPTION: integer single results are sign-extended across the full
  64-bit register word (the reference model's two's-complement
  convention); the LSB read returns the sign-extended low word.
- ASSUMPTION: Table 6 output sign block applies to the delivered word
  of CO 0/1/2/4/5/8 only (the value-reporting operations); the S flag
  always follows the final delivered word's bit 63, including for
  special-operand deliveries on those operations.
- NOTE: the Am29L27 low-power variant shares this functional contract.
- NOTE: the datasheet's "54-bit" strings (input registers, output
  port, mode register) are scan artifacts of "64-bit" — the architecture
  is 64-bit throughout (block diagram, bus widths, register sizes).
