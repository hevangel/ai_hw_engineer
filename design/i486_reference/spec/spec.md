# 486 transaction reference specification

The reference models published behavior of Intel's original 32-bit i486 with an integrated floating-point unit and an 8 KiB on-chip cache. The [November 1989 Intel data sheet](https://bitsavers.trailing-edge.com/components/intel/80486/240440-002_i486_Microprocessor_Nov89.pdf) (240440-002), §§5.1–5.3, pp. 73–74, defines a unified, physically addressed, four-way cache with 128 sets, 16-byte lines and one valid bit per line. In normal write-through operation, a store updates the cache on a hit and never allocates on a miss. The cache controller forwards write-through transactions to the external bus interface.

The [486 architecture comparison](486_variant_comparison.md) covers the
original AMD Am486DX and the early Intel i486SX.

## Cache array interface

One physical byte address drives combinational lookup and identifies the target of any clocked operation. Bits [31:11] are the tag, [10:4] select the set and [3:2] select the 32-bit word. The word contains bytes in little-endian order. The `addr` port carries bits [31:2]. The caller aligns store data and byte enables to word lanes and splits accesses that cross a word boundary.

- A hit returns the cached word. A miss returns zero and deasserts the hit signal.
- A synchronous active-low reset or a flush clears all valid bits at the rising edge. Tag and data contents are irrelevant for invalid lines.
- Invalidate clears the matching line, regardless of which byte within the line is addressed. An absent line causes no change.
- Fill installs the entire 16-byte line atomically. The caller supplies the victim way on a miss. A fill for a resident address refreshes its existing way, preserving the uniqueness of valid tags in each set.
- A store updates the enabled byte lanes of the selected word only on a hit. An all-zero mask leaves the line intact.
- Reset and flush take priority, followed by invalidate, fill and store. Reads reflect current array contents and observe writes after the clock edge.

## Assumption ledger

The word interface, atomic fill, external victim selection, combinational lookup and operation priority are implementation choices for the standalone array. They model the stable cache state between transactions and require validation when the array is connected to the core and native bus. The cache controller applies Intel’s line-fill and replacement policy above this interface.

## Cache controller

Intel 240440-002 §§5.2–5.6, §6.3, §§7.2.3–7.2.4 and §7.2.8 specify cache policy and bus interaction.

- With CD clear, a normal memory read miss can begin a four-word fill if PCD is clear and the bus reports KEN asserted at the first transfer. Request the critical word first and XOR its word index with 0, 1, 2 and 3 for the Table 7.7 transfer order. Sample KEN again at the final word before installing the line.
- Read hits use the stored word even with cache fills disabled. Locked reads and non-memory cycles use the bus. A write miss uses the bus without allocation. A write hit updates enabled bytes and also uses the bus unless NW suppresses write-through.
- Select the lowest invalid way. If all ways are valid, use the three-bit tree in Figure 5.2. Update the tree on hits and completed allocations. Reset and flush clear all tree bits.
- When NW allows snooping, invalidate any matching line. A same-line snoop while the first word is read, or later, prevents installation. With BS8# or BS16# that word takes several bus cycles (§7.2.8.2). The initiating requester still receives the first word. The bus side supplies coherent data when invalidation precedes the first transfer.

### Transaction interface assumptions

The controller accepts aligned word requests with byte enables over a ready/valid interface and returns one response per request. The bus adapter completes one 32-bit word at a time and reports the appropriately sampled KEN as `mem_cacheable`. When it reports a cacheable first transfer, it must return all 32 data bits regardless of the requested byte enables. Subsequent fill transfers request all four bytes. A flush can cancel installation while an accepted transfer drains. Reset cancels outstanding controller work and requires the bus adapter to reset as well.

The controller serializes architectural accesses and commits write-through stores after external completion. The pin wrapper translates these transfers into 8-, 16- or 32-bit native bus cycles. Hardware write buffering remains open. The execution core must enforce legal CR0 encodings and supply effective paging cache controls.

## Execution and numeric units

The transaction top uses the shared 386 execution RTL with the i486 profile selected. Intel 240440-002 Table 6.2 defines reset EIP and CR0. The EDX stepping byte is configurable because it varies by physical chip. MOV to CR0 rejects NW with CD clear and PG with PE clear as specified in Tables 2.2 and 2.3.

The i486 profile adds BSWAP, XADD, CMPXCHG, INVD and WBINVD. Encodings follow Intel 240440-002 §10.1 and its November 1989 CMPXCHG revision. The [Intel programmer's reference](https://bitsavers.trailing-edge.com/components/intel/80486/i486_Processor_Programmers_Reference_Manual_1990.pdf), §12.2.2 and the individual instruction entries, defines the operations. INVD emits Flush, while WBINVD emits Write Back followed by Flush, using the Table 7.8 byte lanes. The transaction top invalidates its array when it acknowledges the Flush cycle.

The Intel transaction and native tops expose `A_STEP` for the early
CMPXCHG encoding. That profile accepts `0F A6/A7` and raises #UD on
`0F B0/B1`. The default Intel profile, early SX profile, and AMD Bx
profile use `0F B0/B1` and raise #UD on `0F A6/A7`. The option covers the
opcode change and uses the existing Intel reset model.
[Intel 240440-002 §14](https://www.bitsavers.org/components/intel/80486/240440-002_i486_Microprocessor_Nov89.pdf#page=171)
 · [Borland A-stepping opcode note](https://bitsavers.org/pdf/borland/turbo_assembler/Turbo_Assembler_4.1_for_OS2_Quick_Reference_1993.pdf#page=88)

The shared x87 engine takes operands over an internal link, with no external coprocessor I/O transactions. FERR# indicates the x87 error summary. CR0.NE selects exception 16 at the next waiting floating-point instruction. In compatibility mode an unmasked error stalls waiting operations unless IGNNE# is asserted, and no-wait control operations can still execute. These controls follow Intel 240440-002 §2.1.2 and the numeric error pin descriptions.

### Integration assumptions and limits

- The 386 connection supplies byte-addressed operations and holds them until acknowledged. The i486 top splits accesses at word boundaries, applies byte lanes, reassembles reads and forwards external cycle attributes.
- BSWAP with a 16-bit operand size has an undefined result. This model performs the 32-bit operation in that case.
- The x87 implementation reuses the 387 sequencer and arithmetic. Reset without BIST, complete instruction and exception equivalence, and native numeric error timing require separate checks.
- The pin-level profile below covers dynamic bus sizing. The software smoke tests qualify the exercised CPU and bus paths.

## Paging, write protection and alignment

The i486 profile has a 32-entry, four-way TLB for 4 KiB pages. A refill
prefers an invalid way, then uses the tree pseudo-LRU policy from Intel
240440-002 §§4.5.5 and 5.8. Permission or dirty-bit misses refill the
matching way. INVLPG invalidates the matching linear page without
reading the operand, and its memory form requires CPL 0 in protected
mode. MOV to CR3 invalidates all entries.

CR0.WP makes supervisor writes respect both levels of the page table.
User access requires the U/S bit at both levels, and protected writes
require R/W at both levels. The effective cache controls come from CR3
for directory accesses and unpaged or bypass cycles, the PDE for table
accesses and the PTE for translated data and instruction accesses.
PCD/PWT travel separately for each half of a page-split request.
CR0.CD forces PCD high. These paths follow Intel 240440-002
§§4.5.3–4.5.5 and 5.6. The combined user-permission and INVLPG privilege
rules follow Table 6-4 and §26 of the [1992 Intel486 Programmer’s Reference Manual](https://bitsavers.trailing-edge.com/components/intel/80486/1992_Intel_486_Programmers_Reference_Manual.pdf).

When CPL is 3 and CR0.AM and EFLAGS.AC are both set, an unaligned
scalar word or dword raises #AC with error code zero. Segment faults
and faults translating either page take precedence. The check uses the
original linear address before the data transfer. The i486 profile
carries AC through the 32-bit flags and exception paths. See Intel's
programmer's reference §9.9.16 and Table 9-6.

The i486 page walker rereads a PDE or PTE under LOCK before updating
its accessed or dirty bits. It checks the new value for presence and
permissions, uses the new address fields, and merges the update into
the reread entry. LOCK stays asserted through the acknowledged write.
See Intel 240440-002 §4.5.5. Accessed and Busy bits of descriptors are updated
the same way (§7.2.6; assumption A25 of the shared core). The model retains conservative TLB
invalidation on MOV to CR0. Alignment checks cover scalar accesses and x87 operands:
8 and 10 byte formats need an 8-byte boundary, and save areas that of their words.
Other composite operands, diagnostic cache/TLB registers and native page-table
update bus timing need separate work.

## Native bus profile

The pin wrapper implements the T1 address strobe, T2 wait and data phase,
RDY#/BRDY# completion, KEN# sampling on the clock before completion,
BLAST# end-of-transfer indication and the Table 7.7 cache burst order.
During a continuing line fill, RDY# starts the next word with a new ADS#.
BRDY# continues the burst without another ADS#. RDY# takes precedence
when both are asserted. BS8# and BS16# are sampled one clock before
completion. They can vary between subcycles, with BS8# taking priority.
Byte enables identify the lanes still pending in the current aligned
word, and each transfer uses its original physical data lanes. KEN#
expands the first cacheable operand to a full word, and the bus adapter
finishes that word before proceeding to the next burst address.
BOFF# takes priority over either ready input. It releases the bus
without HLDA and restarts the interrupted subcycle with a new ADS#.
Data from earlier subcycles stays latched. BREQ reports a pending request
during both HOLD and BOFF#.
HOLD grants ownership between transfers when LOCK# is inactive.
AHOLD releases only the address bus. Data can complete on an existing
cycle, and a new ADS# waits for the address bus. EADS# samples the
address on that bus to invalidate a matching cache line. The wrapper
also accepts explicitly addressed snoops for transaction-based systems.

Interrupt acknowledge uses two locked cycles with four recovery clocks
between them. The first cycle drives byte address 4 and discards data.
The second drives byte address 0 and returns the vector in D7–D0. Both
cycles assert BE0# and accept RDY# or BRDY#.

The [Intel i486 data sheet](https://bitsavers.trailing-edge.com/components/intel/80486/240440-002_i486_Microprocessor_Nov89.pdf)
§§6.2 and 7.2 define these cycles. The wrapper uses a
physical 32-bit pin bus. A20M# masks physical address bit 20 in real mode before
cache lookup or an external memory cycle, as defined in Intel 240440-002
§6.2.15. I/O and special cycles retain their addresses.
DP0–DP3 provide even parity per physical byte lane and are driven with
write data. PCHK# goes low in the clock after an accepted read beat
with bad parity on a transferred lane. It stays inactive for aborted
beats, writes and interrupt acknowledges. Parity status does not
change the data or raise a CPU exception. See Intel 240440-002 §6.2.4.

PLOCK# reports a pending continuation during a cache line fill or a
word split by BS8# or BS16#. It is valid on the data-completion edge,
with polarity opposite BLAST# for those transfers. Pseudo-locking for
processor-issued multiword x87 and descriptor operands, BIST, and
physical timing still need implementation or qualification.
