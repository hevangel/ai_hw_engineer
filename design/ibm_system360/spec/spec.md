# IBM System/360 — architecture specification (M14)

Status: **fourteenth functional increment**. This document fixes the architecture
that `src/` implements, records every deliberate deviation, and lists the
assumptions that must be validated before any compatibility claim. It is *not*
the full S/360 specification: the instruction-set and model option matrix is
owned by
[ai_engineer#382](https://github.com/hevangel/ai_engineer/issues/382) and will
extend this document as models are added.

Primary reference: **IBM System/360 Principles of Operation**, form
A22-6821-7, eighth edition (September 1968 reprint of A22-6821-6 with
Technical Newsletter changes). Page numbers below refer to that printing.
Provenance and licensing: [sources.md](sources.md).

## 1. Scope

In scope and implemented:

- the byte-addressed storage model, general registers, instruction formats and
  length recording, the PSW, and 24-bit address arithmetic (M1);
- 26 instructions: the M1 fixed-point/logical/branching subset plus
  `LPSW`, `SSM` and `SPM` (M2);
- the rest of the fixed-point group — halfword `LH`/`STH`/`AH`/`SH`/`CH`/`MH`,
  `MR`/`M`, `DR`/`D`, and the shifts `SLA`/`SRA`/`SLDA`/`SRDA` — and `SVC` with
  the supervisor-call interruption (M3);
- the character and SS-format logical group — `MVC`, `MVN`, `MVZ`, `NC`, `OC`,
  `XC`, `CLC`, `TM`, `IC`, `STC` (M4);
- `TR`, `TRT` and `EXECUTE`, completing the translate and instruction-stream
  control group (M5);
- **addressing exceptions** (code 5) for operands outside installed storage and
  the **external (timer) interruption** with the old/new PSWs at `0x18`/`0x58`
  and code `0x0080` (M6);
- **instruction-fetch addressing exceptions** (code 5) and the **odd
  instruction-address specification exception** (code 6), completing the
  addressing checks (M7);
- **storage protection keys** and the **protection exception** (code 4): a
  4-bit key and fetch-protection bit per 2 KiB block, compared with PSW bits
  8-11 (M8);
- **decimal conversions and arithmetic** (M9): `PACK`, `UNPK`, `MVO`, `CVB`,
  `CVD` and the packed-decimal group `ZAP`, `CP`, `AP`, `SP`, `MP`, `DP` with
  the data (7), decimal-overflow (10, mask bit 37) and decimal-divide (11)
  program interruptions, plus the SET PROGRAM MASK bit-order correction;
- **editing** (M10): `ED` and `EDMK` over the pattern-driven procedure of
  pp. 58-60 — fill from the pattern's first byte, digit selectors,
  significance starters, field separators, the significance-indicator and
  condition-code rules, source termination on a high-order sign code, and
  the EDMK general-register-1 marking rule;
- **core non-FP ISA completion and instruction-fetch protection** (M11):
  branching and linkage (`BALR`, `BAL`, `BCTR`, `BCT`, `BXH`, `BXLE`),
  load/store multiple (`LM`, `STM`), sign/complement and logical add/subtract
  (`LPR`, `LNR`, `LCR`, `ALR`, `AL`, `SLR`, `SL`), logical shifts (`SRL`,
  `SLL`, `SRDL`, `SLDL`), immediate logical and test-and-set (`NI`, `OI`,
  `XI`, `TS`), storage-key instructions (`SSK`, `ISK`), and instruction-fetch
  protection (code 4, ILC 0);
- **hexadecimal floating point** (M12): 4 × 64-bit floating-point registers
  (`FPR 0, 2, 4, 6`) and all 44 short (32-bit, 6-digit) and long (64-bit,
  14-digit) RR/RX floating-point instructions (`20`–`3F`, `60`–`7F`), with
  1-digit hexadecimal guard alignment, normalized and unnormalized add/subtract,
  exact algebraic compare, unnormalized halve, iterative radix-16 multiply
  (`MER`/`ME` producing a 64-bit long product), iterative restoring divide, and
  program interruptions 12–15 + FP specification checks;
- **channel I/O, CCW execution, I/O interruptions, and standalone IPL** (M13):
  privileged `SIO` (`9C`), `TIO` (`9D`), `HIO` (`9E`), and `TCH` (`9F`) —
  bringing the implemented set from 136 to **140 operations** and completing
  **100% of the A22-6821-7 instruction set**; standalone channel subsystem
  (`ibm_s360_channel.sv`) with CAW (`0x48`), CSW (`0x40`), 64-bit CCW engine
  (Write/Read/Control/Sense/TIC, CD/CC/SLI/SKIP/PCI, Status Modifier +16 skip,
  channel protection and addressing checks), cycle-stealing DMA, I/O
  interruptions (`0x38`/`0x78` gated by PSW channel masks 0–6, waking Wait
  State), standalone IPL (24-byte implicit READ into `0x00` with `CC|SLI`,
  automatic CCW chaining from `0x08`, IPL device address stored at `0x02`,
  IPL PSW load), and a pluggable byte-stream device adapter bus;
- **pluggable peripheral controllers and channel device multiplexer** (M14):
  `ibm_s360_dev_mux.sv` (N-device channel multiplexer and `io_chan_present`
  encoder), `ibm_s360_1052.sv` (IBM 1052 Printer-Keyboard Operator Console,
  `0x01F`), `ibm_s360_2540.sv` (IBM 2540 Card Reader/Punch, `0x00C`/`0x00D`),
  `ibm_s360_1403.sv` (IBM 1403 Line Printer with carriage control, `0x00E`),
  and `ibm_s360_2311.sv` (IBM 2311 CKD Disk Storage Drive / 2841 Control Unit,
  `0x190`, supporting Seek, Search ID + TIC `US_SM`, Read/Write Data, Read
  Count, Set File Mask, 6-byte Sense, and Read IPL `0x02`);
- **program, supervisor-call, external, and I/O interruptions** (M2–M13);
- the wait state as a state in which no instruction is fetched, and which an
  external or I/O interruption can end (M2, M6, M13).

Out of scope (each has its own issue or milestone): DAT; machine-check
interruptions; 2400 magnetic tape (#407); timing and microarchitecture.

## 2. Architectural summary

| Property | Value | Source |
|---|---|---|
| Storage unit | 8-bit byte, byte-addressable | pp. 8-9 |
| Storage operands | halfword (2), word (4), doubleword (8) | pp. 8-9 |
| Address size | 24 bits (`0x000000`-`0xFFFFFF`) | pp. 13-14 |
| General registers | 16 × 32 bits | pp. 9-10 |
| Floating-point registers | 4 × 64 bits (`0, 2, 4, 6`) | pp. 41-42 |
| Instruction alignment | on halfword boundaries | p. 12 |
| Instruction formats | RR, RX, RS, SI, SS | p. 13, Figure 13 |
| Instruction length code | 1, 2 or 3 halfwords in PSW bits 32-33 | p. 13 |
| PSW size | 64 bits (doubleword) | p. 15, Figure 14 |
| Program old / new PSW | storage `0x28` / `0x68` | p. 15, Figure 15 |
| I/O old / new PSW | storage `0x38` / `0x78` | p. 15, Figure 15 |
| CSW / CAW | storage `0x40` (64-bit) / `0x48` (32-bit) | p. 15, pp. 86, 95 |

### 2.1 Instruction formats (Figure 13, p. 13)

| Format | Length | Fields (bit positions within the instruction) |
|---|---|---|
| RR | 2 bytes | `op(0-7) R1(8-11) R2(12-15)` |
| RX | 4 bytes | `op(0-7) R1(8-11) X2(12-15) B2(16-19) D2(20-31)` |
| RS | 4 bytes | `op(0-7) R1(8-11) R3(12-15) B2(16-19) D2(20-31)` |
| SI | 4 bytes | `op(0-7) I2(8-15) B1(16-19) D1(20-31)` |
| SS | 6 bytes | `op(0-7) L(8-15) B1(16-19) D1(20-31) B2(32-35) D2(36-47)` |

The first two opcode bits select the format class: `00` RR, `01` RX, `10`
RS/SI, `11` SS (p. 13). The core derives the instruction length from those
bits before decoding the operation, so an unimplemented instruction still has
the correct length.

### 2.2 Address generation (pp. 13-14)

The storage address is `B + X + D` computed as 24-bit binary numbers, with any
carry beyond bit 23 discarded. `B` and `X` are the low-order 24 bits of the
general registers named by the `B2`/`X2` fields; a **zero field means the
component is absent regardless of the register contents**. The 12-bit
displacement is treated as an unsigned integer. `LOAD ADDRESS` places the
address in bits 8-31 of the target register and zeroes bits 0-7 (p. 65).

### 2.3 Program status word (Figure 14, p. 15)

| Bits | Field |
|---|---|
| 0-7 | system mask (I/O channels, timer and external) |
| 8-11 | protection key |
| 12 | ASCII mode (A) |
| 13 | machine-check mask (M) |
| 14 | wait state (W) |
| 15 | problem state (P) |
| 16-31 | interruption code |
| 32-33 | instruction length code (ILC) |
| 34-35 | condition code (CC) |
| 36-39 | program mask (fixed-point overflow, decimal overflow, exponent underflow, significance) |
| 40-63 | instruction address |

Fields the core writes: instruction address, ILC, CC, program mask, system
mask. Fields it reads: problem state, wait state, system mask (stored, not yet
gating anything), program mask bit 36. The whole-word load path is used by
`LOAD PSW` and by interruption entry.

`LPSW` and interruption entry **do not retain** the interruption code or the
ILC of the loaded doubleword (p. 73); the core clears bits 16-33 on every load
and rewrites them when the PSW is next stored as an old PSW.

### 2.4 Condition codes

| Operation class | CC 0 | CC 1 | CC 2 | CC 3 | Source |
|---|---|---|---|---|---|
| Add, add halfword | sum zero | sum negative | sum positive | overflow | pp. 27-28 |
| Subtract, subtract halfword | difference zero | negative | positive | overflow | p. 29 |
| Compare, compare halfword | equal | first low | first high | not used | pp. 30, 55 |
| Compare logical | equal | first low | first high | not used | p. 55 |
| AND / OR / EXCLUSIVE OR | result zero | result nonzero | — | — | p. 55 |
| Load and test | zero | negative | positive | — | p. 27 |
| Add logical | sum zero, no carry | sum nonzero, no carry | sum zero, carry | sum nonzero, carry | pp. 29-30 |
| Compare logical (immediate) | equal | first low | first high | not used | pp. 54-55 |

Overflow is reported when the carry out of the sign-bit position disagrees with
the carry out of the high-order numeric bit position (p. 27). Comparison is
**algebraic on 32-bit signed integers** (p. 30) and must stay exact when the
difference overflows 32 bits; the arithmetic unit uses a 33-bit difference for
comparisons rather than the 32-bit subtractor's condition code.

### 2.5 Branching (pp. 73-74)

`BC`/`BCR` replace the updated instruction address with the branch address when
the condition code's mask bit is one. The mask nibble maps left to right onto
CC 0, 1, 2, 3 (manual bits 8-11), so the selected bit is `mask[3 - CC]`. In the
RR form a **zero R2 field means no branch**, which is the architectural no-op.
Branching instructions never change the condition code.

### 2.6 Status switching (pp. 72-74)

| Opcode | Mnemonic | Format | Privileged | Behaviour |
|---|---|---|---|---|
| `04` | SPM | RR | no | register bits 2-3 replace CC (PSW bits 34-35) and bits 4-7 replace the program mask (PSW bits 36-39) positionally; other register bits are ignored and the register is unchanged |
| `80` | SSM | SI | yes | the byte at the operand address replaces PSW bits 0-7 (system mask); CC unchanged |
| `82` | LPSW | SI | yes | the doubleword at the operand address replaces the PSW; CC comes from its bits 34-35; problem and wait state come from bits 15 and 14; the operand address must have its three low-order bits zero |
| `0A` | SVC | RR | no | supervisor-call interruption with the instruction's bits 8-15 placed in old-PSW bits 24-31 and bits 16-23 zeroed; old/new PSWs at `0x20`/`0x60` |

`LPSW` is the only instruction that can enter the problem or wait state
(p. 73). The new PSW is not checked for exceptions during the load; the checks
happen when the next instruction is executed (p. 73 and p. 71).

### 2.7 Fixed-point group completed in M3 (pp. 26-34)

| Operation | Operand | Result | CC | Exceptions |
|---|---|---|---|---|
| LH | halfword in storage, sign-extended | R1 | unchanged | specification (odd address) |
| STH | R1 low halfword | storage halfword | unchanged | specification (odd address) |
| AH / SH | halfword, sign-extended | R1 | add/subtract rules | specification, overflow |
| CH | halfword, sign-extended | — | compare rules | specification |
| MH | halfword × R1 | low 32 bits of the product | unchanged | specification |
| MR / M | R1 pair (multiplicand in the odd register) × multiplier | 64-bit product replaces the pair | unchanged | specification (odd R1) |
| DR / D | R1 pair as a 64-bit dividend ÷ 32-bit divisor | **remainder in R1 (even), quotient in R1+1 (odd)** | unchanged | specification (odd R1), divide (code 9) |
| SLA / SLDA | shift count from the low six bits of the second-operand address | R1 (or the pair); sign bit fixed | 0/1/2, 3 on overflow | specification (SLDA odd R1), overflow |
| SRA / SRDA | same | R1 (or the pair) with sign fill | 0/1/2 | specification (SRDA odd R1) |

Notes that the implementation depends on:

- the second-operand address of a shift is **not** used to address storage and
  is not checked for addressing exceptions (p. 34);
- a halfword operand must lie on a 16-bit boundary and a 64-bit pair register
  must be even, otherwise the instruction is suppressed with code 6 (p. 34);
- `MR`/`M` cannot overflow, and `MH` gives no overflow indication (p. 32);
- a divide whose quotient does not fit 32 bits, including division by zero, is
  suppressed and leaves the dividend registers unchanged (pp. 31, 34);
- `SLDA`/`SLA` overflow when a bit unlike the sign leaves the integer field;
  the result is stored with the sign unchanged and CC is set to 3 (pp. 33-34).

### 2.8 Character and SS-format logical group (M4, pp. 53-57)

| Operation | Fields | Behaviour | CC |
|---|---|---|---|
| MVC | `L,B1,D1,B2,D2` | copy `L+1` bytes from operand 2 to operand 1, left to right, overlapping fields allowed | unchanged |
| MVN | same | low four bits of each source byte into the low four bits of the destination byte | unchanged |
| MVZ | same | high four bits of each source byte into the high four bits of the destination byte | unchanged |
| NC / OC / XC | same | AND / OR / exclusive OR of corresponding bytes into the first operand | unchanged |
| CLC | same | binary comparison, left to right, stops at the first inequality | 0 equal, 1 first low, 2 first high |
| TM | `I2,B1,D1` | tests the storage byte against the mask `I2` | 0 selected bits all zero or mask zero, 3 all selected bits one, 1 mixed |
| IC | `R1,X2,B2,D2` | byte into bits 24-31 of `R1`, other bits unchanged | unchanged |
| STC | same | bits 24-31 of `R1` into storage | unchanged |
| TR | `L,B1,D1,B2,D2` | each byte of operand 1 indexes the 256-byte table at the operand-2 address and is replaced by the function byte | unchanged |
| TRT | same | as `TR` but the field is not stored: a nonzero function byte stops the scan, puts the argument address in **general register 1** and the function byte in the low byte of **general register 2** | 0 all zero, 1 nonzero before the end, 2 nonzero on the last byte |
| EX | `R1,X2,B2,D2` | the instruction at the operand address is executed with bits 24-31 of **the register named by R1** ORed into its bits 8-15 (R1 = 0 means no modification); the PSW address advances by EXECUTE's own length and the stored ILC is 2; a successful branch of the subject still takes effect | set by the subject |

The length field is `L+1` bytes (1 to 256). The core executes one byte per three
cycles (read operand 1, read operand 2, merge and store), so a 256-byte `MVC`
takes about 770 cycles; this is a functional, not a timing, model.

`TRT` has no register fields in the SS format; the manual names "general
register 1" and "general register 2" literally, so the core uses GR1 and GR2
(assumption A-7). `DR`/`D` follow p. 31: "a 32-bit signed remainder and a
32-bit signed quotient replace the dividend in the even-numbered and
odd-numbered registers, respectively". `EX` follows p. 67: bits 8-15 of the
subject are OR'ed with bits 24-31 of the R1 register, and register 0 means no
modification. `EXECUTE` of `EXECUTE` raises the execute exception (code 3),
an odd subject address raises code 6, and an exception inside the subject
instruction stores an old PSW carrying EXECUTE's own address-plus-four and ILC 2
(p. 67).

### 2.9 Program interruptions (pp. 15-16, 71-72)

Every interruption stores the current PSW as an old PSW and makes the new PSW
current. The program old PSW is at `0x28`, the program new PSW at `0x68`
(Figure 15, p. 15). The interruption code occupies old-PSW bits 16-31.

Implemented causes (Figure 16, p. 16):

| Code | Cause | When taken | Old-PSW instruction address |
|---|---|---|---|
| 1 | Operation | the decoded opcode is not implemented | updated: instruction address + length |
| 2 | Privileged operation | `LPSW`/`SSM` executed with PSW bit 15 = 1 | updated |
| 6 | Specification | `LPSW` operand address not doubleword aligned, a halfword or doubleword operand misaligned, an odd register pair, or a `MP`/`DP` length code violation | updated (suppressed) |
| 7 | Data | an invalid digit or sign code in a decimal operand, or a multiplicand without the required high-order zeros | updated (suppressed) |
| 8 | Fixed-point overflow | `AR`/`A`/`SR`/`S` overflow with PSW bit 36 = 1 | the completed instruction's next address |
| 9 | Fixed-point divide | `DR`/`D` quotient does not fit (suppressed); `CVB` result out of range (completed, register updated) | updated |
| 10 | Decimal overflow | `ZAP`/`AP`/`SP` result overflows the first-operand field, completed, with PSW bit 37 = 1 | the completed instruction's next address |
| 11 | Decimal divide | `DP` divisor zero or quotient does not fit; suppressed | updated |

For the suppressed causes (1, 2, 6, 7, 11) the instruction is suppressed: the
condition code, the registers and storage are unchanged, and the instruction
address stored in the old PSW has been advanced by the number of halfwords in
the ILC (p. 72). For fixed-point overflow and masked-out-of-range decimal
overflow the instruction completes — result and CC 3 are stored — and the
interruption follows (pp. 27-28, 40); for `CVB` the register is updated and
code 9 follows (p. 31).

The interruption sequence takes five cycles on this core: two word stores for
the old PSW, two word reads for the new PSW, and the PSW load. It is not
interruptible by a second program interruption.

### 2.10 Addressing exceptions and external interruptions (M6)

| Item | Behaviour | Source |
|---|---|---|
| Installed storage | parameter `MEM_SIZE_BYTES`, default 64 KiB | p. 34 |
| Addressing exception | operand, field, `TR` table or instruction reference at or beyond installed storage raises code 5; for an operand the instruction is suppressed and the old PSW carries the updated address, for an unfetchable instruction the address and ILC 0 are stored | pp. 34, 72 |
| Odd instruction address | a PSW whose instruction address is odd raises code 6 before any fetch | p. 72 |
| External interruption | a latched timer request is taken between instructions when system-mask bit 7 is set; old/new PSWs at `0x18`/`0x58`; code `0x0080` (timer, bit 24) | pp. 16-17, Figure 17 |
| Wait state | ended by an external interruption | p. 17 |

Deviation A-8: an SS instruction whose *field* leaves installed storage is
suppressed before its first byte, whereas the manual lets such an operation be
terminated part way with unpredictable results (p. 34). Suppressing is the
stronger, deterministic choice, and is recorded rather than presented as
architecture.

Not implemented: `SET STORAGE KEY`/`INSERT STORAGE KEY`, I/O and machine-check
interruptions, instruction-fetch protection, and the remaining specification
checks (unaligned word operands, invalid register fields).

### 2.11 Storage protection (M8, pp. 68-70)

| Item | Value |
|---|---|
| Block size | 2 KiB (`key_index = address[16:11]`) |
| Block key | 4 bits, plus one fetch-protection bit |
| PSW key | bits 8-11 (`psw[55:52]`) |
| Reference permitted | block key = 0, or block key = PSW key |
| Fetch permitted | a permitted reference, or fetch-protection bit = 0 |
| Violation | program check **code 4**; a store is suppressed, a protected fetch is suppressed rather than terminated (deviation A-10) |

The key array resets to zero in hardware terms — every block unprotected — so
behaviour is unchanged until keys are loaded. `SET STORAGE KEY` and `INSERT
STORAGE KEY` are not implemented, so a **key load port** (`key_we`, `key_block`,
`key_data`, `key_fetch_protect`) is provided as a test aid; it is documented as
such rather than presented as an instruction. The character SS group checks the
protection keys of both end bytes of each field (a field of at most 256 bytes
spans at most two 2 KiB blocks), which closes the first-byte-only check the M8
increment shipped with.

### 2.12 Decimal conversions and arithmetic (M9, pp. 31-32, 35-40)

Packed-decimal fields of `n` bytes hold `2n-1` digit positions plus the sign
nibble in the low nibble of the rightmost byte; byte `k >= 1` carries digit
`2k` in its high nibble and digit `2k-1` in its low nibble. Digit codes
`0000-1001` are valid; sign codes `1010`, `1100`, `1110`, `1111` are plus and
`1011`, `1101` are minus (p. 36). The fields are processed right to left, one
byte at a time, exactly as pp. 35-36 prescribe, so overlapped operands produce
the architectural result.

| Op | Format | Behaviour | CC | Exceptions |
|---|---|---|---|---|
| `PACK` | SS `L1/L2` | zoned operand 2 to packed; byte 0 is the nibble swap of operand 2's rightmost byte, byte `k >= 1` is `{digit(2k), digit(2k-1)}` | unchanged | protection, addressing |
| `UNPK` | SS `L1/L2` | packed operand 2 to zoned; byte 0 keeps the sign nibble, bytes `k >= 1` get zone `1111` (EBCDIC) or `0101` (ASCII-8) and digit `k` | unchanged | protection, addressing |
| `MVO` | SS `L1/L2` | operand 2 shifted left four bit positions into operand 1, operand 1's low nibble preserved | unchanged | protection, addressing |
| `ZAP` | SS `L1/L2` | operand 2 moved into operand 1 with high-order zeros; only operand 2's codes are checked | 0/1/2, 3 on overflow | protection, addressing, data, decimal overflow |
| `CP` | SS `L1/L2` | algebraic comparison after high-order zero extension; equal-length fields compare digit by digit, most significant difference decides; zero values compare equal regardless of sign | 0 equal, 1 low, 2 high | protection, addressing, data |
| `AP` / `SP` | SS `L1/L2` | algebraic sum/difference into operand 1; `SP` flips operand 2's sign class | 0/1/2, 3 on overflow | protection, addressing, data, decimal overflow |
| `MP` | SS `L1/L2` | multiplicand x multiplier into operand 1; operand 2 at most 15 digits and sign, `L2 > 7` or `L2 >= L1` is a specification exception; the multiplicand must have high-order zero digits for the whole multiplier field size | unchanged | protection, addressing, specification, data |
| `DP` | SS `L1/L2` | dividend / divisor: quotient in the leftmost `L1-L2` bytes, remainder in the rightmost `L2+1` bytes with the dividend sign even when zero; a zero divisor or a quotient that does not fit is the decimal-divide exception, suppressed | unchanged | protection, addressing, specification, data, decimal divide |
| `CVB` | RX | 8-byte packed operand at a doubleword boundary to binary in `R1`; an out-of-range result stores the low 32 bits and raises fixed-point divide (code 9) | unchanged | protection, addressing, specification, data, fixed-point divide |
| `CVD` | RX | `R1` to an 8-byte packed field at a doubleword boundary with the preferred sign | unchanged | protection, addressing, specification |

Results carry the preferred sign (plus `1100`/`1010`, minus `1101`/`1011` for
EBCDIC/ASCII-8 by PSW bit 12); an unoverflowed zero result is positive, an
overflowed one keeps the sign of the true result (pp. 37, 40). Decimal
overflow interrupts only when program mask bit 37 is one; masked, the operation
completes with the truncated low-order result and CC 3. `MP`/`DP` operands are
captured and validated before any store, so a data or divide exception leaves
storage unchanged (deviation A-11).

### 2.13 EDIT and EDIT AND MARK (M10, pp. 58-60)

`ED` (DE) and `EDMK` (DF) use the SS format with one length field: the length
bounds the *pattern* (first operand); the source (second operand) is consumed
digit by digit without a length, one examination per digit selector or
significance starter in the pattern.

| Item | Behaviour |
|---|---|
| Processing | pattern left to right, one result character per pattern byte, stored immediately (pp. 35-36 procedure) |
| Fill character | the content of the pattern's first byte, taken before its own editing action (p. 58) |
| Digit selector (20) / significance starter (21) | examine the significance indicator and the next source digit: a zoned source digit replaces the pattern byte when the indicator is on or the digit is nonzero, otherwise the fill; the stored digit uses the preferred zone (1111 EBCDIC / 0101 ASCII-8, PSW bit 12) |
| Field separator (22) | always replaced by the fill; the indicator goes off and the CC digit/nonzero context resets |
| Message character | unchanged when the indicator is on, replaced by the fill when it is off |
| Indicator | on when a starter sees a valid digit or a selector sees a nonzero digit and the examined byte has no plus code in its low nibble; off at the start, after a separator, and after a plus code (1010, 1100, 1110, 1111) in an examined byte's low nibble; a minus code (1011, 1101) leaves it unchanged (p. 58) |
| Source termination | a sign code in a fetched source byte's high nibble terminates the operation; the remaining pattern is untouched and the instruction retires normally (p. 58) |
| Condition code | 0 last field's digits all zero (also when no selector follows the last separator or none exists), 1 nonzero with the indicator on (negative), 2 nonzero with the indicator off (positive) (pp. 58-59) |
| EDMK marking | whenever a zoned source digit replaces the pattern byte and the indicator was off before that examination, the result character's address is recorded in general register 1 bits 8-31; bits 0-7 are unchanged (p. 60) |
| Consumption checks | each fetched source byte is checked for installed storage and fetch protection at consumption; a violation raises code 5 or 4 with the earlier stores in place (deviation A-13) |

Deviations specific to editing are A-12 and A-13 in the ledger. The data
exception listed for `ED`/`EDMK` in the instruction summary is not raised by
this core: under the -7 rules every examined nibble either is a valid digit,
is a sign in the low-order position (handled), or is a sign in the
high-order position (termination); see A-12.

### 2.14 Core non-FP completion and instruction-fetch protection (M11)

Twenty-five instructions complete the non-floating-point, non-channel-I/O
instruction set of A22-6821-7:

- **Branching and linkage (pp. 64-67)**: `BALR` (`05`, RR) and `BAL` (`45`, RX)
  store `{ILC, CC, program mask, updated IA}` in `R1` and branch (`BALR` does
  not branch when `R2 = 0`; branch targets are captured before `R1` is written).
  `BCTR` (`06`, RR) and `BCT` (`46`, RX) decrement `R1` by 1 without overflow
  and branch when the result is nonzero (`BCTR` does not branch when `R2 = 0`).
  `BXH` (`86`, RS) and `BXLE` (`87`, RS) add `gpr[R3]` to `gpr[R1]` and compare
  the signed 32-bit sum against `gpr[R3 | 1]` (branching on `>` for `BXH` and
  `<=` for `BXLE`).
- **Load/Store Multiple (pp. 26, 32)**: `LM` (`98`, RS) and `STM` (`90`, RS)
  load or store consecutive fullwords for registers `R1..R3` wrapping from 15
  to 0; fullword alignment (`ea[1:0] == 0`), whole-range addressing, and
  whole-range protection are checked before the first word.
- **Sign/complement and logical add/subtract (pp. 27-30)**: `LPR` (`10`),
  `LNR` (`11`) and `LCR` (`13`) set CC 0/1/2/3 (`LPR` and `LCR` on `0x80000000`
  leave the operand unchanged with CC 3 and raise fixed-point overflow when
  PSW bit 36 is one). `ALR` (`1E`), `AL` (`5E`), `SLR` (`1F`) and `SL` (`5F`)
  perform 32-bit unsigned add/subtract with `CC = {carry, result != 0}` and
  never raise fixed-point overflow.
- **Logical shifts (pp. 56-57)**: `SRL` (`88`), `SLL` (`89`), `SRDL` (`8C`) and
  `SLDL` (`8D`) shift with zero fill and leave CC unchanged; `SRDL`/`SLDL`
  require an even `R1` (code 6).
- **Immediate logical and test-and-set (pp. 54-56, 73)**: `NI` (`94`), `OI`
  (`96`) and `XI` (`97`) modify a storage byte and set CC 0 (zero) or 1
  (nonzero); `TS` (`93`) sets CC from bit 0 of the byte and stores `0xFF`.
- **Storage-key instructions and instruction-fetch protection (pp. 68-70, 72-73)**:
  privileged `SSK` (`08`) and `ISK` (`09`) write/read the 4-bit key (bits 24-27
  of `R1`) and fetch-protection bit (bit 28 of `R1`) for the 2 KiB block named
  by `R2` (bits 28-31 of `R2` must be zero, else code 6; out-of-range block
  raises code 5). Instruction fetches from a fetch-protected block with a
  mismatched PSW key raise protection exception (code 4) with ILC 0.

### 2.15 Hexadecimal floating point (M12, pp. 41-52)

- **Registers and formats (pp. 41-42)**: four 64-bit floating-point registers
  numbered `0`, `2`, `4`, `6`; any other register number in `R1` (or `R2` on
  RR FP instructions) raises specification exception (code 6). Numbers use a
  sign bit (bit 0), excess-64 base-16 characteristic (bits 1-7), and unsigned
  hexadecimal fraction (short: 6 hex digits in bits 8-31; long: 14 hex digits
  in bits 8-63). Short operations preserve bits 32-63 of `R1`, except `MER`
  and `ME`, which produce a full 64-bit long product in `R1` (p. 48).
- **Load, store, sign and halve (pp. 44-45, 49)**: `LD`/`LDR`/`STD`/`LE`/`LER`/`STE`
  transfer without altering CC; `LPDR`/`LPER`, `LNDR`/`LNER`, `LTDR`/`LTER` and
  `LCDR`/`LCER` manipulate sign and set CC 0 (zero fraction), 1 (negative
  nonzero), or 2 (positive nonzero); `HDR`/`HER` right-shift the fraction by
  one bit without normalization or zero testing and leave CC unchanged.
- **Add, subtract and compare (pp. 45-47)**: normalized (`AD`/`ADR`/`SD`/`SDR`,
  `AE`/`AER`/`SE`/`SER`) and unnormalized (`AW`/`AWR`/`SW`/`SWR`,
  `AU`/`AUR`/`SU`/`SUR`) add/subtract align the smaller-characteristic operand
  rightward while retaining one low-order hexadecimal guard digit. Compare
  (`CD`/`CDR`/`CE`/`CER`) performs exact algebraic comparison without modifying
  either operand.
- **Multiply and divide (pp. 47-49)**: `MD`/`MDR`/`ME`/`MER` pre-normalize
  operands, perform iterative radix-16 multiplication (6 cycles short, 14 cycles
  long), post-normalize, and leave CC unchanged. `DD`/`DDR`/`DE`/`DER`
  pre-normalize operands, raise code 15 (suppressed) on zero divisor fraction,
  perform iterative restoring binary division (24 cycles short, 56 cycles long),
  and leave CC unchanged.
- **Exceptions (pp. 45, 68-70)**:
  - Specification (code 6): invalid FPR number (`r[0] || r[3]`), unaligned
    doubleword RX operand (`ea[2:0] != 0` for `60`–`6F`), or unaligned word RX
    operand (`ea[1:0] != 0` for `70`–`7F`).
  - Exponent overflow (code 12): unmasked, completed with characteristic
    wrapped by 128.
  - Exponent underflow (code 13): gated by PSW bit 38 (`pmask[1]`); when masked,
    the result is forced to true zero (CC 0 on add/sub); when unmasked, the
    characteristic wraps by 128 and code 13 is taken.
  - Significance (code 14): gated by PSW bit 39 (`pmask[0]`) on add/sub zero
    fraction; when masked, true zero is stored; when unmasked, the intermediate
    characteristic is retained with zero fraction and code 14 is taken.
  - Floating-point divide (code 15): suppressed on zero divisor fraction.

### 2.16 Channel I/O, CCW execution, I/O interruptions, and IPL (M13, pp. 75-107)

- **Privileged I/O instructions (pp. 80-85)**: `SIO` (`9C`), `TIO` (`9D`),
  `HIO` (`9E`), and `TCH` (`9F`) are SI-format privileged instructions (problem
  state raises code 2) addressing an 11-bit I/O address `ea[10:0] = {ch[2:0], unit[7:0]}`.
- **CAW, CCW, and CSW (pp. 86-98)**: `SIO` reads the 32-bit CAW at `0x48`
  (checking bits 4–7 zero and 8-byte CCW alignment, else CC 1 with `CS_PROG` in
  CSW at `0x40`), fetches and validates the initial 64-bit CCW, and starts DMA
  execution in `ibm_s360_channel.sv`. Supports Write (`01`), Read (`10`),
  Control (`11`), Sense (`04`), and `TIC` (`x8`), plus flags `CD`, `CC`, `SLI`,
  `SKIP`, and `PCI`, Status Modifier (`US_SM`) +16 CCW skip, incorrect length
  (`CS_IL`), and channel storage-key protection (`CS_PROT`).
- **I/O interruptions (pp. 15-17, 98-100)**: pending channel completion stores
  the 64-bit CSW at `0x40`, stores the old PSW at `0x38` (code = `{5'd0, io_addr}`,
  ILC = 0), and loads the new PSW from `0x78` when PSW channel mask bit `ch`
  (`psw_word[63 - ch]` for `ch` in `0..6`) is enabled — including waking the CPU
  from Wait State.
- **Standalone IPL (pp. 105-107)**: asserting `ipl_req` executes the implicit
  IPL CCW (READ 24 bytes into `0x000000` with `CC|SLI`, key 0), automatically
  chains through `0x000008`, stores the 11-bit IPL device address at `0x000002`,
  loads the 64-bit IPL PSW from `0x000000`, and begins normal execution.

## 3. Storage interface

| Signal | Width | Meaning |
|---|---|---|
| `mem_addr` | 24 | byte address |
| `mem_we` | 1 | write strobe (one cycle) |
| `mem_wdata` | 32 | word-aligned write data |
| `mem_wbe` | 4 | byte write enables, lane 3 = byte at the lowest address |
| `mem_rdata` | 32 | aligned word containing `mem_addr`, read combinationally |

Byte order follows the architecture: the byte at the lowest address of a word
occupies bits 31-24. Reads are combinational; the write port takes one cycle.
Channel DMA steals storage cycles on the shared port when `ch_mem_req` is high.
Storage timing, interleaving and channel contention are not modelled. Word
operands must be aligned; apart from `LPSW`/`CVB`/`CVD` doubleword checks,
`LM`/`STM` fullword checks, and all RX floating-point doubleword/fullword
checks, unaligned fixed-point RX word operands are not detected.

## 4. Implemented instruction set (140 operations)

| Opcode | Mnemonic | Format | Operation | CC |
|---|---|---|---|---|
| `04` | SPM | RR | set program mask | set |
| `05` | BALR | RR | branch and link | unchanged |
| `06` | BCTR | RR | branch on count | unchanged |
| `07` | BCR | RR | branch on condition | unchanged |
| `08` | SSK | RR | set storage key (privileged) | unchanged |
| `09` | ISK | RR | insert storage key (privileged) | unchanged |
| `0A` | SVC | RR | supervisor call | unchanged |
| `10` | LPR | RR | load positive | set |
| `11` | LNR | RR | load negative | set |
| `12` | LTR | RR | load and test | set |
| `13` | LCR | RR | load complement | set |
| `14` | NR | RR | AND | set |
| `15` | CLR | RR | compare logical | set |
| `16` | OR | RR | OR | set |
| `17` | XR | RR | exclusive OR | set |
| `18` | LR | RR | load | unchanged |
| `19` | CR | RR | compare | set |
| `1A` | AR | RR | add | set |
| `1B` | SR | RR | subtract | set |
| `1C` | MR | RR | multiply | unchanged |
| `1D` | DR | RR | divide | unchanged |
| `1E` | ALR | RR | add logical | set |
| `1F` | SLR | RR | subtract logical | set |
| `20` | LPDR | RR | load positive (long FP) | set |
| `21` | LNDR | RR | load negative (long FP) | set |
| `22` | LTDR | RR | load and test (long FP) | set |
| `23` | LCDR | RR | load complement (long FP) | set |
| `24` | HDR | RR | halve (long FP) | unchanged |
| `28` | LDR | RR | load (long FP) | unchanged |
| `29` | CDR | RR | compare (long FP) | set |
| `2A` | ADR | RR | add normalized (long FP) | set |
| `2B` | SDR | RR | subtract normalized (long FP) | set |
| `2C` | MDR | RR | multiply (long FP) | unchanged |
| `2D` | DDR | RR | divide (long FP) | unchanged |
| `2E` | AWR | RR | add unnormalized (long FP) | set |
| `2F` | SWR | RR | subtract unnormalized (long FP) | set |
| `30` | LPER | RR | load positive (short FP) | set |
| `31` | LNER | RR | load negative (short FP) | set |
| `32` | LTER | RR | load and test (short FP) | set |
| `33` | LCER | RR | load complement (short FP) | set |
| `34` | HER | RR | halve (short FP) | unchanged |
| `38` | LER | RR | load (short FP) | unchanged |
| `39` | CER | RR | compare (short FP) | set |
| `3A` | AER | RR | add normalized (short FP) | set |
| `3B` | SER | RR | subtract normalized (short FP) | set |
| `3C` | MER | RR | multiply (short to long FP) | unchanged |
| `3D` | DER | RR | divide (short FP) | unchanged |
| `3E` | AUR | RR | add unnormalized (short FP) | set |
| `3F` | SUR | RR | subtract unnormalized (short FP) | set |
| `40` | STH | RX | store halfword | unchanged |
| `41` | LA | RX | load address | unchanged |
| `42` | STC | RX | store character | unchanged |
| `43` | IC | RX | insert character | unchanged |
| `44` | EX | RX | execute | subject |
| `45` | BAL | RX | branch and link | unchanged |
| `46` | BCT | RX | branch on count | unchanged |
| `47` | BC | RX | branch on condition | unchanged |
| `48` | LH | RX | load halfword | unchanged |
| `49` | CH | RX | compare halfword | set |
| `4A` | AH | RX | add halfword | set |
| `4B` | SH | RX | subtract halfword | set |
| `4C` | MH | RX | multiply halfword | unchanged |
| `4E` | CVD | RX | binary register to packed doubleword | unchanged |
| `4F` | CVB | RX | packed doubleword to binary register | unchanged |
| `50` | ST | RX | store | unchanged |
| `54` | N | RX | AND | set |
| `55` | CL | RX | compare logical | set |
| `56` | O | RX | OR | set |
| `57` | X | RX | exclusive OR | set |
| `58` | L | RX | load | unchanged |
| `59` | C | RX | compare | set |
| `5A` | A | RX | add | set |
| `5B` | S | RX | subtract | set |
| `5C` | M | RX | multiply | unchanged |
| `5D` | D | RX | divide | unchanged |
| `5E` | AL | RX | add logical | set |
| `5F` | SL | RX | subtract logical | set |
| `60` | STD | RX | store (long FP) | unchanged |
| `68` | LD | RX | load (long FP) | unchanged |
| `69` | CD | RX | compare (long FP) | set |
| `6A` | AD | RX | add normalized (long FP) | set |
| `6B` | SD | RX | subtract normalized (long FP) | set |
| `6C` | MD | RX | multiply (long FP) | unchanged |
| `6D` | DD | RX | divide (long FP) | unchanged |
| `6E` | AW | RX | add unnormalized (long FP) | set |
| `6F` | SW | RX | subtract unnormalized (long FP) | set |
| `70` | STE | RX | store (short FP) | unchanged |
| `78` | LE | RX | load (short FP) | unchanged |
| `79` | CE | RX | compare (short FP) | set |
| `7A` | AE | RX | add normalized (short FP) | set |
| `7B` | SE | RX | subtract normalized (short FP) | set |
| `7C` | ME | RX | multiply (short to long FP) | unchanged |
| `7D` | DE | RX | divide (short FP) | unchanged |
| `7E` | AU | RX | add unnormalized (short FP) | set |
| `7F` | SU | RX | subtract unnormalized (short FP) | set |
| `80` | SSM | SI | set system mask | unchanged |
| `82` | LPSW | SI | load PSW | loaded |
| `86` | BXH | RS | branch on index high | unchanged |
| `87` | BXLE | RS | branch on index low or equal | unchanged |
| `88` | SRL | RS | shift right single logical | unchanged |
| `89` | SLL | RS | shift left single logical | unchanged |
| `8A` | SRA | RS | shift right single | set |
| `8B` | SLA | RS | shift left single | set |
| `8C` | SRDL | RS | shift right double logical | unchanged |
| `8D` | SLDL | RS | shift left double logical | unchanged |
| `8E` | SRDA | RS | shift right double | set |
| `8F` | SLDA | RS | shift left double | set |
| `90` | STM | RS | store multiple | unchanged |
| `91` | TM | SI | test under mask | set |
| `92` | MVI | SI | move immediate byte | unchanged |
| `93` | TS | SI | test and set | set |
| `94` | NI | SI | AND immediate | set |
| `95` | CLI | SI | compare logical immediate byte | set |
| `96` | OI | SI | OR immediate | set |
| `97` | XI | SI | exclusive OR immediate | set |
| `98` | LM | RS | load multiple | unchanged |
| `9C` | SIO | SI | start I/O (privileged) | set |
| `9D` | TIO | SI | test I/O (privileged) | set |
| `9E` | HIO | SI | halt I/O (privileged) | set |
| `9F` | TCH | SI | test channel (privileged) | set |
| `D1` | MVN | SS | move numerics | unchanged |
| `D2` | MVC | SS | move characters | unchanged |
| `D3` | MVZ | SS | move zones | unchanged |
| `D4` | NC | SS | AND characters | unchanged |
| `D5` | CLC | SS | compare logical characters | set |
| `D6` | OC | SS | OR characters | unchanged |
| `D7` | XC | SS | exclusive OR characters | unchanged |
| `DC` | TR | SS | translate | unchanged |
| `DD` | TRT | SS | translate and test | set |
| `DE` | ED | SS L | edit under a pattern | set |
| `DF` | EDMK | SS L | edit and mark | set |
| `F1` | MVO | SS | move with offset (nibble shift) | unchanged |
| `F2` | PACK | SS | zoned to packed | unchanged |
| `F3` | UNPK | SS | packed to zoned | unchanged |
| `F8` | ZAP | SS | zero and add | set |
| `F9` | CP | SS | compare packed decimal | set |
| `FA` | AP | SS | add packed | set |
| `FB` | SP | SS | subtract packed | set |
| `FC` | MP | SS | multiply packed | unchanged |
| `FD` | DP | SS | divide packed | unchanged |

Encodings are from the instruction tables on pp. 26-32 (fixed point), 41-52
(floating point), 53-56 (logical), 64-67 (branching), 72-74 (status switching)
and 80-85 (channel I/O). Every unassigned operation code is decoded as an
*unimplemented* instruction of the correct length and raises interruption code 1.

## 5. Deviations from the architecture

These are deliberate and must not be presented as architectural behaviour.

1. **Single active channel program and pending-status slot.** The channel
   subsystem (`ibm_s360_channel.sv`) executes one CCW program at a time and
   buffers one pending I/O interruption status; concurrent multi-subchannel
   multiplexing across multiple devices is deferred to the peripheral/model
   milestones (#404–#408, #393).
2. **No machine-check interruptions.** Program, supervisor-call, external
   (timer), and I/O interruption classes are implemented; machine-check
   interruptions (`0x30`/`0x70`) never activate.
3. **Specification exceptions are broad but not exhaustive.** Checked: the
   `LPSW`/`CVB`/`CVD` doubleword alignment rules, `LM`/`STM` fullword alignment,
   all RX floating-point doubleword (`60`–`6F`) and fullword (`70`–`7F`)
   alignment rules, invalid FPR numbers (`R1`/`R2` not in `{0,2,4,6}`), an odd
   halfword operand address, an odd `R1` for the 64-bit pair operations
   (`MR`/`DR`/`SLDA`/`SRDA`/`SLDL`/`SRDL`), an odd instruction address (M7),
   nonzero low 4 bits of `R2` in `SSK`/`ISK` (M11), and the `MP`/`DP`
   length-code rule (M9). Not checked: unaligned fullword operands on
   single-word fixed-point RX operations (`L`/`ST`/`A`/`S`/`C`/`CL`/`N`/`O`/`X`/`AL`/`SL`/`M`/`D`).
4. **No DAT.** Storage protection keys are implemented (M8); dynamic address
   translation is not.
5. **No timing.** Instruction execution takes one fetch cycle per instruction
   byte plus fixed decode/execute/commit cycles, and five cycles per
   interruption. No storage access timing, overlap, prefetch or model-specific
   microarchitecture is modelled.
6. **Decimal data and divide exceptions suppress the instruction.** The
   manual terminates a decimal instruction on a data exception and calls the
   result data and condition code unpredictable (p. 40); this core validates
   the captured operands before the first store, so storage, the registers and
   the condition code are unchanged. The same holds for the suppressed
   decimal-divide exception. Recorded as deviation A-11.
7. **Divide and supervisor-call old-PSW addresses.** For the divide exception
   and for `SVC` the core stores the *updated* instruction address and the ILC
   of the instruction, matching the suppressed-check rule of p. 72. The manual
   states the update rule explicitly only for the suppressed operation,
   protection, addressing and specification cases; this choice is recorded as
   assumption A-6.

## 6. Assumption ledger

| ID | Assumption | Why it is an assumption | Validation |
|---|---|---|---|
| A-1 | Storage reads are combinational; a byte is available in the cycle the address is presented. | The manual specifies program-visible behaviour, not access timing. | Later storage/timing milestone; not observable by programs. |
| A-2 | The reset PSW is all zero except the instruction address parameter (`RESET_IA`). | No architectural reset PSW exists; `IPL` reads the IPL PSW from storage. | Replaced by IPL (issue #386) before any OS boot claim. |
| A-3 | An implemented-length but unassigned/unimplemented operation raises code 1 with the instruction address advanced by the ILC. | The manual defines code 1 for *unassigned* opcodes (p. 16); it does not define how a partially implemented machine should report a missing instruction. | Must disappear as the instruction set is completed; tracked by #384. |
| A-4 | Byte operands are read from the aligned word and word operands must be aligned. | The storage port returns an aligned word. | Re-check when specification exceptions are complete. |
| A-5 | The interruption sequence is treated as atomic (no priority nesting). | The manual describes priority ordering between classes (p. 16); with only program interruptions there is no competing request. | Re-check when I/O and external interruptions exist. |
| A-10 | A fetch violation is suppressed (no register or storage change) instead of terminating the instruction. | The manual terminates a fetch-protected operation and calls the results unpredictable (pp. 34, 69); suppression is deterministic. | Revisit when partial-completion cases can be compared against the oracle. |
| A-11 | Decimal data and decimal-divide exceptions leave storage, registers and the condition code unchanged. | The manual terminates these operations with unpredictable results (p. 40); validating the captured operands before the first store is deterministic. | Compare terminated decimal cases against the oracle when its driver is event-aligned. |
| A-12 | EDIT never raises the data exception listed in its instruction summary: an examined high-order sign code terminates the operation (p. 58) instead. The independent emulator raises code 7 there (z/Architecture behaviour), so the oracle case set keeps selectors equal to digits and never exercises the boundary. | The -7 text is the source of record for this design; z/Architecture refines it into a data exception. | Validate against IBM diagnostics (#441) or a Hercules-class oracle. |
| A-13 | An EDIT addressing or protection violation on a consumed source byte raises mid-operation, leaving earlier result stores in place. | The manual terminates the instruction with unpredictable results (pp. 34, 72); stores happen per pattern byte, so the partial field is the deterministic choice. | Compare terminated edit cases against an event-aligned oracle driver. |
| A-14 | Floating-point multiply/divide leave CC unchanged (pp. 48-49) and `HDR`/`HER` do not normalize (p. 49). The independent emulator (`src/fp.js`) deviates from A22-6821-7 by setting CC via `fpStore` on multiply/divide and normalizing `HDR`/`HER`; the oracle suite sets `ignore_cc=True` on FP mul/div cases and uses pre-normalized operands for `HDR`/`HER`, while the self-checking testbench directly checks both architectural rules. | Resolved in favour of the primary IBM manual (A22-6821-7); documented so the oracle difference is never mistaken for an RTL defect. | Cross-check against IBM FP diagnostics (#441) or Hercules. |
| A-9 | An unfetchable instruction (address outside storage, or an odd address) stores ILC 0 in the old PSW. | The manual updates the stored address by the ILC (p. 72) but no instruction length exists when nothing could be fetched. | Validate against the oracle's interrupt-entry mode when it exists. |
| A-8 | An SS operation whose field leaves installed storage is suppressed before its first byte. | The manual terminates such an operation part way, leaving results unpredictable (p. 34); a deterministic suppression is easier to verify. | Revisit when the oracle can compare partial-store cases. |
| A-7 | `TRT` writes general registers 1 and 2 (it has no register fields), and `EXECUTE` stores ILC 2 with the address advanced by four — including when the subject instruction raises an exception. | The manual names "general register 1/2" and states the EXECUTE address rule (p. 67), but OCR damage to the TRT format figure leaves the register encoding to be confirmed. | Validate against the independent oracle (#383). |
| A-6 | Divide-exception and supervisor-call interruptions store an old PSW whose instruction address is advanced by the instruction length. | The manual states that rule for suppressed program checks (p. 72) and says division is suppressed (p. 34), but does not spell out the address for these two classes. | Re-check against an independent emulator (#383) and IBM diagnostics (#441). |

## 7. Model option matrix

The family issue requires model-specific deviations to be preserved. Only the
following are recorded here, and each still needs its primary source (the
model's own Functional Characteristics manual) in issue
[#381](https://github.com/hevangel/ai_engineer/issues/381)/[#382](https://github.com/hevangel/ai_engineer/issues/382):

| Model | Deviation to preserve | Status |
|---|---|---|
| 20 | Reduced instruction set; eight 16-bit general registers instead of sixteen 32-bit | secondary source only (see README); not implemented |
| 22 | Model 30 processor with reduced maximum storage and slower channels | not sourced |
| 25 | Reduced-cost model; program-interrupt and I/O differences | not sourced |
| 44 | Storage-to-storage instructions and five other complex instructions removed; additional scientific instructions | secondary source only; not implemented |
| 67 | Dynamic address translation and virtual memory | not implemented |
| 85, 91, 95, 195 | Cache, out-of-order execution and hardwired control variants | not implemented |

No model may be declared reconstructed from this shared engine alone: it is the
common subset, and each model issue owns its deviations, options and
microarchitecture.

## 8. Related documents

- [sources.md](sources.md) — provenance, hashes, licensing, coverage gaps
- [../plans/implementation_plan.md](../plans/implementation_plan.md)
- [../plans/testplan.md](../plans/testplan.md)
- [../plans/formal_plan.md](../plans/formal_plan.md)
- [../report/2026-11-05-m1-core.md](../report/2026-11-05-m1-core.md)
- [../report/2026-11-08-m2-status-switching.md](../report/2026-11-08-m2-status-switching.md)
- [../report/2026-11-17-m3-fixedpoint.md](../report/2026-11-17-m3-fixedpoint.md)
- [../report/2026-11-18-m4-character-ss.md](../report/2026-11-18-m4-character-ss.md)
- [../report/2026-11-20-m5-translate-execute.md](../report/2026-11-20-m5-translate-execute.md)
- [../report/2026-11-23-m6-addressing-external.md](../report/2026-11-23-m6-addressing-external.md)
- [../report/2026-11-24-m7-fetch-checks.md](../report/2026-11-24-m7-fetch-checks.md)
- [../report/2026-11-25-m8-protection-keys.md](../report/2026-11-25-m8-protection-keys.md)
- [../report/2026-11-27-m9-decimal.md](../report/2026-11-27-m9-decimal.md)
- [../report/2026-11-28-m10-edit.md](../report/2026-11-28-m10-edit.md)
- [../report/2026-12-01-m11-core-completion.md](../report/2026-12-01-m11-core-completion.md)
- [../report/2026-12-01-m12-floating-point.md](../report/2026-12-01-m12-floating-point.md)
- [../report/2026-12-01-m13-channel-io-ipl.md](../report/2026-12-01-m13-channel-io-ipl.md)
- [../report/2026-12-01-m14-peripherals.md](../report/2026-12-01-m14-peripherals.md)
