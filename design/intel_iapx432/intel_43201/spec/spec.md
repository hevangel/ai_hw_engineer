# Specification: Intel iAPX 43201 (GDP instruction decode unit)

**Status: specification in progress. RTL exists for the instruction decoder and
the fetch unit (section 4.1), and for the bus monitor.** This document records
the source-backed instruction-stream contract that the 43201 must decode for
the selected GDP revision. Everything here is transcribed from the primary
source with page references; assumptions are listed in section 7.

## 1. Overview

The iAPX 432 General Data Processor (GDP) is a two-chip 32-bit processor: the
43201 instruction decoder and the 43202 execution unit (data sheet 171873-001,
February 1981, p.1). The 43201 fetches the bit-addressed instruction stream,
decodes operator class, format, operand references and opcode, and passes
microinstructions to the 43202. The repository targets architectural behavior
first; the original 43201/43202 microinstruction interface, microcode and
cycle timing are separate, later milestones.

## 2. Revision and sources

| Ref | Document | Use |
| --- | --- | --- |
| [ARM] | Intel 171860-004, *iAPX 432 General Data Processor Architecture Reference Manual*, Jan 1984 (bitsavers `components/intel/iAPX_432/171860-004_..._Feb84.pdf`) | Normative for Release 3.2 |
| [DS] | Intel 171873-001, *iAPX 43201/43202 VLSI General Data Processor*, Feb 1981 | Pins, bus, early implementation; Release 1.0 era |

[ARM] revision history (p.iii): -001 Release 1.0 (01/81); -002 Release 2.0
(10/81); -003 Release 3.0 (10/82); -004 Release 3.2 (01/84). Preface p.v:
"This manual describes Release 3.2 GDP components, first released in August
1983." **Selected profile: Release 3.2.** Earlier profiles are not mixed into
this specification.

Page numbers below are the manual's printed page labels (PDF page = printed
11-n page + 340 for chapter 11; see the family README for the file).

## 3. Instruction stream

Instructions are variable-length bit strings in an instruction object and are
not byte aligned [ARM p.11-1]. Fields appear in increasing bit address in this
order, least-significant (first consumed) first [ARM p.11-1]:

| Order consumed | Field | Purpose |
| --- | --- | --- |
| 1 | Class | Operator class: order (0–3 operands) and operand lengths |
| 2 | Format | Which operands come from explicit data references and which from the operand stack |
| 3 | Reference | 0–3 data references, or 0–1 data reference followed by a branch reference |
| 4 | Opcode | Operator within the class (absent when the class alone selects it) |

All field diagrams in [ARM ch.11] are drawn MSB to LSB, left to right. The
class codes, and the opcodes within each class, are variable-length codes read
LSB first; they must therefore be suffix-free as printed. This is checked
mechanically (section 6).

Operand lengths: b = 8, db = 16, w = 32, dw = 64, ew = 80 bits [ARM p.11-1].

### 3.1 Class field

46 class codes, 4–6 bits, transcribed in
[`gdp_r32_classes.tsv`](gdp_r32_classes.tsv) from [ARM p.11-2]. Order 0
includes three classes: plain (`000110`), branch (`100110`) and breakpoint
(`111111`). The order-1 branch class `1000` carries a b (boolean) operand.

### 3.2 Format field [ARM p.11-3]

| Order | Op1 | Op2 | Op3 | Explicit refs | Format |
| --- | --- | --- | --- | --- | --- |
| 0 | – | – | – | 0 | none |
| 1 | dref1 | – | – | 1 | 0 |
| 1 | stk | – | – | 0 | 1 |
| 2 | dref1 | dref2 | – | 2 | 00 |
| 2 | dref1 | dref1 | – | 1 | 10 |
| 2 | dref1 | stk | – | 1 | 01 |
| 2 | stk | dref1 | – | 1 | 011 |
| 2 | stk | stk | – | 0 | 111 |
| 3 | dref1 | dref2 | dref3 | 3 | 0000 |
| 3 | dref1 | dref2 | dref2 | 2 | 1000 |
| 3 | dref1 | dref2 | dref1 | 2 | 0100 |
| 3 | dref1 | dref2 | stk | 2 | 1100 |
| 3 | dref1 | stk | dref2 | 2 | 0010 |
| 3 | stk | dref1 | dref2 | 2 | 1110 |
| 3 | dref1 | stk | dref1 | 1 | 1010 |
| 3 | stk | dref1 | dref1 | 1 | 0001 |
| 3 | dref1 | stk | stk | 1 | 0110 |
| 3 | stk | dref1 | stk | 1 | 1001 |
| 3 | stk1 | stk2 | dref1 | 1 | 0111 |
| 3 | stk2 | stk1 | dref1 | 1 | 0101 |
| 3 | stk1 | stk2 | stk | 0 | 1011 |
| 3 | stk2 | stk1 | stk | 0 | 1101 |
| 3 | dref2 | dref1 | dref3 | 3 | 0011 |
| 3 | dref2 | dref1 | stk | 2 | 1111 |

stk: the operand is pushed to or popped from the operand stack. stk1/stk2:
popped from top / next-to-top. The row `dref1 stk dref1 → 1010` is faint on
p.11-3. Table 7-1 on p.7-5 repeats the whole table and prints it clearly; all
rows agree (page image checked).

### 3.3 Reference field [ARM pp.11-4..11-9]

Explicit data references appear in the order Data Reference 1 (lowest
address), 2, 3. Each data reference starts (LSB first) with a 2-bit
**data reference mode**, then a 2-bit **access selection mode**, then a
mode-specific length control bit and fields:

| Data reference mode | Form | Further fields (consumed in order) |
| --- | --- | --- |
| `00` | Scalar | length control (0: 7-bit, 1: 16-bit displacement), access selection field, displacement |
| `01` | Record item | index length control (0: 7, 1: 16 bits), access selection field, index, base indirect reference |
| `10` | Static array element | base length control (0: 0 bits, 1: 16 bits), access selection field, base, index indirect reference (scaled) |
| `11` | Dynamic array element | access selection field, base indirect reference, index indirect reference (scaled) |

| Access selection mode | Field |
| --- | --- |
| `00` | Short direct: 4-bit direct access selector |
| `10` | Long direct: 8-bit direct access selector |
| `01` | Stack indirect: no field; 16-bit indirect access selector popped from the operand stack |
| `11` | General indirect: AS length control (0: 4, 1: 8 bits), displacement length control (0: 7, 1: 16 bits), direct access selector, displacement; the 16-bit indirect access selector is read at that displacement in the selected object |

Indirect reference (supplies a 16-bit base or index value):

| Mode | Form |
| --- | --- |
| `1` (1 bit) | Stack indirect: value popped from the operand stack |
| `10` | Intrasegment: length control (0: 7, 1: 16 bits), displacement into the segment chosen by this reference's access selection |
| `00` | General: AS length control, displacement length control, direct access selector, displacement |

Access selectors [ARM p.11-9]: a direct access selector is a 2-bit ENV
selector (LSB end) plus a 2-bit (short) or 6-bit (long) access index. ENV
`00` = current context access part (ENV 0), `01`/`10`/`11` = entered
environments 1/2/3. A 16-bit indirect access selector is a 2-bit ENV selector
plus a 14-bit access index; in the scan, the `01 for Environment 1` line of
the indirect selector is printed struck through, but ENV 1 is legal (A4).

Branch reference [ARM p.11-9]: 1-bit type (0: relative, 10-bit bit
displacement; 1: absolute, 16-bit bit displacement).

### 3.4 Operators

[`gdp_r32_opcodes.tsv`](gdp_r32_opcodes.tsv) lists all 245 operator rows of
the Opcode Encoding Summary [ARM pp.11-10..11-16] with group, order, operand
lengths, class and opcode. Where the summary and the per-operator descriptions
in [ARM ch.10] disagree, the `ch11_opcode` and `note` columns record both
values and the adopted one (section 7).

### 3.5 Operand order and the operand stack [ARM pp.7-24 to 7-26]

- **Order 2:** form operand 1's address and fetch it, then form operand 2's
  address. **Order 3:** operand 1 address and fetch, operand 2 address and
  fetch, then operand 3 address and store. See A6 for reversed references.
- A move from the stack to an element whose index is also on the stack
  therefore finds the value on top and the index below it.
- Within one data reference, stack-indirect parts are popped in the order
  base, index, access selector. Missing parts are skipped.
- SAVE operators evaluate their data reference first, popping any addressing
  values, then read the top value without popping it. If the destination is
  the stack, the value is duplicated.
- The operand stack is 16 bits wide. A byte takes the low byte of one
  element. Double-byte, word, double-word and extended operands take 1, 2, 4
  and 5 elements, with higher-order parts at higher addresses.
- The stack pointer is the byte offset of the first free byte. A push stores
  and then increments. A pop decrements and then reads.

## 4. Interfaces

[`chip_interface.md`](chip_interface.md) lists the pins with the audit of the
data sheet (A5), and defines the microinstructions, the status lines and the
source format of the ROM. That coding is this project's own. The processor
bus is in the 43204 specification, section 11.

### 4.1 Decoder and fetch unit

| Block | Function |
| --- | --- |
| `intel_43201_fetch` | 64-bit buffer. Reads 4 bytes from even addresses, one read at a time, ahead of the decoder. After a restart at any bit it drops the old stream, also an answer still on its way |
| `intel_43201_decoder` | Takes at most one field a clock and hands over one complete instruction: first bit, length, operator, operand sizes and places, data references, branch reference |
| `intel_43201_field` | Combinational: length and meaning of the next field |
| `intel_43201_tables` | Generated from the tables in `spec/` by `scripts/gen_decode_tables.py` |

The instruction data comes from `intel_43201_monitor`, described with the
[processor bus](../../intel_43202/spec/spec.md#64-processor-bus).

- An instruction is complete before its operands are fetched. This takes more
  time than decoding during execution, but software cannot see it.
- Instead of an instruction, the decoder can report an undefined opcode (A8),
  the end of the object inside the instruction, or a bus error. All three are
  reported only when the bits are needed, so reading ahead never causes a
  fault.
- End of the object is an Instruction Fetch Fault (type 0, 10 0000)
  [ARM pp.7-2, 12-11]. The object cannot supply bits after bit 65535.

### 4.2 Execution

| Block | Function |
| --- | --- |
| `intel_43201_sequencer` | Turns a decoded instruction into microinstructions, then runs the operator's routine |
| `intel_43201_rom` | Generated by `scripts/gen_microcode.py` from `microcode/data.uc`, `float.uc`, `branch.uc`, `object.uc`, `context.uc` and `fault.uc` |
| `intel_gdp_core` | The finished blocks of both chips, joined only by uI15:0, IS6:0 and the processor bus. Its load port sets the registers of one context, until the processor can start itself (stage 10) |

- Built: 220 of the 245 operators, which use 199 of the 224 opcodes. These
  are all 192 data operators, floating point included, all seven branches,
  BREAKPOINT, and 20 object operators: COPY, NULL, AMPLIFY, RESTRICT,
  RETRIEVE TYPE DEFINITION, the inspections, the access environments,
  SET CONTEXT MODE, ADJUST STACK POINTER, CALL and RETURN. Any other operator
  stops the processor and sets `unbuilt_o`.
- After a fault the sequencer sends the Operator ID# [ARM pp.10-2 to 10-8]
  and starts the fault microprogram, which enters the handler of the domain
  or stops the processor (43202 specification, section 6.5 and ledger B40).
  BR, BR_T and BR_F have no ID#; they report 0.
- BR_ISEG, BR_ISEG_WO_TRACE and BR_ISEG_LINK [ARM pp.10-66, 10-67] take the
  trace right of the new instruction object as Trace Enable. BR_ISEG_LINK
  stores its link last, so a fault leaves none behind.
- Branches [ARM pp.7-22, 7-23, 10-65, 10-66]: a relative branch counts bits
  from the start of the branch instruction. Limits: 43202 ledger B36.
- Software that changes its own code sees the change only after a branch,
  because the fetch unit reads ahead. The manual does not cover this case.

## 5. Out of scope for this milestone

Microcode, native cycle timing, electrical behavior and pin compatibility are
separate milestones (family issue #479).

## 6. Verification of this specification

`scripts/check_opcode_table.py` checks the transcribed tables:

- class codes are suffix-free (an LSB-first prefix code);
- every operator's class exists and has that row's order and operand lengths;
- within each class, opcodes are suffix-free; identical encodings are allowed
  only for the same bit operation on equal-width types (Move, Zero, One, Save,
  Equal, Not Equal, Equal Zero, Not Equal Zero) or a documented alias;
- an opcode of `none` is the only operator in its class;
- read LSB first, each class's opcodes leave no gap in the code space (A1).

Result on this table: 46 classes, 245 rows, 0 errors. With the unmodified
Chapter 11 opcodes the checker reports 3 errors: Zero Short Ordinal versus
Zero Short Integer, Decrement Ordinal versus Convert Ordinal to Integer, and
Negate Integer versus Negate Short Real.

Transcription method: the manual's OCR text layer was parsed for both
Chapter 11 and Chapter 10, and the two were compared. Every row where they
disagreed or the OCR was unreadable was checked on the rendered page image.
Pages checked by image: 11-2 to 11-13, and Chapter 10 pages 10-15, 10-20,
10-21, 10-27, 10-29, 10-31, 10-35 to 10-44, 10-49, 10-50, 10-52, 10-53,
10-55 to 10-57, 10-63, 10-64, 10-66, 10-68, 10-70, 10-78, 10-79, 10-81,
10-82, 10-85 to 10-87, 10-93, 10-94, 10-98 to 10-100 and 10-103 to 10-105.
The summary pages 11-14 to 11-16 rely on the two OCR readings agreeing.

### 6.1 Third-party cross-check

`scripts/check_external.py` compares the tables with two transcriptions made
by others from the same manual. It reads their files as text only.

| Source | Compared | Result |
| --- | --- | --- |
| [AdaPX](https://github.com/syunnPC/adapx) `b8afde0`, a Release 3.2 emulator | 46 classes, 224 distinct operators | same, except the five opcodes in A1 |
| [iapx432-image-builder](https://github.com/brouhaha/iapx432-image-builder) `5030287`, Eric Smith's partial 3.2 definitions | 46 classes, 23 formats, 69 operators | same, except class `110011`, a slip in that file (page 11-2 checked) |

Agreement rules out copying errors here. It does not settle contradictions
in the manual, because all three transcriptions share that source.

### 6.2 Comparison with the running emulator

`scripts/check_adapx.py` runs AdaPX (`b8afde0`, processor core only, built
with GNAT 13.3; its own core tests pass) and compares it with this project's
tables. Checked on 2026-12-24 with 500 cases per data operator:

| Compared | Cases | Result |
| --- | --- | --- |
| Length and operator of random instructions: all 245 rows, every format, all reference forms, 32 bit positions | 149,120 | same, except the five opcodes in A1 |
| Meaning of all 21 operand formats, with stack order and stack pointer | 1,921 | same |
| Start: test image and START message, up to the first instruction; two processor IDs, and two images with a missing field that must not start | 4 | as expected |
| Data operators except save: result, fault, unchanged memory and next instruction address, in all precision and rounding modes, with and without the inexact fault | 91,913 | same |

The expected values come from `gdp_model.py` in the 43202 folder, which uses
exact integers and the host's x87 unit. In 74 more cases one remainder step
may not finish; there only the rules every correct step obeys are checked.
13 more cases were run but not compared, because their unnormal operand is
too small to normalize. Thirteen planted errors in the encoder and the model
were found.

This agreement says that this project reads the manual as AdaPX does. The
unnormal, remainder and negative-to-ordinal cases (43202 ledger B26 to B28)
agree by choice, not by evidence. The address that a reference form
computes is compared by [`check_address.py`](../../intel_43202/report/final_report.md#comparison-with-adapx)
in the 43202 folder. Whole instructions, with branches, SAVE and the operand
stack, are compared by `scripts/check_programs.py`
([result](../report/final_report.md#outside-evidence)). Not compared yet: most
object operators and their faults.

## 7. Assumption and discrepancy ledger

- **A1 — Chapter 10 governs opcode conflicts.** [ARM] contradicts itself for
  eight operators. Chapter 10 is adopted because three of the Chapter 11
  values are invalid within Chapter 11 itself:

  | Operator | Ch.11 | Ch.10 (page) | Ch.11 internally invalid? |
  | --- | --- | --- | --- |
  | Zero Short Ordinal | 0000 | 000 (10-20) | yes: Zero Short Integer is 000 |
  | Decrement Ordinal | 1110 | 0110 (10-35) | yes: equals Convert Ordinal to Integer |
  | Negate Integer | 1101 | 0101 (10-40) | yes: equals Negate Short Real |
  | Send | 01111 | 11011 (10-93) | no |
  | Receive | 1011 | 1101 (10-94) | no |
  | Delay Process | 0111 | 0011 (10-99) | no |
  | Send Process | 1111 | 1011 (10-100) | no |
  | Set Process Mode | 11111 | 00111 (10-100) | no |

  The other five rows are all process-communication operators. The encoding
  itself supports chapter 10 for them. Read LSB first, the opcodes of all 36
  classes that have an opcode field fill the code space from zero with no
  gap when chapter 10 is used. With the chapter 11 values, gaps appear in
  exactly two classes, `0000` and `0100`, which are the classes of these
  five operators. The checker now enforces this. The AdaPX emulator uses the
  chapter 11 values for the five, but gives no evidence for the choice
  (section 6.1). **Open:** strong inference, to be confirmed on real
  Release 3.2 object code or hardware.
- **A2 — Aliases.** Convert Ordinal to Integer and Convert Integer to Ordinal
  share ID 88 and class/opcode `1100`/`1110` [ARM pp.10-38, 10-44]. Both
  descriptions fault when bit 31 is set, so they are one operator. Note that
  p.10-38 states the overflow bound as "32,767", where 2^31−1 is plainly
  meant; this is treated as a typo. Move From Embedded Data Value is
  documented as "identical to the INSPECT ACCESS DESCRIPTOR operator"
  (ID 187, p.10-79). The chapter 12 fault table lists different faults for
  the two names. See 43202 ledger B10.
- **A3 — Field order.** Within a data reference, fields are consumed LSB
  first in the order drawn right to left in the [ARM] diagrams. This is the
  stated convention (p.11-1) and is assumed for every diagram.
- **A4 — Indirect access selector ENV 1.** The `01 for Environment 1` entry
  is struck through on p.11-9. ENV 1 is legal in every access selector:
  p.7-21 says the low 2 bits of an indirect access selector select "one of
  the four Environments", and p.3-6 says the same of access selectors in
  general. The operand type on p.10-11 and the direct selector on p.11-9
  also list it, and ENTER ENVIRONMENT 1 exists (ID 197, p.10-85). The strike
  is taken as an editing artifact. **Resolved.**
- **A5 — Data sheet era.** [DS] predates Release 3.2 by two and a half years.
  Checked against the interconnect manual of December 1982, the 43204 and
  [ARM]: no contradiction was found, but not every pin has a later source
  ([`chip_interface.md`](chip_interface.md), section 1). Pins without one are
  kept as printed. ASSUMPTION.
- **A6 — Pop order with reversed data references.** Page 7-25 says stack
  items are popped in the order they are met in the instruction. Page 7-26
  says operand 1's address is formed and its value fetched first. The rules
  conflict for formats `0011` and `1111`, where operand 1 uses data
  reference 2. If both references take addressing values from the stack,
  the result depends on which rule wins. Operand order is adopted, because
  the order-three paragraph states it explicitly. **Open** until checked
  against real code.
- **A7 — Own checker error.** A processor whose checker finds an error enters
  diagnostic mode [ARM p.6-8]. The data sheet documents HERR/ as an output
  only, so it is not known how the processor learns of it. **Open.** Needed
  in stage 11.
- **A8 — Undefined opcodes.** The class codes leave no gap. Seven opcode values
  in four classes are undefined: 0111 and 1111 (class 0000), 01111, 10111 and
  11111 (0100), 1111 (1100), 111 (100011). The manual does not say what
  happens. ASSUMPTION: an Instruction Fetch Fault (0400), before any operand is
  fetched. AdaPX gives different results for different codes, so it does not
  help. Compilers do not produce these codes. **Open.**
- **A9 — One reference for two operands.** ASSUMPTION: the address is formed
  once, so values that it takes from the operand stack are popped once. It fits
  p.7-25, where items are popped in the order in which they are met in the
  instruction, but the manual does not say so directly. An index is scaled by
  the length of the first operand; each operand is then checked with its own
  length and kind of access. AdaPX pops once too, but scales the index again
  for the second operand. This matters only if the lengths differ. **Open.**
