# Specification: Intel iAPX 43203 (Interface Processor)

**Status: specification only. No RTL, simulation, formal proof or synthesis
exists.** Behaviour is architectural. Cycle counts, original microcode and
electrical compatibility are out of scope.

The Interface Processor (IP) joins a Peripheral Subsystem (PS), run by an
ordinary microprocessor called the Attached Processor (AP), to an iAPX 432
system. The AP reads and writes 432 data segments through five address
*windows*, and asks the IP to run 432 operators, called *functions*, by
writing to the fifth window. The IP cannot create objects and fetches no
instructions.

## 1. Sources and release

| Tag | Document | Use |
| --- | --- | --- |
| IPM | 171863-003 IP Architecture Reference Manual, Aug 1982 | Primary; Releases 2.0 and 2.1 |
| IPM1 | 171863-001, Jul 1981 | Release 1.1; used only to date changes |
| DS | 171874-001 43203 data sheet, Feb 1981, Preliminary | Pins and buses; predates Release 2 |
| ARM | 171860-004 GDP manual, Release 3.2 | Cross-checks only |
| WUG | 172097-001 CDS Workstation User's Guide, Dec 1981, App. C | Access descriptor and object table entry layouts (I10) |
| iMAX | 172103-002 iMAX 432 Reference Manual, May 1982 | Descriptor records, type codes, and the interface to Intel's own IP controller software |

Page numbers are the printed ones. In the bitsavers PDF of IPM, chapter 2
starts at PDF page 36, 3 at 48, 4 at 68, 5 at 80, 6 at 82, and appendices A
to G at 88, 110, 146, 156, 160, 168 and 184.

**Selected profile: Release 2.1.** Release 2.0 is a build option. The four
documented differences are:

| Item | 2.0 | 2.1 | Page |
| --- | --- | --- | --- |
| Process status bit 5 | reserved | Fault Vector | A-6, A-7 |
| Interrupt Inhibit = 1 masks | normal completion only | completion and context, process and processor fault interrupts | A-13 |
| IPC 5 | flush object table | also invalidates the process selection index | A-22 |
| Processor AS entry 1 | current process carrier | carrier of the dispatched process, so it is available for fault handling | A-9 |

**This IP does not match the Release 3.2 GDP selected for 43201/43202.**
Release 2 objects are separate access segments (AS) and data segments (DS);
Release 3.2 joins them in one object with two parts. Processor object slots
also differ: the local communication segment is AS entry 2 here and AP slot 1
in Release 3.2. The two members cannot share one memory image. A combined
system needs a Release 2 GDP profile or a later IP manual, and none has been
found.

### 1.1 Tables

| File | Contents |
| --- | --- |
| [`ip_r21_functions.tsv`](ip_r21_functions.tsv) | 29 function rows: codes, operator IDs, operands, results |
| [`ip_r21_objects.tsv`](ip_r21_objects.tsv) | Context, process, processor, control window and fault area layouts |
| [`ip_r21_formats.tsv`](ip_r21_formats.tsv) | 13 bit-field layouts |
| [`ip_r21_faults.tsv`](ip_r21_faults.tsv) | Fault groups and faults per function |
| [`ip_r21_ipcs.tsv`](ip_r21_ipcs.tsv) | Interprocessor messages |
| [`ip_r21_init_windows.tsv`](ip_r21_init_windows.tsv) | Window attributes after INIT |
| [`ip_r2_descriptors.tsv`](ip_r2_descriptors.tsv) | Access descriptor and object table entry layouts, from WUG |

`python3 scripts/check_ip_tables.py` checks them. It compares the function
pages with the Appendix A layout, fault encodings with system types, the
layouts with the constants in Intel's Appendix F sample program, and shared
IPC codes and fault names with the Release 3.2 tables. Result: 0 errors. Ten
injected errors, covering the six `ip_r21` tables, were each reported. The
descriptor table is compared with iMAX rights constants, the entry-type fault
bits on IPM p.C-5, and the fields it shares with Release 3.2.

## 2. Structure [IPM p.A-7]

Two units can run in parallel:

- the **mapping facility** translates PS addresses to 432 addresses for
  windows 0 to 4 and moves the data;
- the **function request facility** executes functions, one at a time.

There are two reference modes, given by processor status bit 5:

| | Physical (0) | Logical (1) |
| --- | --- | --- |
| Entered by | INIT, or IPC 17 | first local IPC after entering physical mode |
| Window target | 24-bit physical base address | access selector for a data segment |
| Functions | codes 00 to 03 | codes 00 to 1B, without 0D |
| Window 4 | may be remapped | fixed; attributes come from the processor object |
| Global IPCs | ignored | accepted if Broadcast Acceptance Mode is set |

## 3. Windows [IPM ch.3, pp.A-15 to A-20]

| Window | Use |
| --- | --- |
| 0 | random or block mode |
| 1 | random mode, memory or interconnect space |
| 2, 3 | random mode, memory |
| 4 | control window, onto the control window area of the processor data segment |

### 3.1 Attributes

Each map entry is four double bytes: Entry State, Base Address, Mask and Base
Displacement.

- **Size and base.** The subrange is 2^n bytes within the IP's 64K range. The
  mask is ones followed by n zeros. The base must be a multiple of the size.
  Subranges of open windows must not overlap [pp.3-4, A-18]. For n see I4.
- **Mode.** Entry State bit 1. Setting it on windows 2 to 4 faults.
- **Direction.** Bit 2 allows reads, bit 3 writes. It must not exceed the
  rights in the access descriptor. Block mode allows only one of the two
  [pp.3-6, A-18].
- **Transfer state.** 00 in progress, 01 ended by count, 10 forced
  termination, 11 fault. States 01 and 10 occur only in block mode.
- **Overlay.** The IP asserts INH1 so that PS memory at the same address stays
  silent. Without it, co-located memory gives an undefined result [p.3-7].
- **Base displacement.** The window starts this many bytes into the segment.
- **Exclusive mapping.** Opening a window sets the windowed bit in the object
  table entry of the base object, and closing clears it. No second window of
  any IP can then open on the object or on a refinement of it. GDPs do not
  check the bit [pp.2-9, 3-5].

### 3.2 Random mode [pp.3-9 to 3-13]

An address outside every open subrange gets no response. For a match, with
`d` the offset from the subrange base:

    adjusted length = object length - base displacement
    visible length  = min(adjusted length, subrange size)
    432 address     = segment base + base displacement + d

The transfer needs the right direction, `d` within the visible length (I5) and
a 432 address below 2^24. Otherwise the window faults and no data moves.

### 3.3 Block mode, window 0 [pp.3-14 to 3-19, A-16]

- The Block Count operand is the byte count **minus one** (0 to 65,535). The
  counts reported in the control window are actual byte counts [p.A-16].
- Bounds are checked on opening. During the transfer only direction and count
  are checked.
- The PS address does not select the byte: every access in the subrange moves
  the next byte or double byte. The PS may sweep addresses or repeat one.
- Reads are prefetched, and writes post-stored, in 8-byte packets through an
  on-chip FIFO. A write acknowledge does not mean that the data is in memory.
- **Normal end.** The last short packet is written automatically, transfer
  state becomes 01 and the AP is interrupted.
- **Early end.** The AP first requests ALTER MAP with transfer state 10, which
  empties the FIFO, then again with Map Valid 0. Closing without the first step
  gives the Incomplete Block Transfer Fault, and the window stays open. Forced
  termination of any other window gives the Forced Termination Fault. Only the
  transfer state field changes in the entry [p.G-1].
- An access after the end faults the window (post termination).
- An IPC that invalidates windows can end a write in mid-transfer. Buffered
  data may be lost and the count transferred is not recorded [p.G-1].

### 3.4 Interconnect, window 1 [pp.1-23, 3-20]

Interconnect space is an array of even-addressed double-byte registers.
Register 0 holds the processor ID in its low byte and register 2 is the IPC
register. Logical mode maps an interconnect object, and physical mode a 24-bit
base. The base displacement must be zero [p.G-1].

### 3.5 Window faults [pp.6-4, A-19, A-20]

The IP records a fault code and displacement for the window in the control
window area, sets transfer state 11 and interrupts the AP. While faulted, the
window acknowledges accesses with NAK/ and moves no data, so that a DMA
controller can run on safely. It must be closed before it is reopened. Fault
code bits: 0 write, 1 bus error, 2 access rights, 3 segment bound, 4 memory
overflow, 5 direction, 6 post termination, 7 partial block overflow (double
byte requested with one byte left), 8 block overflow, 15 internal.

## 4. Control window [IPM pp.A-9 to A-21]

The control window area starts at double byte 4 of the processor data segment.
Byte offsets within it:

| Offset | Field | Offset | Field |
| --- | --- | --- | --- |
| 00 | PS state | 20–33 | Results |
| 02 | IPC state | 34 | IPC function request |
| 04 | Alarm state | 38 | Block count |
| 06 | Dispatching state | 3A | 432 displacement |
| 08 | Reconfiguration state | 3C | PS displacement |
| 0C | Process selection index | 40–67 | Map entries 0 to 4 |
| 0E | Function state | 68–7B | Window fault information 0 to 4 |
| 10 | Function code | 7C | Selected index |
| 12–1F | Operands 0 to 6 | 7E | Selected state |
| | | 80–99 | Processor fault information |

The area is 154 bytes. The processor data segment must hold it all, or a fatal
error can follow [p.G-1].

## 5. Functions [IPM ch.4, App. B]

### 5.1 Protocol

1. The AP writes the process selection index (kept from the previous request
   if unchanged), clears the function state, and writes the operands.
2. The AP writes the function code byte at offset 10H. This starts execution.
   Offset 11H is reserved.
3. The IP sets the completion state to 0001, then qualifies and locks the
   selected process, decodes the code, fetches the operands and executes.
4. The IP writes any results, sets the completion state to 0000 with the fault
   level, and interrupts the AP unless that is inhibited.

A request made while another is in progress has an undefined result. Windows 0
to 3 keep working during a function. Booleans are one byte: bit 0 is the value
and the other bits are undefined. After a fault the results are undefined.
Without a result, the field is unchanged [p.4-11].

SEND, RECEIVE and the surrogate forms can complete *blocked*, shown by function
state bits 4 and 5. The process then has to be dispatched again (section 7).

### 5.2 Operands

- **Access selector.** Bits 1:0 choose entered access segment 0 to 3 (0 is the
  context access segment itself) and bits 15:2 index an access descriptor.
- **Process selection index.** A byte offset into the process selection list:
  process 5 is 20 [p.B-5]. See I8 for the origin of the list.

### 5.3 Function list

| Code | Function | Code | Function |
| --- | --- | --- | --- |
| 00 | ALTER MAP AND SELECT DATA SEGMENT | 0F | INSPECT OBJECT |
| 01 | SEND TO PROCESSOR | 10 | LOCK OBJECT |
| 02 | SET PERIPHERAL SUBSYSTEM MODE | 11 | UNLOCK OBJECT |
| 03 | READ PROCESSOR STATUS | 12 | SEND |
| 04 | COPY ACCESS DESCRIPTOR | 13 | CONDITIONAL SEND |
| 05 | NULL ACCESS DESCRIPTOR | 14 | RECEIVE |
| 06 | ENTER GLOBAL ACCESS SEGMENT | 15 | CONDITIONAL RECEIVE |
| 07 | ENTER ACCESS SEGMENT | 16 | SURROGATE SEND |
| 08 | AMPLIFY RIGHTS | 17 | SURROGATE RECEIVE |
| 09 | RESTRICT RIGHTS | 18 | BROADCAST TO PROCESSORS |
| 0A | RETRIEVE TYPE REPRESENTATION | 19 | INDIVISIBLE ADD SHORT ORDINAL |
| 0B | RETRIEVE PUBLIC TYPE REPRESENTATION | 1A | INDIVISIBLE INSERT SHORT ORDINAL |
| 0C | RETRIEVE TYPE DEFINITION | 1B | DISPATCH |
| 0E | INSPECT ACCESS DESCRIPTOR | | |

Code 0D was RETRIEVE REFINED OBJECT in Release 1.1 [IPM1 p.B-4] and was removed
in 2.0. ASSUMPTION: it now gives the Invalid Opcode Fault, like any unlisted
code; the manual does not say so. In physical mode, code 00 is ALTER
MAP AND SELECT PHYSICAL SEGMENT.

Operators that Table 2-2 marks as identical on both processors follow the
**Release 2** GDP definition, which has not been located. The Release 3.2
algorithms in the 43202 spec are a guide, not a source, for them (I10).

### 5.4 Functions specific to the IP

- **ALTER MAP AND SELECT DATA SEGMENT.** Operands: window (0 to 3), entry
  state, base address, mask, access selector, base displacement, block count
  (block mode only). To close a window only the first two are needed. It can
  remap an open random window in one call, by closing and reopening it. After a
  fault in this function, invalidate the window before a retry, since the
  object's windowed bit may already be set [p.G-1].
- **ALTER MAP AND SELECT PHYSICAL SEGMENT.** Takes a 24-bit physical address in
  operands 4 and 5, can also change window 4, and does not update the
  mapping facility area. Random windows get a segment length of 65,536 bytes.
- **SET PERIPHERAL SUBSYSTEM MODE.** Loads the PS state word: bit 0 Write
  Sample Delay, bits 2:1 XACK Delay, bit 3 Interrupt Inhibit. Logical mode also
  needs an access descriptor for this IP's own processor object with the high
  type right. The legal (XACK, write sample) pairs are (00,0), (00,1), (01,0)
  and (10,1). The others give the Illegal Combinations Fault.
- **INDIVISIBLE INSERT SHORT ORDINAL.** Result = (source AND NOT mask) OR
  (value AND mask), written indivisibly. The original value is returned. The
  GDP form takes different operands [p.G-2].
- **INDIVISIBLE ADD SHORT ORDINAL.** Wraps modulo 2^16 with no overflow fault.
- **DISPATCH.** See section 7.

## 6. Interprocessor messages [IPM pp.A-21, A-22]

| Code | Message | Code | Message |
| --- | --- | --- | --- |
| 0 | Select Process (wakeup) | 7 | Suspend and Requalify Processor |
| 1 | Start Processor | 8 | Invalidate Process Selection Index |
| 2 | Stop Processor | 9–14 | GDP only; unused by the IP |
| 3 | Set Broadcast Acceptance Mode | 15 | Close windows 0 to 3, unlock I/O locks |
| 4 | Clear Broadcast Acceptance Mode | 16 | Generate PS Reset (PSR pin) |
| 5 | Flush Object Table | 17 | As 15, and enter physical mode |
| 6 | Suspend and Fully Requalify Processor | | |

After responding, the IP sets the local or global response bit in the IPC
state, or the dispatching state for code 0, and interrupts the AP. Codes 6, 15
and 17 force termination of a block transfer [p.3-16]. Code 6 closes windows 0
to 3 and reloads window 4 from the processor object [p.3-2].

Sending needs a type right in the processor access descriptor [p.A-9]: low bit
broadcast, middle bit local IPC, high bit SET PS MODE and DISPATCH.

## 7. Processes and dispatching [IPM pp.2-7, 2-8, B-12.5, A-21]

- One process has one context, a refinement of the process object, for life.
  The IP keeps no process clock and does no scheduling. AP software picks a
  process with the process selection index in each request.
- Only a process with Ready = 1 can be selected. Otherwise the Process Not Ready
  Fault occurs.
- **DISPATCH** does a surrogate receive with the processor carrier at the
  processor's normal dispatching port. If the port is empty, the carrier waits
  there and the function ends. A process arriving later causes IPC 0. If a
  process is found, the IP acts as if IPC 0 had arrived, without the IPC
  interrupt. The AP tells the cases apart by the dispatching state.
- On selection, the selected index and selected state are copied from double
  bytes 8 and 9 of the process carrier data segment. The state is not
  interpreted.
- DISPATCH suspends the current process first. Faults in between are therefore
  processor-level [p.G-2].

## 8. Initialization [IPM App. E, pp.5-1, A-11]

**INIT** aborts all activity, enters physical mode, clears Broadcast Acceptance
Mode, opens the windows below and interrupts the AP. PS accesses before that
interrupt have an undefined result.

| Window | Mode | PS range | 432 base | Direction | Overlay |
| --- | --- | --- | --- | --- | --- |
| 0 | block, 64K bytes | 7E00–7EFF | 0 | write | yes |
| 1 | interconnect | 8000–FFFF | 0 | read/write | yes |
| 4 | random | 7F00–7FFF | 0 | read/write | yes |

Memory under window 4 must work before the first function request, since the IP
updates the function state there. Because window 4 starts at physical address
0, its function area overlaps the initial object table directory at address 8.
The AP must move window 4 before it loads that directory (I19).

The **first local IPC** starts the processor:

1. Read the processor ID from the low byte of interconnect register 0.
2. Use the object table directory at physical address 8. Its first storage
   descriptor locates an object table, which the processor ID indexes to find
   the processor object.
3. Qualify and lock the processor object, open window 4 from map entry 4 in its
   data segment, and set logical mode at the very end.
4. Read the IPC message from the local communication segment, act on it, and
   interrupt the AP.

A fault during qualification is a physical-mode fault and the IP returns to
physical mode. The processor object may stay locked and window 4 may already
have moved [p.G-3].

## 9. Faults [IPM ch.6, App. C]

### 9.1 Levels and reporting

| Level | Recorded in | Action |
| --- | --- | --- |
| Context | context fault area, process DS 68–80 | function state 01, interrupt |
| Process | process fault area, process DS 81–93 | function state 10, process sent to its fault port, interrupt |
| Processor | processor fault area, control window 64–76 | processor status Faulted, function state 11, interrupt |
| Fatal | nothing | all five windows close, FATAL/ and PSR asserted |

Physical-mode faults are all reported at context level, in the processor fault
area.

Escalation [pp.6-3 to 6-5, A-7]:

- a second fault while handling a context fault becomes process-level;
- a second fault while handling a process fault, or a process or context fault
  with no process bound, becomes processor-level;
- a processor fault before the AP has recorded the previous one is fatal;
- with Fault Vector = 1 (Release 2.1), process-level faults become
  context-level, or processor-level if the context is already faulted.

At least one process should have Fault Vector set. If every process is faulted,
no function can run [p.G-2].

The fault information area is 13 double bytes. The Execution State is nonzero
only for port and IPC functions and tells the handler how far they got. Only
bits 5:0 of the Operator ID are valid [p.G-2]. ID 0 means a fault during
decoding.

### 9.2 Fault codes

Bits 14:13 give the type.

- **10, memory access.** Bits 12:8 are flags that can combine: test write
  rights, bus error, memory overflow, segment bounds, access rights. Bits 7:6
  give the access: 0x memory, 10 interconnect, 11 access segment. Bit 5 is
  read-modify-write and bit 4 write. Bits 3:0 name the segment: 0 context AS,
  1–3 entered AS 1–3, 4 object table directory, 5 object table, 6 processor AS,
  7 processor DS, 8 context DS, 9 process AS, A process DS, B–E work A–D,
  F mapping facility.
- **11, type test.** Bit 15 = 0: bits 4:0 are the expected system type and bits
  6:5 the processor class (00 all, 01 GDP, 10 IP). Bit 15 = 1: bits 4:0 are the
  expected low bits of the object table entry (allocated, base type, valid, and
  two bits of entry type). Bit 7 means that the fault arose while qualifying an
  object table.
- **0x, all others.** Bits 5:4 are the level (00 context, 01 and 10 process, 11
  processor) and bits 3:0 the fault.

Encodings are shared: a handler needs the operator ID as well as the code. Three
faults have a different encoding in Release 3.2: Carrier Queued, Process
Level Objects Lock and Race Condition.

## 10. Interrupts [IPM App. D]

INT is one pulse for every event, so the AP must poll each source:

| Source | Indicator |
| --- | --- |
| Function done or faulted | function state |
| Window ended or faulted | transfer state of each map entry |
| Local or global IPC | IPC state bits 0 and 1 |
| Alarm, dispatching, reconfiguration | bit 0 of each state word |

The AP should clear an indicator with INDIVISIBLE INSERT SHORT ORDINAL. A second
event can pulse INT while the first is being handled, so a handler may find
nothing to do. INIT, IPC, window fault and fatal fault interrupts are never
masked [p.A-13].

## 11. External interface [DS]

The data sheet is Preliminary and describes the earlier Release 1 part (I18).

### 11.1 Pins

`/` marks active low. Checked = covered by functional redundancy checking.

| Group | Pins | Dir | Checked |
| --- | --- | --- | --- |
| Packet bus | ACD15–0 | I/O | yes |
| | PRQ | O | yes |
| | ICS | I | |
| | BOUT | O | |
| System | ALARM/, CLR/, PCLK/, INIT/ | I | |
| | FATAL/ | O (I during INIT/) | |
| Clock | CLKA, CLKB | I | |
| Error | HERR | O open drain (I during INIT/) | |
| PS bus | AD15–0 | I/O | yes |
| | BHEN/, CS/, WR/ | I | |
| PS timing | ALE, OE, SYNC | I | |
| PS buffer | DEN/ | O | yes |
| PS interlock | HLD | O | yes |
| | HDA | I | |
| PS acknowledge | XACK/, NAK/, INH1 | O | yes |
| PS control | INT, PSR | O | yes |

### 11.2 432 side

- The packet bus is the one used by the GDP. The first cycle carries the access
  specification and address bits 7:0, the second address bits 23:8, and data
  follows in double bytes. PRQ high in the second cycle cancels the access.
- ICS means IPC pending, stretch, or bus error, depending on the cycle. On an
  IPC the IP reads interconnect register 2. Bit 2 is reconfigure, bit 1 global
  and bit 0 local, served in that order.
- INIT/ must last at least 10 clocks. FATAL/ and HERR are then sampled to make
  each side a master or a checker: FATAL/ for the 432 side and HERR for the PS
  side, 0 = master, 1 = checker.
- PCLK/ low for one clock decrements the system timer, and for two or more
  resets it.
- CLR/ traps the IP, aborts bus activity and asserts FATAL/. The next IPC then
  acts like INIT/. A second CLR/ is ignored until that IPC or INIT/.

### 11.3 Peripheral Subsystem side

- The IP looks like up to 64K bytes of memory. ALE latches the 16-bit address,
  BHEN/, CS/ and WR/. Wider addresses are decoded outside, into CS/.
- BHEN/ and AD0 select the transfer: 00 double byte, 01 high byte, 1x low byte.
- SYNC tells the IP that address and control are valid. OE enables read data,
  and its fall ends the cycle.
- HLD and HDA hold PS bus masters off while the IP changes internal registers.
- Write data is sampled one clock after SYNC with Write Sample Delay 0 and two
  with 1. INIT selects the slower.
- NAK/ one half clock before XACK/ marks a faulted access. In physical mode it
  can also reveal an unpopulated interconnect address.
- INT is two clocks wide.

XACK/ timing, in clocks after the rising edge of SYNC [DS Table 9]:

| XACK Delay | No overlay, read | No overlay, write | Overlay |
| --- | --- | --- | --- |
| 00 | may precede SYNC | may precede SYNC | may precede SYNC; do not use |
| 01 | 0 | 1 | 2 |
| 10 | 1 | 2 | 2 |
| 11 | illegal | illegal | illegal |

Delay 00 is the advanced acknowledge for buffered (block) accesses. With
overlay on window 0 in block mode it is not effectively delayed, so the data
sheet advises against the combination.

## 12. Assumption and discrepancy ledger

"Adopted" is the reading that RTL and models should use until better evidence
appears. AdaPX is a third-party emulator, read as text. It is written from the
same manuals, so its agreement is weak evidence.

| ID | Issue | Adopted | State |
| --- | --- | --- | --- |
| I1 | Operator IDs. Every function page prints code + 3. Tables B-1 to B-3 print ID = code, and p.C-3 refers to them. In IPM1 the tables also say code + 3 | code + 3. Page 6-1 says the two values differ, ID 0 is reserved for decode faults, and the DISPATCH page added by Change 2 prints 30 for code 1B. AdaPX agrees. Against it: Change 2 marks the tables as revised | Open; make it a parameter |
| I2 | RETRIEVE functions. The 0A box names operand 1 "type control" but its text says source object. The 0B box has a type definition operand that its text omits | The text: operand 1 is the source in both, and 0B ignores operand 2 | Open |
| I3 | Block count in physical ALTER MAP. The text [p.B-7] puts it in the sixth operand, which the box uses for address bits 23:16. The box marks operand 6 reserved | Operand 6, as in logical mode, minus one | Open |
| I4 | Largest subrange: 2^15 [p.3-4] or 2^16 [p.A-18] | Accept a 2^16 mask. A 64K subrange cannot coexist with window 4 in the same range | Open |
| I5 | Displacement limit: "less than or equal" [p.3-9] or "less than" the visible length [Fig. 3-2] | Less than; the other would read past the end | Resolved by the figure and the p.3-12 example |
| I6 | Block bounds. Figure 3-2 defines the visible length from the byte count, then compares the two | Fault if base displacement + bytes to transfer exceeds the object length [p.3-14] | Resolved |
| I7 | ALTER MAP copies the access descriptor into the "current context" [p.B-6], but the mapped data segment slots are in the processor access segment [p.A-8] | Processor AS entries 16 to 20 | Open |
| I8 | Process selection list starts at AS entry 21, and process 1 has index 4. Whether offset 0 is entry 21 or 20 is not stated. The sample program also says that the selected index "will equal one" where its own constant is 4 | Offset 0 is entry 21 (process 0). AdaPX uses entry 20 + n and rejects index 0 | Open |
| I9 | IPC 8 invalidates the process selection index here, but ARM p.9-33 says that IPs ignore codes 8 to 14 | Implement it; the ARM covers a later release | Release difference |
| I10 | IPM gives no access descriptor, object table entry, port, carrier or communication segment layout and defers to a GDP manual. The Release 2 edition (171860-002) was not found online | Descriptors: use `ip_r2_descriptors.tsv`. ASSUMPTION: WUG names no component release, so applying it to 2.1 is inferred. IPM p.C-5 confirms bits 0 to 4 and the system types; iMAX, whose next version was to adapt to Release 3, confirms the rights bits, field set and type codes. Ports, carriers and communication segments: none; do not substitute Release 3.2 layouts silently | Descriptors resolved by inference. **Port, carrier and communication segment layouts still block SEND, RECEIVE, DISPATCH and IPCs** |
| I11 | Processor binding faults print system type 00101 (process) on p.C-7, and 00110 (processor) on pp.C-9 and C-10 | 00110 | Probable misprint |
| I12 | PS state after INIT is not given. DS says the slowest write sampling is set | 0101: write sample delay 1, XACK delay 10, interrupts on | Assumption |
| I13 | The level of memory access and type test faults is not stated | Process level, as in Release 3.2 | Assumption |
| I14 | Table E-1 omits windows 2 and 3 | Closed | Assumption |
| I15 | The Appendix F program sends with code 16H and the message in operand 1. The function pages give SEND as 12H with the message in operand 3. Its control window declaration also omits base addresses and the reconfiguration state | The function pages and Appendix A. Only constants that agree with them are used as checks | Resolved |
| I16 | A faulted window is "closed" [p.6-4] but still acknowledges accesses [p.3-2] | It stays mapped in the faulted state | Resolved by p.3-16 |
| I17 | Window fault code bit 2, access rights, has no description | Not generated; reads as 0 | Assumption |
| I18 | DS predates Release 2: it lists refinement, DELAY and READ PROCESS CLOCK for the IP, and no indivisible operators | Use DS only for pins and bus protocol | Resolved |
| I19 | Window 4 after INIT covers physical addresses 0 to FF, including the object table directory at 8. The manual does not mention the conflict | Hardware does nothing special; software moves window 4 | Inference |
| I20 | Physical SEND TO PROCESSOR takes the address of a segment "which contains the image of the IP's processor object" [p.B-30] | The operand is the physical address of the target's local communication segment. Intel's own interface names it `psor_lcom_adr` [iMAX p.IOI-57]; AdaPX does the same | Resolved by iMAX; the segment's field layout is still I10 |

## 13. Verification notes

- The windows, function protocol and physical mode can be specified and built
  without I10. So can logical-mode addressing, with the inferred descriptor
  layouts. Sending any IPC, including the startup message, needs the
  communication segment layout, and port functions need the port and carrier
  layouts (I10).
- The oracle must not be derived from the RTL. Usable external checks so far are
  the Appendix F constants, the worked example on p.3-12, and Figures 3-4 to 3-6.
- iMAX documents the PL/M-86 interface of Intel's IP controller [ch. IOI], a
  source for checking constants. No complete controller program or 432 memory
  image for Release 2 has been located, so the repository's real-software
  requirement is unmet.
