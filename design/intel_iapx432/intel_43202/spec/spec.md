# Specification: Intel iAPX 43202 (GDP execution unit)

**Status: specification in progress. No RTL exists.** This part records
the Release 3.2 object-addressing data structures and fault codes that the
GDP execution unit implements. The instruction encoding shared with the 43201
is in the [43201 specification](../../intel_43201/spec/spec.md). Operator
semantics (chapter 10), the remaining system objects (processor, process,
context, domain, port, carrier and the storage and type objects, pp.9-27 to
9-67), floating point (chapter 8) and the fault data areas (pp.12-1 to 12-8)
are not yet transcribed.

## 1. Sources and revision

Primary source: Intel 171860-004, *iAPX 432 General Data Processor
Architecture Reference Manual*, January 1984, Release 3.2 [ARM]. For the
revision decision, see the [family README](../../README.md). Page references
are the manual's printed labels.

## 2. Object representation [ARM pp.9-2 to 9-5]

- An object is a segment with an **access part** (AP, access descriptors only)
  and a **data part** (DP, ordinary data), separated by the **fence**. AP
  displacements count down from the fence; DP displacements count up. Index
  fields are scaled by the processor: ×16 for object table entries and ×4 for
  ADs.
- A storage segment is 8-byte aligned. Below the visible AP it has an 8-byte
  **segment prefix**: the first 4 bytes hold an image of the segment's
  original AD, written with all rights at creation; the other 4 are
  preserved. Each visible part holds at most 65,536 bytes; the AP holds 0 to
  16,384 ADs. A 0–7 byte DP pad and a 0- or 4-byte AP pad keep 8-byte
  alignment, and the GDP rounds automatically when it creates a segment.
- An interconnect segment has a visible DP only: no pads and no prefix. It
  must be 2-byte aligned and an even number of bytes long.
- ADs are laid out one after another in decreasing physical address, each
  with its least-significant bit at the lowest address. A copy of an AD
  outside an access part is an **AD image**. It can neither be used as an AD
  nor copied into an AP.

## 3. Descriptor layouts

[`gdp_r32_formats.tsv`](gdp_r32_formats.tsv) gives the bit fields of the
access descriptor, embedded data value, object lock, the five object table
entry kinds and the fault code, with page references. Field positions come
from the per-field text ("Bits n - m"), which is unambiguous, rather than
from the scanned diagrams.

Object table entries are 16 bytes. Their kind is decoded from the low 5 bits
[ARM p.9-13]:

| Bits 4:3 | Bit 2 | Bits 1:0 | Entry |
| --- | --- | --- | --- |
| 00 | 0 | 00 | Free entry |
| 00 | 1 | 00 | Header entry |
| 01 | x (OD Valid) | 00 | Interconnect descriptor |
| xx | x | 01 | Reserved |
| xx | x | 10 | Refinement descriptor |
| xx | x | 11 | Storage descriptor |

Object addressing [ARM pp.9-7, 9-14]: AD.directory_index selects a storage
descriptor in the **object table directory**, which locates an object table.
AD.segment_index selects the object descriptor in that table. The object
table directory's entry 0 is a header, entry 1 is the processor object table
OD (indexed by the 8-bit processor ID during qualification), and entry 2 is
the directory's own OD [p.9-13]. Refinement descriptors whose object type is
object table are not supported by the GDP [p.9-12].

Length fields hold the byte length minus one. A storage descriptor AP length
of 0, 1 or 2 means "no access part" [p.9-20]. A DP reference faults when
offset + operand size exceeds the length [p.9-20]. Physical base addresses
are 24 bits.

### 3.1 Object types [ARM pp.9-20, 9-21]

Object type = processor type (bits 71:69) : system type (bits 68:64).
Processor type 000 = all, 001 = GDP, 010 = IP, others reserved. A GDP may
access only types "all" and "GDP".

| System type | Object | Type right 3 | Type right 2 | Type right 1 |
| --- | --- | --- | --- | --- |
| 00000 | Generic | – | – | – |
| 00001 | Object table | – | – | – |
| 00010 | Domain | – | – | – |
| 00011 | Instruction | – | Trace | – |
| 00100 | Context | – | – | Return |
| 00101 | Process | – | – | Set Mode |
| 00110 | Processor | – | – | – |
| 00111 | Port | Send Process | Receive | Send |
| 01000 | Carrier | – | – | Surrogate |
| 01001 | Storage resource (SRO) | – | – | Create |
| 01010 | Physical storage (PSO) | – | – | – |
| 01011 | Storage claim (SCO) | – | – | – |
| 01100 | Dynamic type (DTO) | – | – | – |
| 01101 | Type definition (TDO) | – | – | – |
| 01110 | Type control (TCO) | Refine | Amplify | Create |
| 01111 | Reserved | | | |
| 10000 | Processor communication (PCO) | – | – | Send IPC |
| 10001–11111 | Reserved | | | |

Type rights: [p.9-11], checked against the page image. "–" means the GDP
does not interpret the bit and preserves it.

### 3.2 Object locks [ARM p.9-9]

Lock status 00 = unlocked, 01 = hardware, 10 = long-term software (LOCK
OBJECT / UNLOCK OBJECT), 11 = short-term software (held for one
instruction). The locker ID is the nonzero processor ID in bits 15:8 (bits
7:2 zero) for a hardware lock, or the nonzero process ID for a software lock.
Lock retry is specified in the Object Locking sub-operator [p.10-63]: if the
lock is not free, wait 300 machine cycles and retry, and report failure after
32 retries.

## 4. Fault codes [ARM pp.12-9 to 12-16]

A 16-bit fault code. TTTT (bits 8:5) gives the type:

| TTTT | Mnemonic | Faults |
| --- | --- | --- |
| 0000 | FF | All others (type 0 list) |
| 0001 | IP | Instruction pointer overflow on a relative branch |
| 0010 | TS | Object type or object table entry type test |
| 0100 | SO | Segment overflow |
| 0101 | MO | Memory overflow (physical address ≥ 2^24) |
| 0110 | RR | Read rights |
| 0111 | WR | Write rights |

TTTT values 3 and 8 to 15 are undefined. Types 1–7 are process-level faults.

- **Type 0** (`xxxxx LL 0 | 000 x EEEE`): LL is the fault level (00
  context, 01 process group 1, 10 process group 2, 11 processor) and EEEE
  identifies the fault within the level. The full list is in
  [`gdp_r32_faults.tsv`](gdp_r32_faults.tsv), transcribed from the page
  images of pp.12-11 and 12-12.
- **Type 2** (`Z Q xxxxx 0 | 010 KKKKK`): Z = 0 means an OTE kind test, and
  KKKKK is the expected low 5 bits of the entry (for a storage descriptor:
  Allocated, DP Valid, OD Valid, 11). Z = 1 means an object type test, and
  KKKKK is the expected system type. Q = 1 means the fault arose during
  object table qualification, and the fault displacement then holds the
  directory index [p.12-12, 12-13].
- **Types 4–7** (`Z W AAA xx T | TTT x SSSS`): W = 0 read, 1 write. AAA and
  Z give the access kind: 0xx storage DP; 110/Z=0 storage AP; 100 access
  environment; 110/Z=1 interconnect; 111 operand stack. SSSS names the
  segment: 0000 context AP, 0101 processor object, 0111 process object,
  1000 instruction object, 1010 defining domain, 1011 process carrier,
  1100 context DP, 1101 object table directory, 1110 object cache,
  1111 object table cache. Other values are undefined [pp.12-14, 12-15].

`python3 scripts/check_formats.py` checks the tables: fields within width,
no overlapping fields and well-formed fault encodings. Current result: 9
structures, 63 fields, 50 type-0 faults, 0 errors.

## 5. Assumption and discrepancy ledger

- **B1 — Shared type-0 encodings.** Up to six type-0 faults share one LL
  EEEE value (for example 01 0101). The manual prints it this way, so the
  fault code alone does not identify the fault. Whether other fault-area
  fields tell them apart is **open** and must come from the fault area
  formats (pp.12-1 to 12-8).
- **B2 — Domain Access Index Overflow appears twice** in the type-0 list:
  01 0010 and 01 1010 [p.12-11]. Unresolved; both values are recorded.
- **B3 — Bus Error encoding.** The type-0 list gives Bus Error as 11 0000
  [p.12-12], but the General Fault Groups table lists Bus Error under
  Memory Reference Faults as 01 0010 [p.12-16]. Unresolved.
- **B4 — Completed bit.** Bit 112 of a storage descriptor is both the
  Completed flag and the Delete Rights position of the TDO-AD image.
  [p.9-21] says the image is never used in place, and Delete Rights is
  forced to 1 when it is copied into an AP. The model must apply that
  forcing.
- **B5 — Refinement object type.** The refinement descriptor's object type
  text is truncated in the scan [p.9-23]. It is assumed to use the same
  encoding as the storage descriptor (bits 71:69 processor type, 68:64
  system type).
