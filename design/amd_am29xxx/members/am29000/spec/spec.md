# Specification: AMD Am29000 — Streamlined Instruction Processor

**Status: derivation in progress.** This document seeds the device
contract from the datasheet; each section records its source page.
Sections marked `[derive]` still need the detailed contract pulled from
the cited pages before RTL is written against them.

Source: Am29000 Data Sheet, Publication # 09075 Rev. C Amendment 0
(November 1989), in the 1990 *29K Family Data Book*, pages 1-3..1-111.
Extraction and renders: `references/README.md`.

## 1. Device identity

- Full 32-bit, three-bus RISC processor, CMOS, 23 MIPS sustained at
  33 MHz; 33/25/20/16 MHz grades (p. 1-3).
- First introduced: 1988 (the 1987 *Am29000 User's Manual* documents
  the processor; the datasheet chapter here is the 1989 Rev. C
  amendment — the manual, not the later data book, carries the
  introduction year evidence; `[verify year from the 1987 manual
  front matter]`).
- Packages: 169-lead PGA (141 signal, 27 power/ground, 1 alignment
  pin), 164-lead CQFP, 141 signal pins (p. 1-7).

## 2. Architected resources (datasheet distinctive characteristics, p. 1-3)

- 192 general-purpose registers (banked procedure windows over the
  physical register file; `[derive: register-file model,
  pp. 1-37..1-53]`).
- 64-entry memory-management unit (TLB) with demand paging over a
  4-gigabyte virtual address space (`[derive: pp. 1-84..1-88]`).
- 512-byte Branch Target Cache (instruction cache) (`[derive: the
  datasheet's instruction-access model]`).
- Four-stage pipeline; concurrent instruction and data accesses
  (`[derive: pp. 1-21 ff]`).
- Burst-mode access support; demultiplexed pipelined address,
  instruction and data buses; byte/half-word accesses with on-chip
  byte alignment (`[derive: pp. 1-66..1-74, 1-89..1-99]`).

## 3. External interface

### 3.1 Pin inventory (PGA pin designation, p. 1-10; pin description pp. 1-17..1-19)

141 signal pins (169-lead PGA; pin D-4 is the alignment pin). All
outputs except MSERR may be three-stated by Test mode; the
three-state/bidirectional outputs below are disabled while the
processor grants the channel to another master (p. 1-17).

| Group | Pins | Type |
| --- | --- | --- |
| Address bus | A31–A0 | three-state output, synchronous (byte address; first address of a burst) |
| Data bus | D31–D0 | bidirectional, synchronous |
| Instruction bus | I31–I0 | input, synchronous |
| Clocks | SYSCLK, PWRCLK, INCLK | INCLK used when the processor drives the system clock |
| Reset / test | RESET (input), TEST (input), PIN169 (alignment, D-4) | |
| CPU control | CNTL1–CNTL0 (asynchronous: 00 Load Test Instruction, 01 …) | |
| Data channel | DREQ, DREQT1, DREQT0, DRDY, DERR, DBREQ, DBACK, RW, PIA, BINV, BREQ, BGRT, LOCK | synchronous |
| Instruction channel | IREQ, IREQT, IRDY, IBREQ, IBACK, IERR | synchronous |
| Coprocessor | CDA (coprocessor data accept; substitutes for DRDY on transfers to the coprocessor) | |
| Interrupts | INTR2–INTR0 (asynchronous, INTR2 highest priority) | |
| Traps | TRAP (three-state output), WARN (input) | |
| Status / mode outputs | STAT2–STAT0 (processor status), SUP/US (supervisor/user), OPT2–OPT0 (option control, bits 18–16 of a load-mode LCTL), MPGM1–MPGM0 (MMU programmable, PGM bits of the TLB entry) | |
| Master/slave | MSERR (output, synchronous; comparison result — the only output never three-stated) | |
| Power | 27 VCC/GND (PGA) | |

`[derive: CNTL1-0 remaining encodings, OPT encodings table, IREQT
address-space encoding, per-pin cycle relationships — pp. 1-18..1-19]`

### 3.2 Bus organization

Three-bus organization: pipelined address bus, instruction bus, data
bus — demultiplexed, so instruction fetches and data accesses proceed
concurrently (p. 1-3).

### 3.2 Channel protocols (pp. 1-89..1-99) `[derive]`

- User-defined signals; instruction accesses; data accesses; error
  reporting.
- Access protocols: simple, pipelined, burst-mode (with burst-count
  sequencing); arbitration; BINV access cancellation; LOCK behavior;
  bus sharing; channel behavior for interrupts/traps; initialization
  and reset.

### 3.3 Clocks, master/slave, coprocessor (p. 1-35)

- SYSCTL clocking, master/slave operation, coprocessor attachment
  (the Am29027 attaches to the instruction/data buses) — `[derive]`.

### 3.4 Test/development interface (p. 1-35) `[derive]`

## 4. Programming model (pp. 1-21..1-56) `[derive]`

- GPRs, current-process pointer, memory-management registers, channel
  control registers, trap/interrupt state, debug registers.
- Supervisor/user modes (p. 1-36).
- TLB registers (pp. 1-54..1-56).

## 5. Instruction set (pp. 1-57..1-63) `[derive]`

Groups: integer arithmetic, compare, logical, shift, data movement,
constant, floating-point (via the Am29027), branch, miscellaneous;
reserved encodings. Execution semantics per instruction are carried by
the 1987 User's Manual; the datasheet fixes cycle behavior and pipeline
effects.

## 6. Data formats and external accesses (pp. 1-64..1-74) `[derive]`

Integer data types; floating-point data types; special values;
external data accesses; addressing and alignment; byte and half-word
accesses.

## 7. Interrupts and traps (pp. 1-75..1-83) `[derive]`

Interrupt/trap model, wait mode, vector area, handling sequences, WARN
trap, sequencing, exception reporting and restarting, arithmetic
exceptions, exceptions during handling.

## 8. Memory management (pp. 1-84..1-88) `[derive]`

TLB organization, address translation, reload, entry invalidation.

## 9. Reset (p. 1-99) `[derive]`

## 10. Electrical (pp. 1-101..1-109)

Operating ranges, DC characteristics, switching characteristics and
waveforms — timing contract for the channel protocols `[derive:
cycle-to-signal timing tables]`.

## 11. Verification strategy (summary; details in plans/)

- Exact external oracle (Python) derived from the datasheet text + the
  1987 User's Manual, with a table-transcription self-check — the same
  flow as the am29027 member.
- Third-party cross-reference: the surveyed nanochess Am29000 emulator
  (`work/am29xxx_refs/_survey/nanochess_am29000`) grounds the
  independent-oracle requirement (issue #158 acceptance; per the
  escaped-defect rules in the repo AGENTS.md, CPU-class members need a
  real-software regression and an externally derived reference).
- Differential + lockstep harness against the oracle; lint, formal and
  synthesis gates via the member scripts.

## 12. Assumption ledger

Entries are appended here as RTL behavior is pinned; every entry is
marked `ASSUMPTION:` in the RTL and cites its source page or the
convention that fills a datasheet gap.

- ASSUMPTION (provisional): introduction year 1988 pending the 1987
  manual front-matter check.
