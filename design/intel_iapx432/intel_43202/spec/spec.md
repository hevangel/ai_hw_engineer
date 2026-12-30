# Specification: Intel iAPX 43202 (GDP execution unit)

**Status: specification in progress. RTL exists for the processor bus (section
6.4), object addressing (3.3), all data operators and 20 object operators
(6.5).** This part records
the Release 3.2 object-addressing data structures and fault codes that the
GDP execution unit implements. The instruction encoding shared with the 43201
is in the [43201 specification](../../intel_43201/spec/spec.md). The
data-operator results and faults are in section 6. Floating-point
formats, operand validity and signed zeros are in section 6.2.
Fault levels, fault areas, per-operator fault lists and tracing are in
sections 5.1 to 5.3. Every object operator's algorithm is condensed in
[`object_operators.md`](object_operators.md).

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

### 3.3 Object addressing [ARM pp.3-6 to 3-12, 7-27, 7-28, 9-5 to 9-26, 12-9 to 12-16]

How the 43202 gets from an access selector to a physical address, with all
checks in order. The first check that fails gives the fault. The manual names
the faults; where it does not give their order, the order is this project's
ASSUMPTION (B29). [`gdp_address.py`](../scripts/gdp_address.py) is the
reference model of this section.

**1. The access descriptor.** The low 2 bits of the selector name an
environment, the other 14 an AD in its access part.

| Check | Code |
| --- | --- |
| The environment exists | 0200 |
| ENV 1 to 3: the environment's AD has read rights; to change the AD, also write rights | 20C0, 60E0 |
| The environment is allocated and not an interconnect object | 0201 |
| Its processor type is "all" or GDP | 8040 |
| The AD lies in the access part: ENV 0 | 3080, change 7080 |
| The same: ENV 1 to 3 | 2080, change 6080 |
| Its address is within 24 bits | as above, with memory overflow: 30A0, 70A0, 20A0, 60A0 |

Then the environment is marked Accessed, or Accessed and Altered, and the AD
is read. For an operand the AD must be valid (0200) and have read rights
(20C0) and write rights (60E0) as needed.

**2. The object table**, unless the table cache has it.

| Check | Code | Selector and displacement |
| --- | --- | --- |
| Directory entry within the directory; within 24 bits | 008D; 00AD | 16 x directory index, twice |
| Entry is a valid, allocated storage descriptor with a data part | 405F | Segment index, directory index |
| System type 1 (object table), processor type "all" or GDP | C041 | Segment index, directory index |
| Table entry within the table; within 24 bits | 008F; 00AF | 16 x directory index, 16 x segment index |

**3. The object descriptor**, for an operand only if the data object cache
does not have it. These faults give the segment index and directory index of
the AD, or of the base object if that one is wrong.

| Check | Data operand | Object register (`RES`) |
| --- | --- | --- |
| Refinement | Valid and with a data part, else 004E | Valid, else 0201 |
| Storage descriptor | Valid, allocated, with a data part, else 005F | Valid, else 0201 |
| Other kinds | 005F | 0057; 0201 if OD Valid is 0; interconnect allowed |
| Interconnect object wanted | - | 004C |
| Base of a refinement | Storage descriptor, checked as above | Storage descriptor, else 0057 |
| Refined parts within the base object (B34) | Data part 008E | Data part 008E, access part 308E |
| Processor type "all" or GDP, of the refinement and of its base | 8040 | Checked at the access |
| System type, if the microprogram asks for one | - | 8040 + type |

`RES` accepts objects of other processors and objects that are swapped out,
because their ADs may be copied and their levels compared. An access through
the register then checks: allocated and with a data part (005F, or 004E for a
refinement), allocated for an access part (0057), processor type (8040).
After a fault the register keeps its old object.

**4. The access.** Offset plus length must lie within the part (length fault,
2080 or 6080 for operands, B31) and within 24 bits (20A0, 60A0). Then the
object is marked. Displacements add modulo 65,536 and an index is scaled by
the operand length, by 16 for 10-byte operands. A bus error gives 0600.

Interconnect objects: a register without one 004C, odd displacement 0206, odd
base 0205, rights B0C0 or F0E0, length B080 or F080, memory B0A0 or F0A0.

Segment names in the fault code: `S0` is the context (data part 1100, access
part 0000), `S4` the process 0111, `S5` the processor 0101, `S6` the
instruction object 1000, `S7` the directory 1101 [p.12-15]. All other
registers count as reached by an access selector (B31).

## 4. System objects [ARM pp.9-27 to 9-68]

[`gdp_r32_system_objects.tsv`](gdp_r32_system_objects.tsv) lists every
processor-interpreted access-part slot (AD index) and data-part field (byte
range) of the 16 system object kinds, with pages. The bit fields of the
status words, the message queuing value, the storage block specifier and the
type control object data part are in `gdp_r32_formats.tsv`. Points the RTL
must respect:

- **Processor object.** The AP holds 20 ADs: current process and processor
  carriers, the local and global PCOs, the object table directory, the
  dispatching, delay and per-mode (normal, alarm, reconfiguration,
  diagnostic) carriers and ports, a 2-AD fault access area, the generic TDO
  and global constants. The processor status gives the processor state
  (0 initialization to 5 suspension), dispatching mode, Stopped-by-IPC,
  global IPC accept, and the 8-bit processor ID. The ID is read from
  interconnect address 0 when the first local IPC arrives after INIT
  [p.9-31].
- **Processor communication object.** It holds the IPC message code (bytes
  2–3), the response count, the processor count (1 in a local PCO) and the
  processor ID (0 in a global PCO). Codes [p.9-34, page image]: 0 wakeup,
  1 start, 2 stop, 3 accept global IPCs, 4 ignore global IPCs, 5 requalify
  object table cache, 6 reset processor, 7 requalify processor, 8 requalify
  process, 9 requalify context, 10 requalify data object cache, 11–14 enter
  normal, alarm, reconfiguration or diagnostic mode. Codes 0–7 are common to
  GDPs and IPs; codes 8–14 are ignored by IPs [p.9-33].
- **Process object.** The process control area (bytes 0–47) holds the lock,
  current allocation level (incremented by CALL, decremented by RETURN),
  the context-list lengths, the allocation fault area, the period count
  (all ones = never rescheduled), the service period, the process status,
  the process clock, the entered ENV 1–3 levels (all ones when null) and the
  process ID (low 2 bits 00). The context fault data area is bytes 48–95.
- **Context object.** AP slots: 0 the context itself, 1 global constants,
  2 context message, 3 defining domain, 4 local constants, 5–7
  environments 1–3, 8 calling context, 9 context link, 10 top of descriptor
  stack, 11 top of storage stack, 12 static link, 13 interprocess message.
  DP: context status (precision and rounding control in bits 15:12), the
  operand stack pointer (byte offset, kept 16-bit aligned; the stack grows
  upward), the current instruction object DAI, the instruction pointer (bit
  displacement), and the trace control data area. The SP, DAI and IP are
  undefined while the context is active or faulted [p.9-46].
- **Domain and instruction objects.** Domain AD 0 and AD 1 are the fault
  and trace handlers, entered at bit 64. An instruction object DP is at
  most 8,192 bytes; the first instruction is at bit 64. Its header holds the
  context DP length − 1 (≥ 15), the context AP length − 1 (≥ 63), the even
  initial operand stack pointer, and the local constants DAI. The GDP
  fetches 32-bit units aligned on 16-bit boundaries, so software rounds the
  object to a 16-bit boundary plus 32 bits [p.9-49].
- **Port and carrier objects.** A port has carrier queue head and tail ADs
  (AD 0–1) and a message queue access area from AD 2 (checked on the page
  image). Its DP holds the port type (FIFO, priority, deadline within
  priority, delay), free-list and queue head and tail byte offsets, the port
  time, and 6-byte message queue entries from byte 16. A carrier has nine
  AD slots (next carrier, current, second and save ports, second, blocked,
  incoming and carried message ADs, PCO), its status, the blocked and
  second-port queuing values, and, in process carriers only, the fault
  restart and fault data areas.
- **Storage and type objects.** SRO: PSO, OT header and SCO ADs, and the
  allocation level (a null SCO means an unlimited claim). SCO: a 32-bit claim,
  reduced indivisibly on allocation. PSO: block indices (≥ 1) and 16-byte
  storage block specifiers from byte 16 (8-byte aligned addresses up to
  2^24, plus Last and Dirty bits). TDO and DTO have no processor-interpreted
  fields. A TCO has a defining TDO AD and one data word whose rights are
  ORed in on AMPLIFY RIGHTS; it also gives the type-testing control and the
  object type used by CREATE TYPED OBJECT and CREATE TYPED REFINEMENT.
- Refinements are not supported for object table, instruction, port, SRO
  and TCO objects. Typed refinements of domains are supported, but a
  context's defining domain cannot be a refinement [pp.9-12, 9-48 to 9-67].

## 5. Fault codes [ARM pp.12-9 to 12-16]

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
no overlapping fields and well-formed fault encodings. It also checks that system-object slots and fields do not overlap and that DP
fields are 16-bit aligned. Section 6 describes the data-operator checks.
Current result: 21 structures, 115 fields, 50 type-0 faults, 113
system-object fields, 276 data-fault rows for 192 operators, 6 fault
areas, 0 errors. An injected overlap is
reported, which confirms that the check runs.

### 5.1 Fault levels and fault areas [ARM pp.12-1 to 12-9]

There are three fault levels [p.12-1]:

- **Context level.** The Context Fault Data Area of the process object is
  filled in and Context Faulted is set in the process status. Then, in
  effect, an intersegment branch is taken to offset 64 of the fault
  instruction object, which is AD 0 of the defining domain.
- **Process level.** The processor is preempted. The Process Fault Data
  Area in the process carrier is filled in and Process Faulted is set. The
  carrier's Second Port AD is copied to its Save Port AD. The carrier is
  sent to the process's Fault Port, and the processor then dispatches
  normally at its current dispatching port.
- **Processor level.** The Processor Fault Access and Data Areas of the
  processor object are filled in. A process that is not process-faulted is
  preempted and forwarded to its carrier's second port. If the current
  process is already process-faulted, the processor carrier's Message
  Received bit is set and its incoming message references that process.
  The processor then switches to Diagnostic mode and dispatches at the
  Diagnostic Dispatching Port.

[`gdp_r32_fault_areas.tsv`](gdp_r32_fault_areas.tsv) gives the fault area
layouts; the page images were checked. The 48-byte Fault Data Area is
common to all three levels:

| Bytes | Field |
| --- | --- |
| 0–1 | Faulted instruction object DAI |
| 2–3 | Post-instruction IP (undefined if the fault came during decode) |
| 4–5 | Pre-instruction IP |
| 6–7 | Post-instruction SP |
| 8–9 | Pre-instruction SP |
| 10–11 | Fault status |
| 12–13 | Process status |
| 14–15 | Processor status |
| 16–17 | Faulted operator ID (0 if the fault came during decode) |
| 18–19 | Fault code |
| 20–21 | Fault access selector |
| 22–23 | Fault displacement |
| 24–27 | Reserved |
| 28–37 | Second fault data item |
| 38–47 | First fault data item |

The fault data items are 10 bytes, so they hold a temporary real. If the
GDP's 16-bit top-of-stack register was occupied, the corresponding "stack
full" bit of the fault status is set and the saved SP must be incremented
by 2. The fault status (`fault_status` in `gdp_r32_formats.tsv`) has these
fields:

- Result Destination (bit 0): 0 = stack, 1 = memory.
- Inexact Result (bit 1).
- Pre- and Post-instruction Stack Full (bits 2 and 3).
- Execution Phase (bits 15:12). 0 means the instruction can be re-executed
  without repair.

The other areas are:

- Processor Fault Access Area: processor AP 8 (carrier) and 9 (port).
- Process Fault Access Area: process AP 8 (current carrier, or the new AD
  after an allocation fault), 9 (port) and 10 (surrogate carrier).
- Allocation Fault Area: process DP 8 to 15. It holds the SRO AD image
  (0 = the process allocation stack), the destination access selector and
  the destination displacement.
- Process Fault Restart Area: carrier DP 16 to 23. It holds the restart
  status, SP, instruction object DAI and IP. If the Restart Boolean
  (bit 0) is set when the process is bound, the three context fields are
  copied into the current context. The whole status word is copied into
  the process status, so the Restart Boolean lands in Unbound. The GDP
  then clears the Restart Boolean.

The fault data area sits at processor DP 16, at process DP 48 (context
level) and at carrier DP 24 (process level). `check_formats.py` checks two
things. Each area's fields must tile its span with no gaps or overlaps.
Each area's span must also equal the system-object slot recorded from
chapter 9. With the printed chapter 9 label 24–70 restored, the size
check reports the mismatch.

### 5.2 Fault groups and object operator faults [ARM pp.12-16, 12-29 to 12-34]

[`gdp_r32_object_faults.tsv`](gdp_r32_object_faults.tsv) holds 205 rows,
each image-checked. They cover:

- the general fault groups, which can occur anywhere (memory reference,
  instruction fetch, data-part and object-table cache qualification,
  access environment altered);
- the sub-operator groups (store AD, object qualification, descriptor and
  segment allocation, port operation, context and process qualification);
- the non-instruction interfaces (initialization, IPC, idle, process
  binding and selection);
- the fault list of every object operator, keyed by 43201 mnemonic.

A `<Group>` item includes that group. A parenthesised object, as in
`<Object Qualification Faults (Port)>`, gives the object the type-2 test
expects. Encodings are LL EEEE for type 0 and Z KKKKK for type 2.

`scripts/check_object_faults.py` checks these pages against four other
transcriptions:

- **Opcode table:** all 53 object operators have a fault list, and no
  unknown operator has one.
- **Type 0 list:** every type 0 item names a fault in the list with the
  same encoding.
- **Object type table:** every object-type test (Z = 1) uses the system type
  of the object it names.
- **Object table entry kinds:** every entry-kind test (Z = 0) decodes to a
  defined entry kind. For example, the interconnect test `0 01100` decodes
  to "interconnect descriptor, OD valid".

The script also checks that every group reference resolves. It also checks that
[`object_operators.md`](object_operators.md) has one algorithm section per
object operator, with the description page given in the opcode table. The
manual's own discrepancies (B3, B15 to B18) are reported as KNOWN; anything
else fails. Result: 0 errors. A changed type 0 code, a changed type-test code
and a deleted operator list are each reported (3 FAIL lines).

### 5.3 Tracing [ARM pp.12-35 to 12-37]

On a trace event, the GDP records the instruction object DAI, the IP and a
trace event code in the context's Trace Control Data Area. It then, in
effect, takes an intersegment branch to bit displacement 64 of the trace
instruction object, which is AD 1 of the defining domain. It always forces
trace enable off when entering the trace routine.

Trace mode (process status bits 5:4, set by SET PROCESS MODE) works as
follows:

| Mode | Trace events |
| --- | --- |
| 00 none | None |
| 01 fault | Before the first instruction of a context-level fault handler |
| 10 flow | As fault mode; after each instruction that changes the instruction object (intersegment branches, CALL, CALL THROUGH DOMAIN, RETURN, RETURN AND FAULT); also before RETURN and RETURN AND FAULT |
| 11 full | As fault mode; before every instruction |

Events occur only while the process executes an instruction object
*open for tracing*, which means one reached through an AD with trace
rights. The instruction-object type right 2 is "Trace" (section 3.1). The
ordering rules for moving between open and closed objects [p.12-36] are:

- **Full mode, closed to open:** the first event comes before the first
  instruction in the open object.
- **Full mode, open to closed:** the last event comes just before the
  transferring instruction.
- **Flow mode:** an event comes before the first instruction in any open
  object, whether or not the transferring instruction was in an open
  object.
- **Flow mode, RETURN:** an event comes before a RETURN executed in an open
  object (code and full mode: B51). If the RETURN lands in an open object, another event comes
  before the instruction following the CALL.

The Trace Control Data Area is context DP 8 to 13 (`gdp_r32_fault_areas.tsv`).
It holds the trace DAI (bytes 8–9), the trace IP (10–11) and the trace
event code (12–13). The event codes are:

| Code | Meaning |
| --- | --- |
| 1 | Resume with BRANCH INTERSEGMENT WITHOUT TRACE to DAI:IP |
| 2 | Resume with RETURN |
| 3 | Resume with RETURN AND FAULT |
| 4 | Fault trace; DAI and IP not recorded |
| 5 | BREAKPOINT executed |

`check_formats.py` checks that this area tiles the ch.9 context slot.

## 6. Data operator semantics [ARM ch.8, ch.10, pp.12-17 to 12-28]

[`gdp_r32_data_faults.tsv`](gdp_r32_data_faults.tsv) is the chapter 12
data-operator fault table. It has one row per (operator, fault), keyed by the
43201 mnemonic. It was transcribed from the text layer, and each page
(12-18 to 12-28) was checked against its rendered image. The manual's
operator name is kept as printed, so "Range Check" appears where chapter 10
says Move in Range (MIR). All data-operator faults are type 0 (FF), with
LL EEEE values Domain Error 00 0000, Overflow 00 0001, Underflow 00 0010 and
Inexact 00 0011 [p.12-17]. The number after a fault gives the exceptional
result left in the First Fault Data Item [p.12-17]:

| Note | Exceptional result |
| --- | --- |
| (1) | Undefined |
| (2) | The single source operand |
| (3) | Correct significand, wrapped-around exponent |
| (4) | Fault raised only if the inexact control bit in the process status is set; the item holds the result |

Domain Error carries no note number. Chapter 8 explains why: every Domain
Error is a pre-operation fault, so no result exists (section 6.2).

Rules taken from chapter 10 and the table:

- **Character, short ordinal and ordinal** arithmetic is unsigned and
  raises Overflow(1) when the true result leaves the range, including
  increment of the maximum and decrement of zero. Logical, compare, move,
  extract, insert and significant-bit operators never fault [pp.12-18 to
  12-21].
- **Short integer and integer** arithmetic raises Overflow(1) on range
  exit. That covers negating, or dividing by −1, the most negative value.
  Division truncates toward zero. The remainder takes the dividend's sign
  [p.10-41]. Divide and remainder by zero raise Domain Error.
- **Move in Range** (MIR_SI, MIR_I; no opcode field) takes a packed bound
  pair in operand 1: lower bound in the low half, upper bound in the high
  half. If operand 2 is below the lower bound, Underflow(1) is raised; if
  it is above the upper bound, Overflow(1) is raised. Otherwise the value
  is copied to operand 3 [pp.10-30, 10-43; pp.12-20, 12-22].
- **Conversions.** Narrowing integer conversions raise Overflow(2). CVT_O_I
  raises Overflow(2) when bit 31 is set. Temporary real to integer, short
  real or real raises Overflow(2) or Underflow(2) on range or exponent
  limits, and Inexact(4). See B10 for the conflicting CVT_I_O entry.
- **Bit-field specifier** (EXT, INS): byte 0 is the beginning bit, byte 1
  is the width minus 1. Short-ordinal operators use only the low 4 bits of
  each byte; ordinal operators use the low 5. A field that runs past the MSB
  wraps to bit 0 [pp.8-4, 8-5, 10-11]. Extract zero-fills the high bits.
  Insert ignores the source bits above the field.
- **Significant bit**: the bit number of the most significant 1. A zero
  operand gives 16 for SIG_SO [p.10-22] and 32 for SIG_O [p.10-34].
- **Index Ordinal** (IDX_O): the index is scaled by 2^k, where k is the low
  4 bits of operand 1's low half. Bits 10:0 of the scaled index become the
  displacement. The next 14 bits are added to the access index of the base
  access selector in operand 1's high half, and the bits above are ignored.
  These are bits 24:11 (ASSUMPTION B12). The page prints bits 12 through 25
  [p.10-36].
- **Floating point.** Every short-real and real arithmetic operator,
  including SR+SR, produces a **temporary-real** result [p.10-45 onward].
  So same-type SR and R add, subtract, multiply and divide list only Domain
  Error and Inexact(4). Forms with a temporary-real operand also list
  Overflow(3) and Underflow(3) at the temporary-real exponent limits (true
  exponent > 16,383 or < −16,382). These operators, Square Root and the
  temporary-real conversions to integer, ordinal, short real and real use
  the Rounding control (R). The arithmetic forms also use Precision (P);
  the conversions do not. Compare, negate, absolute value and conversions
  to temporary real use neither, but fault on invalid operands. The
  temporary-real compares also fault on unnormalized operands
  [pp.12-23 to 12-28]. Operand validity rules are in section 6.2.

The checker confirms that the table and the 43201 opcode table agree. Every
data operator in [`gdp_r32_opcodes.tsv`](../../intel_43201/spec/gdp_r32_opcodes.tsv)
has a fault entry. Every mnemonic in the fault table exists there. Each
fault takes a legal note number. Each operator has one set of R/P marks,
and Inexact appears only on rounding operators. A test that deleted one
operator and corrupted another produced 4 FAIL lines.

### 6.1 Port sub-operators [pp.10-90 to 10-92]

The SEND and RECEIVE families run the shared sub-operators. Surrogate
Common prepares a surrogate carrier. It follows a refinement to the base
carrier and locks it (Carrier Lock Fault). It writes the destination port
AD into the carrier's Second Port. With a null destination it sets Null
Surrogate Destination and clears First Port Done. Otherwise it clears both
bits. It raises the Level Fault unless the port, destination port and
carrier levels are equal.

Send Common locks the port (Port Lock Fault on failure) and takes one of
three cases:

1. **Queue not full, no carrier waiting for a message.** Enqueue the
   message. Unlock the current carrier if First Port Done or Null Surrogate
   Destination is set. Set First Port Done and unlock the port.
2. **Queue empty, a carrier waiting.** Make the same carrier-unlock check.
   Dequeue the waiting carrier and write the message AD into its Incoming
   Message slot. Set its Message Received and Unblocked bits, set First
   Port Done and unlock the port. Then send a Wake-Up IPC if it is a
   processor carrier; otherwise forward it to its second port.
3. **Queue full (Head of Free Entry List = 0).** Store the message AD and
   queuing value in the carrier's Blocked Message and Blocked Queuing Value
   slots, enqueue the carrier and unlock the port. A conditional send
   instead unlocks and returns unsuccessful.

Receive Common mirrors this:

1. **Queue not empty, no blocked sender.** Dequeue a message into the
   carrier's Incoming Message slot and set Message Received and Unblocked.
2. **Queue full, a blocked sender.** Do the same as case 1, then dequeue
   the blocked carrier. Enqueue its Blocked Message using its Blocked
   Queuing Value, null its Blocked Message slot, and forward it to its
   second port.
3. **Queue empty.** Clear Message Received and Unblocked, then enqueue the
   carrier. A conditional receive returns unsuccessful.

Cases 1 and 2 set First Port Done. Two points are not stated and are
modelled as follows (ASSUMPTION D2). First, the cases are taken as
exhaustive given port invariants: a message waiting while a receiver waits,
or a sender blocked while the queue is not full, should not arise. Second,
Send Common's processor-carrier test names a "Carried Object Type" field.
Carrier status has no field by that name. Its Carrier Type field (bits 1:0,
00 = processor carrier) [p.9-57] is assumed. The queue arithmetic of Enqueue/Dequeue Message names only
the "corresponding" AD for a queue entry, so B9 stays open.

### 6.2 Floating point [ARM pp.8-6 to 8-25]

The formats follow the 1981 IEEE P754 draft 8.0. Short real and real are
IEEE single and double, with an implicit leading bit. Temporary real is an
80-bit double-extended format with an explicit leading bit (bit 63). The
bit layouts are in [`gdp_r32_formats.tsv`](gdp_r32_formats.tsv)
(`short_real`, `real`, `temporary_real`). The exponent biases are 127, 1023
and 16383 (Table 8-2). The normal true-exponent ranges are −126..127,
−1022..1023 and −16382..16383.

**Operand validity** (Tables 8-3 to 8-5). The GDP does no IEEE special-value
arithmetic. It raises Domain Error (Invalid Operand) whenever an
arithmetic, relational or conversion operator reads an invalid operand,
leaving IEEE completion to software:

| Encoding | Short real / real | Temporary real |
| --- | --- | --- |
| exp 0, fraction 0 (TR: MSB 0) | ±zero, valid | ±zero, valid |
| exp 0, fraction ≠ 0 (TR: MSB 0) | denormal, invalid | denormal, invalid |
| exp 0, TR MSB 1 | — | pseudo-denormal, invalid |
| exp 1..max−1, TR MSB 1 | normal, valid | normal, valid |
| exp 1..max−1, TR MSB 0, fraction ≠ 0 | — | unnormal, valid except below |
| exp 1..max−1, TR MSB 0, fraction 0 | — | pseudo-zero, valid except below |
| exp max | ±infinity / NaN, invalid | ±infinity / NaN, invalid |

Unnormal and pseudo-zero temporary reals are invalid only for SQT_TR,
EQL/EQZ/LSS/LEQ/PTV/NTV_TR and CVT_TR_O/I/SR/R. For DIV_TR, REM_TR,
DIV_TR_SR and DIV_TR_R they are invalid only as the divisor [p.8-17].
Move, zero and save never fault, so they pass any bit pattern. Negate and
absolute value raise Domain Error on an invalid operand [pp.12-24, 12-26,
12-27] but accept unnormals, for which the table names no condition
(corrected, D4).

**Arithmetic model.** All order-3 arithmetic produces a temporary-real
result. Precision Control (context status bits 13:12: 00 temporary real,
01 real, 10 short real) rounds the significand to 64, 53 or 24 bits; the
low 11 or 40 fraction bits are then zero. Rounding Control (bits 15:14: 00
nearest-even, 01 up, 10 down, 11 toward zero) selects the direction. Both
are set only through SET CONTEXT MODE. They are local to a context and
inherited by called contexts, and they are cached in the GDP [p.8-21,
p.8-22]. Inexact Control is process-status bit 13 (SET PROCESS MODE).
REM_TR does one step of the division algorithm per execution, exactly and
independent of rounding and precision. Software loops until the partial
remainder is smaller than the divisor [pp.8-17, 8-18]. ZRO stores +0.
Integer to floating-point conversion of zero gives +0. Floating-point
conversions keep the sign of zero [p.8-19].

**Signed zeros.** [`gdp_r32_signed_zeros.tsv`](gdp_r32_signed_zeros.tsv)
holds Table 8-6, transcribed from the page image. The checker
`scripts/check_fp.py` compares all 110 cells with IEEE 754 results from
the host C library, using the ch.10 operand order: SUB = op2 − op1,
DIV = op2 / op1, REM takes the dividend op2's sign, LSS = op1 < op2. All
110 agree, and every "+0*" entry is exactly an IEEE mode-dependent exact
zero. It also checks the operand classifier above against the host's
decoding of 40,013 short-real and real bit patterns. It checks that the
p.8-17 unnormal list equals the ch.12 rows whose condition mentions
unnormalized operands. Result: 0 errors. A single flipped cell is
reported.

**Fault timing** [pp.8-22 to 8-25]. Domain Error is a pre-operation fault.
The operand stack pointer is restored to its value at instruction start,
and no result is stored. The fault data items receive the
source operands, right-justified, with undefined upper bytes (item order:
ledger B14). This
settles former ledger D1. Overflow, underflow and inexact are
post-operation faults: the instruction runs up to, but not including, the
store; the stack pointer is not restored; and the First Fault Data Item
gets the exceptional result. For temporary-real overflow and underflow,
that result is the rounded significand with the exponent wrapped by 32,767
(ledger C3). For short-real and real conversion overflow and underflow, it
is the source operand. For inexact, it is the temporary-real result before
rounding [p.8-25].

### 6.3 Processor behaviour [ARM ch.3 to ch.7]

[`processor_behaviour.md`](processor_behaviour.md) covers address
generation, the instruction cycle, the five caches, interprocessor messages,
process scheduling, dispatching modes, initialization and storage lifetimes.
[`gdp_r32_ipcs.tsv`](gdp_r32_ipcs.tsv) lists the messages and is checked by
`scripts/check_ipcs.py`.

### 6.4 Processor bus

The rules of the bus are in the
[43204 specification](../../intel_43204/spec/spec.md), section 11. Both chips
have the ICS pin, but only the 43202 drives ACD and PRQ [171873-001 pp.19 to
22]. So there are two blocks:

| Block | Function |
| --- | --- |
| `intel_43202_bus` | Bus master. Takes one request at a time and answers it once: done, bus error or cancelled |
| `intel_43201_monitor` | Follows the bus from its pins. Hands the instruction data to the fetch unit and notices messages |

- **Clock.** One clock of these blocks is one bus state, from one falling edge
  of CLKA to the next. ACD and PRQ change there and ACD is sampled there. ICS
  is sampled, and BOUT changes, at the rising edge in the middle [Table 5].
  BOUT therefore never depends on ICS.
- **Speed.** As in Figures 12 to 15: a read takes 5 clocks up to the next
  access, a write 5, or 3 if the next access overlaps it.
- **Lengths.** 1, 2, 4, 6, 8 and 10 bytes. The data sheet calls 16 and 32 "not
  implemented" [Table 1].
- **Cancel.** The unit that forms addresses can cancel an access in its first
  clock, before the slave acts on it.
- **Bus error behind an overlapped write.** The error arrives when the first
  clock of the next access is already on the bus. The bus master cancels that
  access, so nothing happens after an error.
- **Read-modify-write.** After its read, only its write is accepted. The write
  is never cancelled, because the memory would stay locked.
- **Messages.** A message is a fall of ICS from high to low, seen only in the
  states in which ICS speaks of messages. The microprogram first clears the
  mark and then reads interconnect register 2, so a second message is not
  lost.
- **One byte.** The upper half of ACD is undefined for a single byte. The
  blocks read it as 0 and write 0, so that a master and its checker agree.

### 6.5 Execution

| Block | Function |
| --- | --- |
| `intel_43202_execute` | Takes the microinstructions, forms operand addresses and starts the other units. It contains the four below |
| `intel_43202_address` | Section 3.3 |
| `intel_43202_context` | IP, SP and the operand stack with its top register. Keeps the values from before the instruction until it ends (B35, B36, B44) |
| `intel_43202_fpu` | Section 6.2: every operator that computes with short reals, reals or temporary reals. One quotient or multiplier digit a clock, at most 75 clocks for an operator |
| `intel_43202_alu` | Section 6 for characters, ordinals and integers. Multiplication and division take one clock per bit, the rest one clock |

The process status is loaded from outside until SET PROCESS MODE and process
binding exist.

**Object operators** are microprograms of the 43201
([`object.uc`](../../intel_43201/microcode/object.uc),
[`context.uc`](../../intel_43201/microcode/context.uc),
[`storage.uc`](../../intel_43201/microcode/storage.uc),
[`create.uc`](../../intel_43201/microcode/create.uc)). 33 work: the 20 of
stage 7 (access descriptors, rights, inspection, environments, CALL and
RETURN) and the 13 of stage 8 (object and refinement creation, locks,
indivisible operators, block move and the interconnect moves).
Every check of an operator comes before its first store. CALL and RETURN
prepare the objects of the other context in free registers and make them
current after the last store, so a fault always finds the old context
complete. A context starts with an empty top-of-stack register.

**Faults and trace events.** Both are microprograms of the 43201
([`fault.uc`](../../intel_43201/microcode/fault.uc)). For them the 43202
keeps the instruction pointer of this and the next instruction, both stack
states, operand 1 and 2 (A, B), the result (R), whether it goes to memory,
and whether it is inexact. The steps after a fault:

1. Level: context, or stop (B40).
2. Every check of the handler: domain, instruction object, offset 64.
3. Fault data area, Faulted Context AD, process status.
4. Trace event 4, if the handler is open and a trace mode is on.
5. The handler starts. Its trace right is the new Trace Enable.

After each instruction the 43202 tells the 43201 whether a trace event comes
next: always in full mode, in flow mode after a new instruction object
[pp.9-41, 12-35]. The trace routine starts with Trace Enable 0.

Nothing is stored before the operator has passed its checks. Overwriting a byte or word
in the data part of the running context through an operand is not defined by
the manual while its top element is in the register; the tests leave it out.

## 7. Assumption and discrepancy ledger

- **D1 — Domain Error result. Resolved.** Pages 8-23 and 8-24 make every
  Domain Error a pre-operation fault: no store, stack pointer restored, and
  the fault data items hold the source operands (section 6.2).

- **B1 — Shared type-0 encodings.** Up to six type-0 faults share one LL
  EEEE value (for example 01 0101). The manual prints it this way, so the
  fault code alone does not identify the fault. Whether other fault-area
  fields tell them apart is now partly answered. The fault data area adds
  the Faulted Operator ID, Execution Phase, fault access selector and
  displacement (section 5.1). Shared codes that arise in different
  operators are therefore distinguishable. The manual names no field that
  separates two shared codes raised by the same operator. **Open** for that
  case.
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
- **B6 — First Port Done polarity.** The process status text [p.9-42] says
  0 = first-port operation completed and 1 = not completed. SEND [p.10-93]
  and RECEIVE [p.10-94] say success is "indicated by the First Port Done bit
  being 1". SEND PROCESS sets it to 1 before Send Common [p.10-100], and
  SEND and RECEIVE clear it first. Send Common and Receive Common
  [pp.10-91, 10-92] "set the First Port Done bit" on success. That makes
  three operator-level statements for 1 = done against one status-table
  sentence, so the operator descriptions are adopted. **Open** until
  checked against real code.
- **B7 — Area sizes. Resolved.** Chapter 9 labels the Allocation Fault
  Area as bytes 8–14 [p.9-39] and the carrier Process Fault Data Area as
  bytes 24–70 [p.9-58]. Pages 12-4 and 12-5 show both labels name the
  start byte of the last 2-byte field. The areas are 8 bytes (8–15) and
  48 bytes (24–71), matching the text. The system-object table uses the
  full ranges.
- **B8 — OCR page label.** The scan's text layer labels p.9-35 as "9-15".
  The table uses 9-35.
- **B9 — Message queue AD mapping.** Each message queue entry has a
  corresponding AD from AD 2 [p.9-51]. The page image of p.9-53 shows
  entries of 8 bytes from displacement 16: next entry, queuing value and a
  reserved double-byte. Entry n is thus at 16 + 8n and belongs to AD 2 + n,
  so the AD index is the displacement divided by 8. The Release 1.0
  definitions by others also use 8-byte entries. Our table used to say 6
  bytes, which was a transcription error; AdaPX uses 6 too. The manual does
  not print the formula. ASSUMPTION, strong inference.
- **B10 — CVT_I_O fault.** CVT_O_I and CVT_I_O are one operator (43201 A2:
  ID 88, class/opcode `1100`/`1110`), and both chapter 10 descriptions
  raise an overflow fault when bit 31 is set [pp.10-38, 10-44]. The chapter
  12 table agrees for CVT_O_I (Overflow(2)) but gives CVT_I_O a Domain Error
  for a negative operand [p.12-22]. One encoding cannot raise both faults.
  Overflow(2) is adopted because it has three statements against one. Both
  rows are kept as printed. **Open** until checked against real code.
- **B11 — Erratum p.12-25.** In the Real table, the row printed "Add
  Temporary Real to Short Real" sits between Add Real and Add Real to
  Temporary Real, where Add Temporary Real to Real belongs. It is mapped to
  ADD_TR_R and marked "[sic]". Its faults match the other Real
  mixed-precision rows.
- **B12 — IDX_O bit 11.** The displacement is the low 11 bits of the scaled
  index (2-Kbyte segments). The access-index increment is printed as bits
  12 through 25, and bits 26 to 31 are ignored [p.10-36]. Bit 11 is used by
  neither step, so as printed two adjacent 2-Kbyte ranges of the array
  would map to the same segment and displacement. That contradicts the
  stated purpose: the operator computes the segment "that contains the
  indexed array element" [p.7-24], and successive access index values
  select successive segments [p.10-36]. Bits 24:11 meet both statements,
  and are what "12 through 25" means if bits are counted from 1. 24:11 is
  adopted. The AdaPX emulator also uses 24:11. **Open** until checked
  against real code.
- **C1 — Table 8-1 short-real significand.** The table gives "Total number
  of bits contributing to significand" as 64 for short real [p.8-11]. 23
  explicit bits plus the implicit bit give 24, which p.8-22 also uses for
  short-real precision. 24 is adopted.
- **C2 — Temporary-real bias.** The text on p.8-16 says the bias is 32767,
  and its value formula subtracts 1023. Table 8-2 gives 16383 [p.8-11],
  matching the stated true-exponent range −16382..16383 and every
  overflow/underflow bound in ch.8 and ch.12. 16383 is adopted.
- **C3 — Wrapped exponent amount.** Pages 8-24 and 8-25 say the wrapped
  temporary-real exponent is 32,767 less (overflow) or greater (underflow)
  than the true exponent. The 15-bit field's modulus is 32,768, and the
  8087 uses 24,576. The printed value is recorded, but 32,767 versus 32,768
  is **open** until checked against real code. The model, the RTL and AdaPX
  use 32,767. The field is 15 bits wide, so the exponent is taken modulo
  32,768: an underflow that rounds up to the smallest normal number gets
  the field 0.
- **C4 — Inexact exceptional result.** Note (4) on p.12-17 says the First
  Fault Data Item holds "the exceptional result". Page 8-25 specifies the
  temporary-real result before any rounding. The p.8-25 reading is
  adopted. How it fits into 64 bits: B39.
- **B13 — Surrogate carrier AD.** The Process Fault Access Area figure
  puts Current Surrogate Carrier at AD 10. Its description says AD 11
  [p.12-3]. Process AD 11 is the Faulted Context [p.9-36], so AD 10 is
  adopted and the text is taken as a typo.
- **B14 — Fault data item order.** For a pre-operation fault, p.12-8 says
  the Second Fault Data Item holds source operand 1 and the First holds
  source operand 2. Page 8-23 says the First holds source operand 1 and
  the Second holds operand 2 "when appropriate". The pages agree that the
  First item holds the post-operation result. Both readings are recorded.
  Which item receives the single source of an order-2 operator is **open**
  until checked against real fault-handler code.
- **B15 — Block Move "Offset Overflow".** BLOCK MOVE lists "Offset
  Overflow" with type 0 code 00 0001 [p.12-34]. No fault of that name is in
  the type 0 list. 00 0001 is the context-level Overflow Fault, which is
  adopted. The name tells the handler that the cause was a block move.
- **B16 — PCO qualification code.** SEND TO PROCESSOR lists `<Object
  Qualification Faults (PCO)>` with type test 1 01010, which is the PSO
  system type [p.12-34]. The IPC fault group gives 1 10000 for the same
  test [p.12-30], and the PCO system type is 10000 [p.9-11]. 1 10000 is
  adopted.
- **B17 — Return object table test.** RETURN lists `<Object Qualification
  Faults (Object Table)>` as an entry-kind test, 0 00100 (header entry)
  [p.12-33]. Every other named qualification is an object-type test, and
  that test would be 1 00001. Header-entry checking of an object table is
  plausible, because entry 0 of every table is a header [p.9-13]. The
  header reading is adopted: the operator needs the header, and the printed
  code is the entry-kind code. The new Free Index goes to bits 31:20 of the
  header, as p.9-13 draws it. AdaPX does the same. **Open.**
- **B18 — Undefined groups.** Idle and Process Selection reference
  `<Delay Port Service Faults>`, and Process Binding references `<Process
  Qualification Faults>` [p.12-30]. Neither group is defined in chapter 12.
  The second is taken to be "Process Binding and Qualification Faults"
  [p.12-29]. The delay port faults are assumed to be `<Port Operation
  Faults>` on the delay port. **Open.**
- **B19 — COND_RECEIVE result operand.** CONDITIONAL RECEIVE is an
  order-2 operator, and its operand 2 is described as the boolean result.
  The action text, copied from CONDITIONAL SEND, writes "operand 3"
  [p.10-96]. Operand 2 is adopted.
- **B20 — Block Move example.** The rule moves (region mod 2,048) bytes
  from the top of the region (B56 changes this for exact multiples), which is 904 bytes for the example's
  1,000–5,999 region. That gives displacements 5,096–5,999, with a first
  unit of 5,992–5,999. The page prints "5,096 to 5,099" and "5,092 to
  5,099" (page image checked) [p.10-105]. The rule is adopted; the example
  is a misprint.
- **B21 — Clear size limit.** Page 4-5 says objects over 2,048 bytes are not
  cleared and raise Clear Memory Size Fault, always. Page 10-64 raises it
  when the rounded AP and DP lengths total more than 2,304 bytes, and only
  if the storage block is dirty (both page images checked). The algorithm on
  p.10-64 is more specific and is adopted. The AdaPX emulator does the same.
  **Open.**
- **B22 — Period Count.** Page 9-39 says the field is one less than the
  number of service periods granted. Page 5-11 says a count of N limits
  execution to N periods (both page images checked). Page 5-11 also says
  that writing 0 makes the process report when its current period ends,
  which fits p.9-39. (count + 1) periods is adopted, with the test and
  decrement at timeout. The manual does not say when the decrement happens,
  or whether a dispatch after blocking uses a period. **Open.**
- **B23 — When the processor ID is read.** Page 6-8 lists it as part of
  initialization. Page 9-31 says it is read when the first local IPC signal
  arrives after INIT. The p.9-31 timing is adopted for INIT as the more
  specific statement. The timing after a Reset Processor IPC is not stated.
  **Open.**
- **B24 — Initial directory address.** The initial object table directory
  "begins at physical location 8" [p.6-8]. This is taken as the base of its
  data part, so entry 1 is at address 24. ASSUMPTION, **open**.
- **B25 — Requalify Process.** The manual says IPC 8 does not function
  correctly if GDPs may go idle, without saying what goes wrong [p.6-5]. The
  documented function is specified. The defect is not modelled.
- **B26 — Results from unnormal operands.** Add, subtract, multiply and
  divide accept unnormal operands [p.8-17], but the manual does not say
  whether the result is normalized. ASSUMPTION: the operand's exact value is
  used and the result is normalized and rounded as usual, following "The GDP
  performs floating-point arithmetic using normalized floating-point
  numbers" [p.8-10]. AdaPX does the same. **Open.**
- **B27 — Size of a remainder step.** REM_TR performs "one step of the
  division algorithm" [p.10-59] without saying how many quotient bits a step
  produces. ASSUMPTION: up to 64, counted from the first one that is not 0,
  which also AdaPX uses. Software that loops
  as on p.8-18 gets the same final remainder with any step size, but the
  intermediate values and the number of passes differ. **Open.**
- **B28 — Negative number to ordinal.** For CVT_TR_O, page 10-61 raises
  Ordinal Overflow when the rounded value is below 0. Page 12-28 raises
  Domain Error for a negative operand. They differ for every negative
  operand, also for one that rounds to 0. The chapter 12 table is adopted,
  because it separates this case from the overflow above 4,294,967,295.
  AdaPX does the same. Minus zero converts to 0. **Open.**
- **B29 — Memory accesses and cache sizes.** The manual gives neither the
  length and order of an instruction's accesses nor the number of cache
  entries. ASSUMPTION: the rules in
  [`memory_accesses.md`](memory_accesses.md) and section 3.1 of
  [`processor_behaviour.md`](processor_behaviour.md). Sizes are parameters.
  **Open.**
- **B30 — What finds a data object cache entry.** Page 7-27 says the cache is
  searched by the access selector. With that key, an entry would go stale
  when software overwrites an AD, when an environment is entered and on
  every CALL. Yet pages 6-1 and 6-2 name only descriptor changes as hazards,
  and p.6-4 says that a process switch does not affect the cache.
  ASSUMPTION: entries are found by object. The difference shows only if the
  original really returned stale ADs. **Open.**
- **B31 — Access kind in a length fault.** For an operand beyond the end of
  an object that a program names by an access selector, p.12-14 fits twice:
  "Access Environment" (AAA = 100), and "data part" with segment "Object
  Cache" (0xx and 1110) [p.12-15]. Both give the access selector.
  ASSUMPTION: 100. AdaPX does the same. **Open.**
- **B32 — CLR/ during an access.** The data sheet ends the access at once and
  says that ICS means nothing while CLR/ is low. It does not say what the
  slave does with the rest. ASSUMPTION: the bus is idle in the next clock, and
  ICS is ignored for five more clocks, the time in which no message is
  serviced [171873-001 p.20]. A 43204 that is still stretching then could be
  mistaken for a message. The [43204](../../intel_43204/spec/spec.md) expects
  Clear PU only while the processor is idle (J42). **Open.**
- **B33 — Marking object tables.** The manual says when a segment is marked
  Accessed and Altered, but not whether that covers the object tables that the
  processor reads and whose descriptors it marks. ASSUMPTION: when a table
  enters the table cache, both bits are set if either is missing. The
  directory itself is not marked. A memory manager then never finds a table
  that looks unused or unchanged although it is neither. **Open.**
- **B34 — Refinement larger than its base object.** Page 12-15 has a segment
  name for it (1110, object), but the manual gives no rule for when the check
  is made. ASSUMPTION: whenever the refinement is translated; the access part
  only for an object register, since an operand cannot reach it. The
  processor type of both descriptors must allow a GDP. AdaPX does not look at
  the type of the refinement. **Open.**
- **B35 — Limits of the operand stack.** The manual names overflow and
  underflow of the stack, but not the exact limits. ASSUMPTION: a pop faults
  if SP would go below 0, a push if it would go beyond the context's data part
  or beyond 65,535. AdaPX already stops at the initial SP that the instruction
  object names. A pushed byte takes a whole element, whose upper half is
  written as 0. If an instruction both runs beyond the last instruction
  address and has a stack fault, 0020 is reported; AdaPX reports the stack
  fault. **Open.**
- **B36 — Limits of the instruction pointer.** ASSUMPTION: the branch itself
  faults, not the instruction after it: 0020 if the new address does not fit
  in 16 bits, 0400 if it is not inside the instruction object. An instruction
  that ends beyond the last address faults with 0020, except a branch that
  does not use that address. **Open.**
- **B37 — When a result underflows.** Pages 8-22, 8-23 and 12-23 compare "the
  true result" with the smallest normal number. ASSUMPTION: this is the
  value before rounding, so a value just below the limit faults even if it
  would round up to it. The x87 decides after rounding. AdaPX decides like
  us. Overflow is decided after rounding [p.8-22]. **Open.**
- **B38 — Precision control 3.** The manual lists three values. ASSUMPTION:
  the fourth one rounds to 64 bits. **Open.**
- **B39 — Exceptional result of an inexact operation.** The result before
  rounding can have more than 64 significant bits, but the data item has
  room for 64. ASSUMPTION: for arithmetic it is cut off after 64 bits; for
  a conversion the item holds the source operand, as note (2) on p.12-17 says
  for the other faults. AdaPX does the same. **Open.**
- **B40 — When a fault stops the processor.** The manual gives no rule for a
  fault that occurs while the fault data area of another one is written.
  ASSUMPTION: the processor stops and keeps the code and place of the first
  fault. The context, process and processor levels then follow in that order
  once stages 9 and 10 exist. Until then a process-level fault stops the
  processor if the Fault Vector Mode asks for the process level [p.9-41],
  and a processor-level fault (bus error) always does. **Open.**
- **B41 — Domain Access Index Overflow.** Of the two printed codes (B2), a
  branch, a fault handler or a trace object whose index is beyond the access
  part of the domain gives 01 0010. AdaPX does the same. Bits 1:0 of the
  index do not count [p.10-12]. **Open.**
- **B42 — Fault data items and Inexact Result.** ASSUMPTION: after an
  overflow or underflow of an integer operator the First item holds source
  operand 1, as note (2) on p.12-17 says for conversions; the manual says
  nothing about the others. The item of a source of an order-2 operator is
  the Second one (B14). An operand that was not yet read, and both items of
  any fault that is not one of a data operator, are 0; the manual leaves
  them undefined. Inexact Result says that the result, rounded without
  regard to its range, is not exact. AdaPX leaves it 0 for a conversion to
  an ordinal or integer whose operand is 2\*\*32 or more. **Open.**
- **B43 — Trace events and faults.** ASSUMPTION: a trace event before an
  instruction comes even if that instruction cannot be decoded. A fault of
  a trace event itself is handled like one of an instruction, with
  Operator ID 0. That includes a trace instruction object that is missing;
  AdaPX then goes on without a trace. If event 4, which belongs to a fault,
  has no trace object, B40 applies. **Open.**
- **B44 — Operand stack after a fault.** Only a Domain Error restores the
  stack [p.8-23]. ASSUMPTION: after every other fault the handler finds SP
  and the top-of-stack register as they were at the fault, which is what
  the post-instruction fields describe. Both SP fields count only what is
  in memory; the Stack Full bits say if 2 more bytes are in the register
  [p.12-6]. **Open.**
- **B45 — Other fields of the fault data area.** ASSUMPTION: fault access
  selector and displacement are 0 where pages 12-12 to 12-15 name none. After
  a fault in the decoder, Post-instruction IP equals Pre-instruction IP. If
  the instruction ends beyond address 65,535, Post-instruction IP keeps its
  lower 16 bits. The Faulted Context AD is stored without setting the
  Copied bit of the context, because the process holds that AD already.
  Bytes 24 to 27 are not written. **Open.**
- **B46 — Checks and stores of CALL and RETURN.** The algorithm of CALL
  raises the allocation level before it reads the next context, which can
  still fault [p.10-84]. ASSUMPTION: every check comes before the first
  store, in CALL and in RETURN. A fault then leaves both contexts and the
  process unchanged, apart from Accessed, Altered and Copied bits. A bus
  error in the middle of the stores is a processor-level fault and stops
  the processor (B40). **Open.**
- **B47 — CALL through a refinement of a domain.** ASSUMPTION: the
  instruction object index of the instruction counts from the start of the
  refinement and must lie inside it, so a caller reaches only the entries it
  was given. The new context gets an AD for the base domain, and its DAI
  counts from there [p.10-84]. That AD keeps the caller's rights, plus Write.
  The callee therefore reads its own domain as environment 1 only if the
  caller's AD had Read rights. **Open.**
- **B48 — The next context.** The manual says that contexts are allocated
  before a process runs. ASSUMPTION: type and level of the next context are
  right already; CALL stores its lengths in the object descriptor and
  clears it, but does not check its level. **Open.**
- **B49 — Dynamic types in AMPLIFY RIGHTS.** ASSUMPTION: the type definition
  objects are the same if directory index, segment index and valid bit are
  the same; rights do not count. The access part of the type control object
  is read only for a user dynamic type. **Open.**
- **B50 — Environments after RETURN.** The process object has levels of the
  entered environments, not their ADs. ASSUMPTION: RETURN loads environments
  1 to 3 again from ADs 5 to 7 of the caller and stores their levels; an
  invalid AD gives FFFF. If a program overwrites one of these ADs, the entered
  environment stays as it was until the next ENTER or RETURN. AdaPX looks at
  the AD in each instruction. **Open.**
- **B51 — Trace events before a RETURN.** ASSUMPTION: an open object gives one
  event, code 2 or 3, before RETURN or RETURN AND FAULT, in full mode as in flow
  mode. Without this, the full mode would give code 1, and the
  trace routine would resume at the RETURN with BR_ISEG_WO_TRACE, which has
  the same effect. If that branch led to the RETURN, there is no second event.
  If RETURN is the first instruction in an object
  in flow mode, AdaPX gives code 1. **Open.**
- **B52 — ADJUST STACK POINTER.** The manual lists the two stack faults.
  ASSUMPTION: a value below 0 underflows, a value above the length of the
  context (B35) overflows. An odd value, or one inside the first 16 bytes, is
  not checked, and neither is the first SP in the header of an instruction
  object. A program that uses such a value gets no defined result. **Open.**
- **B53 — Storage given back by RETURN.** RETURN takes the caller's top of the
  storage stack as the new end [p.10-88]. ASSUMPTION: it does not check that
  local objects were allocated in order. If exactly one of the two storage ADs
  is null, the fault is 0200. **Open.**
- **B54 — Codes and places of faults of object operators.** ASSUMPTION: 0203
  to 0206 and 0208 report the access selector of the operand concerned; CALL
  and RETURN report 0. Error 0207 is listed for CALL but no step of the
  algorithm can raise it, so it never occurs there. **Open.**
- **B55 — Rights and places of the lock operators.** The manual lists Source
  Representation Rights Fault for LOCK OBJECT and UNLOCK OBJECT [p.12-32]
  without saying which rights. ASSUMPTION: the AD must have read and write
  rights. Their faults 0206 and 0209 report the access selector of operand 1
  and the displacement of the lock, as AdaPX does. The locker ID is the
  process ID of the process object, not checked for 0. **Open.**
- **B56 — Block Move of an exact multiple of 2,048 bytes.** The page heading
  says that the operator moves up to 2,048 bytes, the rule says region modulo
  2,048, which never gives 2,048 and moves nothing for a region of exactly
  2,048 [p.10-105]. ASSUMPTION: ((region − 1) mod 2,048) + 1 bytes, which
  differs only there. AdaPX does the same. Checks before the first move, in
  this order: both regions end inside 65,536 bytes (0001), valid ADs, write
  rights (60E0) and read rights (20C0), room in the destination (6080). The
  source is checked as it is read, before anything is stored. **Open.**
- **B57 — Indivisible operators and the stack.** ASSUMPTION: the room for the
  old value is checked before the read-modify-write, so a full stack gives
  7880 and leaves operand 2 alone. An operand 2 that is on the stack is
  popped, the result pushed, then the old value. **Open.**
- **B58 — Interconnect operators on other objects.** MOVE TO and MOVE FROM
  INTERCONNECT require an interconnect descriptor [p.12-34]. ASSUMPTION: the
  Accessed and Altered bits of that descriptor are not set. **Open.**
- **B59 — RETRIEVE TYPE DEFINITION of an interconnect object.** The manual
  names three sources of the type definition AD, none for an interconnect
  object, and lists no fault for it [pp.10-71, 12-31]. ASSUMPTION: the system
  type field reads as 0, so the generic type definition is returned. AdaPX
  faults. **Open.**
- **B60 — Allocation Fault Area.** The area is written "when an
  allocation-related fault occurs" [p.12-4], without a list. ASSUMPTION: the
  faults that software can repair and then repeat: Object Descriptor
  Exhaustion, Storage Block Fragmentation, Storage Claim Underflow and Clear
  Memory Size. The SRO AD image (0 for the stack) and the destination access
  selector are written; the displacement is not. AdaPX writes the area after
  more of the allocation faults. **Open.**
- **B61 — A heap entry taken meanwhile.** The list of free entries of a heap
  object table has no lock in the algorithm. ASSUMPTION: the header is changed
  by a read-modify-write, and Race Condition (0203) is raised if its Free
  Index has changed since the checks. **Open.**
- **B62 — Reserved object types in a TCO.** Not checked. The result is not
  defined. **Open.**
- **B63 — Refinements of objects that have none.** SRO, TCO, PSO and SCO do
  not support refinements [p.9-12]. ASSUMPTION: a refinement descriptor there
  gives the Object Descriptor Type Fault 0 10111 with the indices of the AD.
  **Open.**
- **B64 — Tops of the stacks.** ASSUMPTION: a creation from the process stack
  writes the new AD, without Delete Rights, to context AD 10, and for an object
  also to AD 11, so that RETURN gives both back [pp.9-44, 10-88]. A new
  object's Accessed, Altered and Copied bits are 1. **Open.**
- **B65 — Segment allocation details.** ASSUMPTION: every check comes before
  the first store (B46); the PSO stays locked from the search to the new
  claim, and a bus error leaves it locked; a storage block that ends before it
  begins or beyond 2**24 is not used; the size compared with 2,304 (B21) is
  the rounded AP and DP without the prefix; the segment is cleared whether the
  block is dirty or not. PSO Lock Fault reports the selector of the SRO.
  **Open.**
- **B66 — The current process in SET PROCESS MODE.** ASSUMPTION: it is the
  process that the current process carrier of the processor carries. Valid AD,
  Set Mode right (0206), refinement (B63), object type and then the indices are
  checked in that order. **Open.**
- **B67 — Process clock.** READ PROCESS CLOCK adds the time used in the current
  service period [p.10-101]. That time is the number of system clock pulses
  since the process was bound, and suspension adds it to the clock. AdaPX
  counts instructions instead.
- **B68 — Environments in the interconnect space.** The manual does not say
  what ENTER ENVIRONMENT of an interconnect object does. The result is not
  defined. **Open.**
- **B69 — Who waits at a port.** The algorithms test for a blocked carrier and
  the queue, not for the direction. ASSUMPTION (with D2): at an empty queue a
  carrier at the port waits for a message, at a queue with messages it is a
  blocked sender. A wake-up to a locked or busy processor communication object
  is dropped. **Open.**
- **B70 — Current Port of a carrier.** Forward Carrier writes the second port
  into it [p.10-90]; no step clears it. ASSUMPTION: Dequeue Carrier clears Next
  Carrier and Current Port. AdaPX sets Current Port only when the carrier is
  queued. **Open.**
- **B71 — Level check of SEND.** The fault is raised when the level of the
  message object is less than that of the port, as printed [p.10-93]; a
  refinement as a message is not yet checked against this. **Open.**
- **B72 — Port Time in priority ports.** ASSUMPTION: only deadline and delay
  ports have deadline information, so only they write Port Time. AdaPX writes
  it for priority ports too. **Open.**
- **B73 — Limits of the port operators.** A receiver that would have to wait at
  a delay port that holds blocked senders stops the processor. Carriers that forward one
  another in a circle are followed without end. A fault after the first port
  has been changed (for example a locked second port) does not undo that
  change. **Open.**
- **B74 — Surrogate Common.** The algorithm locks the carrier and writes its
  second port before it compares levels [p.10-90]. ASSUMPTION: every check
  comes before the lock (B46). The carrier must have carrier type "surrogate"
  (0205). Carrier Queued (020C) is raised if the Current Port of the locked
  carrier is not null; a carrier that waits at a port is still locked and gives
  Carrier Lock (0209) first. A null second port is compared with no level.
  AdaPX locks the carrier before the port and level checks. **Open.**
- **B75 — Port Lock in a surrogate operator.** ASSUMPTION: if the first port
  cannot be locked, the surrogate carrier is unlocked again, so that the
  instruction can be repeated. **Open.**
- **B76 — Carrier lock in SEND PROCESS.** The operator sets First Port Done
  and Null Surrogate Destination [p.10-100], so Send Common unlocks the current
  carrier [p.10-91]. That is followed. AdaPX leaves it locked. **Open.**
- **B77 — Suspension, selection and binding.** The manual names the states and
  their faults [pp.9-31, 12-30] and describes dispatching in prose [pp.5-6 to
  5-8, 9-58], without an algorithm. ASSUMPTION, in the order of AdaPX: the
  context status, SP, DAI and IP go to the context; the process status gets
  Unbound; the process is unlocked and the processor's current carrier nulled.
  The processor carrier takes the next process carrier from the dispatching
  port. The process is locked, its restart area applied, a waited-for message
  moved to context AD 13, the second port of its carrier set to the saved port
  or the dispatching port, and the processor state set to execution. **Open.**
- **B78 — Idling.** With nothing to dispatch the processor carrier waits at the
  dispatching port and the processor state is idle. A stopped processor needs
  the messages of stage 10.
- **B79 — SEND TO PROCESSOR.** The manual stores the result before it unlocks
  the processor communication object [p.10-102]. The object is unlocked first,
  as AdaPX does, so that a fault on the destination leaves nothing locked. A
  refinement of a PCO is refused, as for processes (B63). Qualification faults
  follow B16. ASSUMPTION.
- **B80 — System clock.** PCLK/ low for one clock advances the 16-bit system
  timer, low for longer clears it [data sheet]; reset clears it too. READ
  PROCESSOR STATUS returns it in the upper half [p.10-103]. The manual gives no
  width for the timer beyond that field.
- **B81 — Selector of a null access descriptor.** MOV TO INTERCONNECT, MOVE
  FROM INTERCONNECT and CREATE TYPED REFINEMENT record no access selector in
  the fault data area when the descriptor they resolve is null. AdaPX records
  one. **Open.**
- **B82 — Deadlines.** The deadline of a queue entry is relative to the entry
  before it, in priority ports too [p.9-54]. Deadline and delay ports subtract
  the time since Port Time from the head entry, not below -16,384, before an
  entry is added or removed; a delay port gives nothing while the head is
  positive [p.10-89]. Priority and deadline ports put a higher priority first,
  and deadline and delay ports then a shorter deadline; delay ports have no
  priority. A priority port does not add the deadline of a removed entry to
  the next one. The order of these steps follows AdaPX.
- **B83 — DELAY PROCESS.** A delay that is not positive is a short-integer
  underflow, as in AdaPX. The operator leaves First Port Done and Null
  Surrogate Destination as they are, so its carrier stays locked at the delay
  port. The delay port must exist before anything is changed (B46). The
  processor serves the delay port at each selection: every carrier whose time
  has passed gets its saved second port back and is forwarded [p.10-99].
  The Level Fault that the fault list gives the operator is not raised, because
  no text says what it compares. **Open.**
- **B84 — End of a service period.** The manual states the parameters [pp.5-11,
  9-39] and gives no algorithm, and AdaPX has none. ASSUMPTION: the period has
  ended when the time used is above 0 and not below Service Period. This is
  looked at between instructions, after a trace event. The process is
  suspended. If Period Count is 0 its carrier goes to the scheduling port,
  else to the dispatching port, and a count other than 0 and FFFF goes down by
  one (B22). The carrier sends its second message with its queuing value, as
  SEND PROCESS does. A fault here stops the processor until processor-level
  faults exist. **Open.**
- **B85 — Waking by the clock.** An idle processor looks again, from selection
  on, each time the system clock advances, so that it finds processes whose
  delay has passed. **Open.**
- **D4 — Negate and absolute value. Corrected.** Section 6.2 used to say
  that they do not check their operand, against the fault table of this same
  specification. The comparison with AdaPX exposed it.
- **D3 — Event order between instructions.** The manual leaves the order of
  the IPC, timeout and trace checks undefined [p.6-7]. Any fixed order
  conforms, and a comparison against another model must allow for this.
