# Specification: Intel iAPX 43204 (Bus Interface Unit)

**Status: specification of the whole chip, implemented in RTL. Nothing has been
compared with an independent source.** The target is architectural behaviour: registers, bus messages,
arbitration order, processor bus cycles, error reporting and recovery. Electrical
compatibility and the BIU's own undocumented latency are out of scope.

A Bus Interface Unit (BIU) joins one processor bus (ACD) to one memory bus
(MACD). A processor module has one BIU for each memory bus it uses. The BIUs
decide between them which bus serves an access, arbitrate for that bus, and
detect, report and recover from hardware faults without software help. The
memory side of the same bus is the [43205 MCU](../../intel_43205/spec/spec.md).

Rules shared by both chips (bus messages, error reports, recovery, bus
switching) are specified here.

## 1. Sources

| Tag | Document | Use |
| --- | --- | --- |
| ICA | 172487-001 iAPX 432 Interconnect Architecture Reference Manual, Dec 1982 | Primary |
| DS | 210963-001 iAPX 43204/43205 data sheet, Mar 1983, Preliminary | Pads, electrical limits |
| P880 | [US 4,473,880](https://patents.google.com/patent/US4473880A/en), filed Jan 1982 | Arbitration algorithm |
| P307 | [US 4,480,307](https://patents.google.com/patent/US4480307A/en), filed Jan 1982 | Bus grant rules, RMW queue, Force Bad ECC |
| P494 | [US 4,438,494](https://patents.google.com/patent/US4438494A/en), filed Aug 1981 | Cross-check of error handling; ACD bus time-out |
| P535 | [US 4,503,535](https://patents.google.com/patent/US4503535A/en), filed Jun 1982 | State diagrams of recovery and bus switching, compared in 6.4 and 7 |
| P534 | [US 4,503,534](https://patents.google.com/patent/US4503534A/en), filed Jun 1982 | Shadowing, compared in 8.2 |
| P308 | [US 4,315,308](https://patents.google.com/patent/US4315308A/en), filed Dec 1978 | Processor bus, earlier version |
| GDS | 171873-001 iAPX 43201/43202 data sheet, Feb 1981, Preliminary | Processor bus cycles. The 43203 data sheet 171874-001 repeats its tables |

Page numbers without a tag are printed ICA pages. **The patents describe an
embodiment, not necessarily the shipped part.** They are used only where ICA is
silent, and each such rule is marked with its patent and has a ledger entry.
P307 gives 13 of ICA Appendix F's 14 message formats identically (J9 is the
exception).

ICA refers to a separate *Electrical Specification* (172867). No copy was found.

### 1.1 Tables

| File | Contents |
| --- | --- |
| [`biu_registers.tsv`](biu_registers.tsv) | 45 register fields with INIT value, access and page |
| [`biu_init.tsv`](biu_init.tsv) | INIT parameters |
| [`biu_pins.tsv`](biu_pins.tsv) | 68 pads |
| [`ic_bus_messages.tsv`](ic_bus_messages.tsv) | 15 memory bus messages |
| [`ic_error_types.tsv`](ic_error_types.tsv) | 16 error report types and actions |
| [`ic_interleave.tsv`](ic_interleave.tsv) | Address reordering |
| [`ic_bus_states.tsv`](ic_bus_states.tsv) | Bus states |
| [`ic_bus_transitions.tsv`](ic_bus_transitions.tsv) | The five printed switching diagrams, and P535's |
| [`biu_acd_access.tsv`](biu_acd_access.tsv) | Access word of the processor bus |
| [`biu_acd_states.tsv`](biu_acd_states.tsv) | States of the processor bus |

`python3 scripts/check_interconnect_tables.py` checks these and the 43205
tables; section 12 says what it can and cannot show.

## 2. Addressing

### 2.1 Interconnect space [E-1, E-2]

| Address bits | Processor-local (P-local) | Node-local (N-local) |
| --- | --- | --- |
| 23:21 | 000 | 111 |
| 20:15 | reserved | reserved |
| 14:10 | reserved | register |
| 9:7 | reserved | bus ID |
| 6:1 | register in bits 7:0 | module ID |
| 0 | | byte |

- P-local register 00 is the processor ID and 02 the IPC register. IPC accesses
  use the memory bus on both bus 0 and bus 2, but only one of the two BIUs
  answers the processor [9-3, J16, J25].
- Module ID 63 means "my-BIU": the BIU of this module on the addressed bus
  answers without using the memory bus. IDs 0 to 62 are real modules.
- A two-byte access needs an even address [F-4].
- A married BIU answers to its logical ID instead of its module ID [B-9].
- Register numbers not in the table are reserved.
- Only one process may access a node at a time; software must ensure it [9-3].

### 2.2 Memory space

- The BIU compares address bits 23:16 with Memory Start and Memory End, and the
  interleave bits with its bus ID [B-17, B-22]. INIT sets both to 0.
- Mask bits 1:0 choose bus interleaving: address bit 6 selects between bus ID
  bit 0 values and address bit 7 between bus ID bit 1 values (inferred from the
  pairs on pp.6-13, 6-14; J10). Mask bit 2 interleaves modules only.
- The BIU then reorders the address as in `ic_interleave.tsv`. No bit is
  dropped, so addresses stay unique when two buses merge onto one [6-11].
- The BIU recognizes a normal and a back-up range. The State register enables
  each (section 7).

### 2.3 Accesses that span two buses

An access crossing a 64- or 128-byte interleave boundary is a multiple module
access (MMA). Two BIUs share it [6-12, DS p.14]:

- MMAL/ covers the low part and MMAH/ the high part. Each is asserted at the
  start and released when that part has finished on the memory bus.
- A line asserted again for one cycle says that part met an error. The access
  is then retried or cancelled.
- On a read, the low BIU returns its bytes first. The high BIU counts them on
  ICS and continues. For an odd start address both drive the bus at the
  boundary: the low BIU on ACD7:0 and the high BIU on ACD15:8.

Let *n* be the bytes below the boundary and *L* the length. The low BIU serves
transfers 0 to ceil(*n*/2)-1 and the high BIU floor(*n*/2) to ceil(*L*/2)-1, so
the high BIU waits for floor(*n*/2) transfers. They share one transfer exactly
when the start address is odd. The high BIU then carries its own first byte on
ACD15:8, although that byte is the low byte of its memory bus message (J21).
Examples for a 64-byte boundary, offsets counted within the block:

| Offset | Length | Low bytes | High bytes | Low transfers | High transfers |
| --- | --- | --- | --- | --- | --- |
| 62 | 4 | 2 | 2 | 0 to 0 | 1 to 1 |
| 63 | 2 | 1 | 1 | 0 to 0 | 0 to 0 |
| 63 | 8 | 1 | 7 | 0 to 0 | 0 to 3 |
| 59 | 10 | 5 | 5 | 0 to 2 | 2 to 4 |
| 49 | 16 | 15 | 1 | 0 to 7 | 7 to 7 |

No access touches three buses: the longest is 16 bytes, the smallest block 64.

## 3. Memory bus messages

`ic_bus_messages.tsv` gives the first word and the control (CTL) sequence.

- A request carries address bits 23:16 with the operation, then bits 15:0,
  then write data. Length is 1 to 16 bytes, coded as length minus one.
- CTL 000 (request) or 010 (reply) warns that one cycle remains.
- Data is packed from the low byte of the first data cycle, whatever the address (J10).
- An idle bus floats to all ones, which is CTL 111 and valid parity.
- Parity: CHK1 makes the ones among odd-numbered MACD bits, CTL1 and CHK1 even.
  CHK0 makes those among even-numbered MACD bits, CTL2, CTL0 and CHK0 odd
  [5-13, DS p.17].
- A receiver waits two cycles after a message before using it, so that an error
  report can stop it [7-7].

### 3.1 Pipeline

- Up to three requests may await replies. Replies return in request order.
- A request raises the depth, a reply lowers it, a notification leaves it
  unchanged but also waits while the pipeline is full [P307].
- A BIU may drive a request or notification when its grant is at the head of
  the grant queue, the pipeline is not full and the bus is not busy.
- A node may drive a reply when it is next to reply, the bus is not busy, and
  either no grant is waiting or the pipeline is full [P307].

### 3.2 Timeout

If a reply does not come within the timeout (section 6.2), every node treats it
as received. The waiting BIU signals a bus error to its processor. No error
report is made. This is meant for configuration mistakes [5-17, 5-18].

### 3.3 Read-modify-write

The lock is held in the MCU [6-12]. ICA gives the messages but not the protocol.
From P307:

1. An RMW read goes through normal arbitration.
2. The MCU replies with data and locks, or with "RMW Read Locked" (FFFC).
3. On FFFC the BIU puts the access on its RMW queue and sends RMW Enqueue
   (notification FFFF). All other BIUs queue a matching place.
4. A BIU whose RMW read arrives while others are queued joins the queue behind
   them.
5. "RMW Write Acknowledge" (FFFE) pops every RMW queue. The BIU whose turn it is
   repeats its RMW read.
6. Ordinary reads and writes continue throughout.

Queue depth and the size of the locked region are not documented (J7).

## 4. Arbitration [P880]

ICA promises this in Appendix F but omits it. DS confirms the signals and a
"binary arbitration sequence" on a 6-bit ID. The ID is the Logical ID [B-9, 10-6].

1. **Time order.** A BIU with a new request asserts NREQOUT for one cycle. Every
   cycle with NREQ/ low opens one slot in all BIUs' queues, which fill in step.
   Slots are served first come, first served.
2. **Within a slot.** Every BIU with a request in the oldest slot asserts RQOUT.
   RQ/ and CONT/ show the count one cycle later:

   | RQ/ | CONT/ | Meaning |
   | --- | --- | --- |
   | 1 | 1 | none |
   | 0 | 1 | one: that BIU is granted |
   | 0 | 0 | two or more: examine the next ID bit |

   On contention, a BIU with a 0 in the current bit (most significant first)
   keeps requesting; one with a 1 holds. A holder that then sees any request
   drops out until the next grant. If it sees none, all holders examine their
   next bit. After each grant the remaining BIUs start again.
3. **Grant queue.** Grants enter a three-deep queue in every node, so
   arbitration runs ahead of the bus. The slot closes when all are granted.

So within a slot the lowest logical ID wins. INIT loads the module ID with its
bits reversed, to spread priority over neighbouring modules [B-9].

The checker runs these rules on the patent's five-module example and gets its
grants (5, 1, 2, 4, 3) in its cycles (5, 9, 14, 17, 19).

## 5. Interprocessor messages

- A processor writes a destination ID to its IPC register. The BIUs send it as a
  notification on buses 0 and 2, treated like an MMA so both copies agree [9-3].
- ID 0 is broadcast. A BIU accepts a message whose ID matches its Processor ID.
- A read returns bit 0 local, bit 1 global and bit 2 reconfigure [B-20]. Service
  order is reconfigure, global, local [P494; also the 43203 spec].
- The BIU on bus 0 answers if its normal range is enabled, and the one on bus 2
  if its back-up range is. The other updates its copy.
- Every BIU raises its own reconfigure bit on any permanent error [8-9], unless
  recovery is disabled [10-1].

## 6. Error handling

### 6.1 Report

A report is 17 bits, serial, most significant first: start 1, 0; sequence;
type (4); bus ID (3); module ID (6); even parity [7-5]. A one is low on the line
and wins a wired OR, so the higher type wins, then the higher node ID. A node
that sends 0 and reads 1 stops.

1. The detecting node sends on BERL with sequence 0, starting no later than one
   clock after the last cycle of the faulty message. The bus stops at the start
   bits.
2. BIUs on that bus repeat it on MERL with sequence 1.
3. All BIUs repeat it on BERL with sequence 1. Then every node logs it.

A report further along wins over an earlier phase, and a line already in use
blocks new senders [7-8]. A fault seen on the report lines themselves sets a
flip-flop. The node propagates "No Error" this time and reports BERL or MERL
Parity in the next cycle [7-9].

`ic_error_types.tsv` lists causes and actions. When several apply, a module
error outranks an arbitration error, which outranks parity [5-15].

The log keeps the latest report and a count that stops at 3. An Interchange
command clears the count and sets the permanent bit in all nodes [7-14]. With
master/checker pairs, software must do this before reading the log after a cold
start, because the two may differ.

### 6.2 Recovery [ch.8]

One interval is used for all timeouts:
`(Timeout Duration * 65536 + 128)` clocks, or 16 us to 2.09 s at 8 MHz.

1. After logging, all nodes wait one interval with the bus idle. Bus
   arbitration state is discarded, new processor requests are stretched, and
   errors are ignored except Unsafe Module, which is latched.
2. The permanent error window lasts one more interval. Pending accesses are
   retried in two slots. First come writes, RMW writes, Force Bad ECC, and RMW
   reads whose other half is done. Then come reads and other RMW reads.
3. In an MMA, the half already done of an RMW read is repeated as a plain read,
   and of an RMW write as a plain write, so locks are neither waited for nor
   cleared twice.
4. The primary of a married pair starts as the active one.
5. An error is **permanent** if it repeats in the window with the same type and
   the same area: bus ID for bus errors, module ID for module errors, both for
   bus/module errors. Unsafe Module is permanent at once. The second report must
   be complete before the window ends; one completed later is a new error [P535,
   P494] (J24).

After a permanent error, each node acts on its own during the start of the next
waiting interval [8-7 to 8-9]:

| Node | Action |
| --- | --- |
| In the failed module | Bus state 0000, interconnect access disabled, MERL ignored. It still answers register and IPC requests, and reports errors as Bus/Module-Low |
| Married to the failed module | Clear Married, and serve every access |
| On the failed bus | Switch the bus state (section 7); stop error reports and MERL propagation |
| On its partner bus | Take over both address ranges, if paired |
| With half of an MMA write done, module failed, not married | Send Force Bad ECC to its own half, so that the inconsistent data cannot be read [9-4] |

Force Bad ECC is `1010LLLL` with the address of the bytes already written. The
MCU acknowledges it like a write [P307] (J8).

### 6.3 Bad access flag [9-2, 10-3]

A timeout or a deactivated bus during an N-local access sets Diagnostic bit 6.
Until it is cleared, N-local accesses other than my-BIU do nothing: reads return
undefined data and the processor sees normal completion.

### 6.4 Comparison with the patent's state machines [P535 Figures 5, 6]

Both diagrams were compared with this chapter state by state.

| P535 | Here | Result |
| --- | --- | --- |
| Figure 6, 000 to 001 on a BERL report | Report phase | Agrees |
| 000 to 1-0, and 010 to 1-1, on a MERL report | A BIU waits for the report on its own BERL | Agrees with the propagation in 6.1. **Until then its memory bus keeps running**: "enable pipe" stays on in 1-0. ICA does not say this |
| 001 to 011 when reporting is done | Waiting period starts | Agrees. Error reporting is off |
| 011 to 010 at the timeout | Window starts with the retry | Agrees |
| 010 to 000 at the timeout | Normal operation | Agrees |
| Timer still running in 001 and 1-1 after a report begins in the window | Not in ICA | Adopted (J24) |
| Figure 5, conditions I, II and 0111/1011 | Areas in `ic_error_types.tsv` | Agree, checked by script. Correctable ECC is in none |
| 001 to 110 for type 1101 | Unsafe Module skips the retry | Agrees |
| 001 to 101, labelled 0010 | Detach skips the retry | The label is Attach's code. P535's text says detach, which is 0001. Read as an error in the drawing |
| Married cleared in the failed module and in its spouse | Spouse only | No visible difference: the failed module no longer uses the memory bus |
| Force Bad ECC only if the failed node is on **another** bus | "Half of an MMA write done" | Agrees, and is more exact: the failed node cannot send for itself |

## 7. Bus switching

Buses pair as 0/2, 1/3, 4/6 and 5/7. The State register holds, from bit 6 to
bit 3, BEB BEN EB EN: the enables of the partner bus's back-up and normal ranges,
then this bus's own. **The figures print the four bits in the opposite order**;
`ic_bus_states.tsv` gives both.

INIT gives 0000, or normal four-way if ACD7 (redundant bus) is 1. A permanent
module error gives 0000.

Adopted next states, in **figure code**, with AN and AB meaning "activate the
normal (or back-up) bus". Blank means no change.

| State | AN | AB | DN | DB | I |
| --- | --- | --- | --- | --- | --- |
| **Four-way** | | | | | |
| 0000 null | 1000 | 0010 | | | |
| 1000 normal up | | 1010 | 0000 | | |
| 0010 back-up up | 1010 | | | 0000 | |
| 1010 normal | | | 0011 | 1100 | 0101 |
| 0101 interchanged | | | 0011 | 1100 | 1010 |
| 0011 normal down | 1010 | | | 0000 | |
| 1100 back-up down | | 1010 | 0000 | | |
| **Not four-way, redundant bus** | | | | | |
| 0000 null | 1000 | 0010 | | | |
| 1000 normal up | | | 0011 | 1100 | 0010 |
| 0010 back-up up | | | 0011 | 1100 | 1000 |
| 1010 normal | | | 0011 | 1100 | 0101 |
| 0101 interchanged | | | 0011 | 1100 | 1010 |
| 0011 normal down | 1000, or 0010 if SPARE | | | 0000 | |
| 1100 back-up down | | 1000, or 0010 if SPARE | 0000 | | |

- Without four-way interleaving or a redundant bus, only null and normal up
  occur: AN and DN move between them.
- DN and DB are a detach, or a permanent error, on the normal or back-up bus.
- SPARE is bus ID bit 1 on a BIU and 0 on an MCU [6-17].
- Attach must be sent to the *partner* of the bus being activated, because a
  dead bus cannot carry the report [6-18].
- Commands act through their error report and the retry sequence, so no access
  is lost. All are acknowledged first [10-6].

## 8. Checking and shadowing

### 8.1 Master and checker

Two BIUs share their pins. The master drives; the checker compares (functional
redundancy checking, FRC). ACD0 at INIT chooses: 1 master, 0 checker.
Diagnostic bit 2 swaps the roles. MACD, CTL and CHK are compared only while
MBOUT is asserted. NREQOUT is compared always [5-1].

BCHK toggles every clock and loops through the external buffers. ACD6 enables
this buffer check at INIT. BCHK stays low during INIT [9-2].

### 8.2 Primary and shadow

Two self-checking modules can be *married*. They run in lock step with equal
processor and logical IDs. One is active and drives the bus; both receive. The
roles swap after each message that the module sends on the memory bus, starting
with the primary [4-15, 6-5, P534] (J22).

Set-up order: stop both processors; disable IPCs; equalize processor IDs, then
logical IDs; set Shadow in one; write each other's module ID to Spouse ID; set
Married in the primary, then in the shadow; send Clear PU to one BIU of the
pair; enable IPCs; send a local IPC to reset, then a start-up IPC [6-3 to 6-5].

To split them: stop the processor, disable IPCs, clear Married, clear Shadow,
give the former shadow new logical and processor IDs, enable IPCs, and send a
start-up IPC to both [6-6].

## 9. Commands

| Register | Access | Effect |
| --- | --- | --- |
| 18 Clear PU | write | Assert CLRPUOUT; synchronizes a married pair |
| 1B Test Detection | read | Return Test Detection Data while inverting one side of every detector. Reports No Error if all trip, else Module. Not through my-BIU |
| 1C Test Report | write | Send a Test Report. Data 1:0: 00 primary checker, 01 primary master, 10 shadow checker, 11 shadow master |
| 1D Interchange | write | All bus pairs swap roles; clears log counts, sets permanent bits |
| 1E Detach | write | Deactivate the bus this node is on |
| 1F Attach | write | Activate this bus's partner |

Write data is ignored except for Test Report.

## 10. INIT

`biu_init.tsv` lists the pins sampled. INIT/ lasts 20 to 100 clocks [DS].
A MACD parity error during INIT, or a module ID parity error at **any** time,
locks the node in the INIT state until INIT/ is asserted again [9-1]. Outputs are
off and BCHK stops.

The error log's type, bus and module fields survive INIT, to show what caused a
crash [B-6].

## 11. External interface

`biu_pins.tsv` lists all 68 pads. DS limits: 8 MHz maximum, clock period 125 to
1000 ns, CLKB a quarter period behind CLKA, 5 V. INIT lasts 20 to 100 clocks. The
BIU's own latency is not documented.

### 11.1 Processor bus [GDS pp.12 to 18]

The processor drives PRQ and answers to ICS; the BIU is the slave.
`biu_acd_states.tsv` has the states and `biu_acd_access.tsv` the access word.

- **T1**: PRQ high. ACD holds the access word with address bits 7:0.
- **T2**: ACD holds address bits 23:8. If PRQ is still high the access is
  cancelled and ACD is undefined. A new T1 may follow at once: "slave must
  support this" (Figure 17).
- **T3** moves two bytes. **Tw** stretches it. A single byte uses ACD7:0, and
  ACD15:8 is then undefined.
- **Tv** ends the access. On a write the processor may use this cycle as the
  first of the next access (**Tvo**).
- Data is packed: byte *n* of an access is on ACD7:0 if *n* is even (J10).
- Shortest access: 3 clocks for a write followed by an overlapped one, 5 for a
  read, counted to the next access.

ICS has one meaning per state [GDS Table 2]:

| State | ICS high | ICS low |
| --- | --- | --- |
| Ti, T1, T2 | nothing waiting | interprocessor message or reconfiguration waiting |
| T3, Tw | transfer now | stretch |
| Tv, Tvo | **bus error** | no error |

It means nothing in the cycle after a cancelled T2, or while CLR/ is asserted.
To signal a second message, ICS goes high for at least one cycle and then low for
at least one, both in cycles where it has the first meaning.

**ICS is a wired line.** Each BIU drives ICSOUT/ into an open-collector inverter,
and the BIUs of a module share the result [DS p.15]. So any BIU can pull it low
and none can hold it high. Three rules follow:

1. Any BIU can stretch. The BIU that serves an access must do so until its data
   is ready; during the waiting period of a recovery all do [8-3, P494].
2. Success must be signalled by pulling ICS low in Tv or Tvo. In an access over
   two buses the good half would hide an error in the other. That is why the
   halves first exchange errors on MMAL/ and MMAH/ (section 2.3).
3. **If no BIU accepts an address, ICS stays high.** The processor transfers at
   full speed and then sees a bus error. P494 describes just this as the "ACD bus
   time-out": a request not acknowledged on ICS within two clocks is a bus error.
   ICA mentions processor bus timeouts for nonexistent resources, without
   details [4-9]. The BIU therefore needs no logic for this case (J20).

An access of 32 bytes, or with a reserved modifier, is treated in the same way
(J18). The other modifiers do not matter to a BIU.

### 11.2 Pin timing [DS pp.23, 24]

| Signals | Way and edge | Source |
| --- | --- | --- |
| MERL/, BERL1/, MMAH/, MACD, MBOUT, BCHK, CTL, CHK | in, CLKA rise | DS |
| BERL2/, BERLOUT/, MMAL/ | in, CLKA rise | Not drawn; like the line above (J19) |
| RQ/, CONT/, NREQ/, NREQOUT, RQOUT | in, CLKA fall | DS. The checker samples the last two |
| PRQ, ACD | in, CLKB rise | DS |
| ICS | in, CLKB rise | GDS Table 5: a slave samples everything there (J19) |
| NREQOUT, RQOUT | out, after CLKA fall | DS |
| MERLOUT/, BERLOUT/, MMAH/, MBOUT | out, after CLKA rise | DS |
| MMAL/ | out, after CLKA rise | Not drawn; like MMAH/ (J19) |
| ACD, ICSOUT/, CLRPUOUT | out, after CLKB fall | DS |
| CHK, CTL, MACD, BCHK | out, after CLKB rise | DS |

GDS Table 5 lets a slave drive ICS from CLKB *rise*. DS is the BIU's own data
sheet and is followed.

The address is complete when T2 is sampled at CLKB rise. ICSOUT/ changes at the
next CLKB fall, and the processor samples ICS at the CLKA rise after that. So a
BIU has half a clock to decide whether an address is its own.

## 12. Verification notes

What the checker compares: Appendix A against B and C; INIT parameters in both
directions; Tables 7-1, 7-2, B-2, B-3, C-2 and C-3; every message's CTL sequence
against Figure F-1; interleave masks; the five switching diagrams and P535's; pad
lists; the arbitration example; error areas against P535 Figure 5; processor bus
states, PRQ and ICS against the six timing drawings of GDS; the split of section
2.3 for every offset and length; and the signals of section 11.2 against the pads.

What it cannot show: a fact printed once and copied wrongly. In a test with 260
random single-cell errors, 249 were caught. The 11 misses were such facts, mostly
field names and bounds. Those figures were read from page images. In the tables
of the processor bus and of P535 Figure 7, 324 of 344 single errors were caught;
the 20 misses are names and wordings, compared with the page images by eye.

Before RTL sign-off, this member needs an oracle that is not written from these
same pages. None has been found.

## 13. Assumption and discrepancy ledger

"Adopted" is what RTL and models should use until better evidence appears. RTL
that depends on an entry carries an `ASSUMPTION:` comment with its number.

| ID | Issue | Adopted |
| --- | --- | --- |
| J1 | Null to back-up up: Figure F-2 requires `4WAY or not RED`; Figures 6-2 and F-4 require RED | RED. With F-2 as printed, the two buses of a pair disagree about each other after an attach. With RED they agree in every state |
| J2 | AN and AB mean "attach *from* that bus" in F-2 and F-4, but "attach *that* bus" in 6-1, 6-2 and F-3 | The second. The figures agree once translated |
| J3 | P535 Figure 7 shows the four-way machine a second time and agrees with F-2 except on four arrows: 0000 to 1100 for AN, 0011 to 0000 labelled DN, and DB on both exits of 0101. Figure 6-2 prints "BB" for AB and "INIT" for I, and lets DN lead from 1000 to both 0000 and 0011. 6-2 and F-4 omit exits from 1010 or 0101 that F-2 has | F-2 |
| J4 | Table 7-1 lists Toggle as a BIU and MCU command; B-2 says n/a for the BIU, and B-1 to B-29 have no such command | MCU only |
| J5 | State bit 7: the figure sets it to 1 at INIT, with 1 = memory and interconnect accesses disabled. The text says it is "reset" on a permanent module error, and p.8-7 calls it "Enable Local", cleared then | 1 = disabled. INIT gives 1, and a permanent module error sets it. How software first clears it is not explained; my-BIU access is assumed to work |
| J6 | Activity bit 1: figure marks it hardware-only; the text says writing 0 clears it | Writable to 0 |
| J7 | RMW queueing is only in P307. Queue depth and lock size are not given anywhere | Section 3.3. A read joins the queue when it appears on the bus, not only when it is refused, and a read that finds others waiting sends RMW Enqueue instead of the read. Otherwise the first version of the RTL could hang: two processors, each with a locked access over the same two buses, took one lock each. One lock per MCU ("the MCU is already locked", P307) |
| J8 | ICA describes Force Bad ECC but gives no encoding | P307's `1010LLLL`. It collides with no ICA code |
| J9 | Interconnect write is `0101000B` in ICA F-5 and `0110000L` in P307 | ICA |
| J10 | How a BIU matches interleave bits with its bus ID is not stated. Nor is the byte position of odd-length or odd-address data | Section 2.2 for selection. Data is packed: byte *n* of an access travels in data cycle *n*/2, on MACD7:0 if *n* is even, whatever its address. Table F-2 gives a reply of "1 or 2 bytes" one data cycle and no address condition, which only packing allows. So 16 bytes always take 8 cycles |
| J11 | ICS is an output in Table 5-5 and an input in DS | Input: ICSOUT/ is the output |
| J12 | MACD and arbitration FRC errors: Table 5-5 says "bus"; Table 7-1 says Module for MACD and Bus Arbitration for RQOUT and MBOUT; p.10-2 also says module | Table 7-1 |
| J13 | P880's state text does not mention ID bit 0 in its last state, though it says the scan runs to bit 0 | Bit 0 is examined; otherwise IDs differing only there would tie |
| J14 | The report's parity is "over the message", with the start bits listed as its first field; p.5-15 speaks of 16 bits; P494 calls it both odd and even | Even over all 17 bits. Leaving out the start bits would invert it |
| J15 | Text on B-11 calls Spouse ID register 04; it is 05 (B-10, A-2). Chapters 7 and 8 say Enable Primary and Backup for EN and EB | Appendix B names and numbers |
| J16 | p.9-3 gives bus 2 the reads when its *back-up* range is enabled. In normal four-way state that range is off, so only bus 0 answers | As printed |
| J17 | In the arbitration sort, P307 says in one sentence that units with a **0** bit drop out. P880 says several times, and shows in its example, that zeros win | P880 |
| J18 | The processor bus can code 16 and 32 bytes. GDS marks both "not implemented", and a memory bus message holds at most 16 | 16 is served. 32 is not accepted, which gives a bus error (J20) |
| J19 | DS does not draw the sampling edge of ICS, MMAL/, BERL2/ and, as a checker input, BERLOUT/ | ICS at CLKB rise, from GDS Table 5. DS p.14 says MMAL/ works like MMAH/. BERL2/ is the copy of BERL1/, and BERLOUT/ is taken with the same group |
| J20 | What happens to an address that no BIU accepts | Nobody pulls ICS low, so the processor sees a bus error. P494 states it, and the ICS levels of GDS and the wired line of DS produce it. Data of such a read is undefined |
| J21 | Which byte counts the halves of an odd access over two buses have at the shared transfer. DS gives the lanes only | Section 2.3, checked for all offsets and lengths: no other split fits both the lanes and J10 |
| J22 | When a married pair swaps roles. ICA: "after each bus request (reply for memory modules) issued by this module" [4-15; 6-5 is shorter]. P534 and P494: "after each memory request, or response, or bus blurb" | After every message the BIU sends, notifications included. Notifications need a bus grant as well, so ICA's "bus request" can be read the same way |
| J23 | ICS with error meaning: GDS, the 43203 data sheet and the component guide say high = error; P308 says low = error. The leading Tv of GDS Figures 13, 15 and 16 is labelled IPC, though Table 2 says error | High = error. P308 is two years older, and only this level makes an unanswered access an error, as P494 requires. Table 2 for the labels; the drawings show no value there |
| J24 | Whether a second error counts as permanent if its report starts in the window but ends after it. ICA says only that errors "occur twice" within the window | It does not count. P535 decides when the report is done, with a tie counting as permanent; P494 counts errors that "enter the delay phase" before the timeout. The 43205 RTL does this (its ledger, K57) |
| J25 | Which BIU answers the processor for its processor ID (P-local 00). p.9-3 gives a rule for the IPC register only. With neither range enabled, as after INIT without redundancy [B-11], that rule names no BIU at all | The same rule: bus 0 for its normal range, bus 2 for its back-up range. With neither enabled nobody answers, so software must first set the bus state through my-BIU. Nothing found supports or contradicts this |
| J26 | What a BIU does with an "other" access that is not one byte or an aligned double byte, has a reserved modifier, or names another P-local register. Whether the reserved address bits are decoded | No answer, hence a bus error (J20). Reserved address bits are ignored |
| J27 | In two-way 128-byte mode, with one bus down, an access across a 128-byte boundary falls on one bus at two distant bus addresses. One request cannot carry it | Nobody answers. ICA excludes nonstop operation in this mode and leaves it to software to keep each access within one array [6-13, 6-14] |
| J28 | An access over the end of the enabled ranges, or beyond FFFFFF, where only one half has an owner | Its owner serves that half. The missing half never answers, and stage 5 must turn this into a bus error. No byte beyond FFFFFF has an owner |
| J29 | In which clock of INIT the parameters are taken | The pins are taken in every clock, so the last one counts |
| J30 | A register write in the same clock as a hardware change of the same field | The hardware change wins, and a new event wins over clearing. As in the 43205 (K16) |
| J31 | How software is kept from changing the bus state in operation. The MCU has an enable bit for this, Diagnostic bit 12; the BIU's Diagnostic register has none, and its State register is listed as writable [B-11, 6-14] | Not kept from it. A write to State changes the bus state; ICA leaves the discipline to software |
| J32 | Interleave mask 100 is reserved [B-22] | Treated as 000 |
| J33 | What an N-local access does while State bit 7 disables requests, and how the IPC register is read then | The access does nothing, sets the bad access flag and is acknowledged [9-2]. The IPC register is then read and written inside the module, without a bus. The bad access flag is also set when an N-local request times out, and in a BIU whose bus goes out of use [9-2] |
| J34 | The IPC register is accessed over buses 0 and 2 together [9-3], but MMAL/ and MMAH/ are only described for memory | Bus 0 uses MMAL/ and bus 2 MMAH/. The two copies of a message bit are cleared together, when both halves are done, so a retry between them loses no message |
| J35 | Which BIU signals a new message on ICS between accesses | The one that answers for the IPC register (J16). A global message goes to every processor, the sender included |
| J36 | What the processor sees if an error report cuts an access off while Disable Retry is set | The access ends without a bus error. Data may be wrong: "possibly returns corrupted data" [10-5] |
| J37 | What a timeout does to the RMW queues. P307 does not mention timeouts | It counts as the end of that read or write, so all queues stay alike and the next BIU gets its turn |
| J38 | A register request to this BIU that times out before the reply starts; a read of the IPC register just behind a message | The request is dropped. The read waits until the message is in the register |
| J39 | A BIU reports, but its own receiver hears nothing because the line is stuck | At the last bit of the message it counts as an unreadable one, so the error cycle still ends and the line error follows in the next one |
| J40 | A first message on BERL that no second one follows, for example noise that looks like a start bit | After 127 idle clocks the BIU sends the second message itself, as No Error from its own node. A normal cycle never waits that long |
| J41 | The switching diagrams ask for "4WAY", but the BIU has no such bit, only the interleave mask | Four-way if mask bits 1 and 0 are both set: then both address bits choose a bus [Table B-5] |
| J42 | How long CLRPUOUT stays active. DS shows the edge only | One clock. Software writes Clear PU while the processor of the module is idle |
| J43 | What the BIU on bus 0 or 2 does with an IPC register access after its bus has been given up | Nothing; its partner carries out the whole access. If the bus is attached again later, its copy may still hold an old message, so the processor can see one message twice |
| J44 | Table 5-5 marks BERLOUT/ as input and output, but no function of the input is described and Table 7-1 has no report for it | Output only. Master and checker both drive it, or the checker could not report |
