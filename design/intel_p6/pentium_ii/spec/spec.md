# Pentium II member specification

Target [#423](https://github.com/hevangel/ai_hw_engineer/issues/423)
is the 1997 desktop SL264. Keep later model 5 and mobile parts separate.

## Manufacturer evidence

- Intel [243335-001](https://datasheets.chipdb.org/Intel/x86/Pentium%20II/24333501.PDF),
  April 1997, cover and section 1. The Slot 1 S.E.C. cartridge has a
  dedicated half-core-speed cache bus. Separate instruction and data L1
  caches hold 16 KiB each. The unified L2 holds 512 KiB. Section 2,
  table 4 and appendix A describe the GTL+ system bus, A[35:3]# and
  D[63:0]#. The nominal core voltage is 2.80 V.
- Intel [243337-011](https://datasheets.chipdb.org/Intel/x86/Pentium%20II/SpecUpdate/24333711.pdf),
  Basic Pentium II Processor Identification Information, SL264 row.
  C0, family 6 model 3 stepping 3 (0633h), T6/B0 tag RAM, non-ECC
  cache and 233/66 MHz core/bus. The 512 column is labelled L1 in
  this revision. We follow the datasheet and AP-485 for cache levels.
- Intel [AP-485](https://kib.kiev.ua/x86docs/Intel/AppNote485/241618-012.pdf)
  section 3.7 and table 9 give the model 3 cache and TLB example.
  Both L1 caches and L2 use four ways and 32-byte lines.
- Intel [243007-002](https://kib.kiev.ua/x86docs/Intel/MMX/243007-002.pdf),
  MMX Programmer's Reference Manual, chapter 5 and appendix D, specifies
  the integer operations and opcodes used below.

## Model boundary and assumptions

Plan a processor cartridge with reset, interrupts, APIC, split requests,
snoop responses and 64-bit data beats. Model the 3.5 core clocks per
bus clock and alternate core clocks for L2 with enables. Exact latencies,
clock phase, arbitration and errata require further verification. Electrical
signaling, board logic and thermal behavior are outside the model.

The first unit is combinational. After an unprefixed 0F escape, opcode
is the second byte. Inputs a and b are the old MMX destination and
source, with lane zero in the least significant bits. A memory operand
must already have been fetched. Recognized two-operand packed arithmetic,
multiply, logic, compare, pack, unpack and variable shift operations
produce valid and a 64-bit result. Other codes return valid low and
zero. The caller owns instruction legality, immediate shift group
decoding, MOVD/MOVQ, EMMS, x87 state and retirement. This boundary
does not imply a one-cycle multiplier.

Saturation clamps each lane independently. Pack narrows a before b,
and unpack places a in the even lanes. Variable shifts use the entire
unsigned 64-bit count. Overshifts clear the lane or repeat the sign.
PMADDWD wraps pair sums to 32 bits including the double minimum case.

## MMX execution and retirement interface

Intel 243007-002 sections 4.2–4.3, table 4-2 and chapter 5 define
the next unit. The caller supplies an unprefixed 0F operation in the
MMX subset, ModR/M, an immediate, the low 64 bits of each physical
x87 register, the selected integer register and any fetched data.
EMMS ignores ModR/M. The caller handles prefixes and address formation.
MOVD and low unpack memory forms consume four bytes. Other MMX memory
forms transfer eight. Immediate shifts require register addressing.

Memory size and direction describe the needed access before retirement.
The external sequencer owns access checks and ordering. It asserts
retire only on a surviving instruction with completed reads and
authorized stores. A fault or squash must withhold retire. Only the
write enables authorize changes. On successful completion, TOP becomes
zero and all registers become nonempty except on EMMS, which marks all
empty. A physical x87 write sets bits 79 through 64 to ones. No separate
MMX register file is introduced.

This unit reports #UD for malformed MMX forms or EM, #NM for TS and
#MF for an enabled pending native x87 error, in that assumed order.
These are local candidate faults. The main core still owns exception
delivery, priority against other faults and legacy FERR# handling.

## Integrated execution build

Define PENTIUM_II for the shared P6 sources and include the member
packed ALU. The front end uses the physical x87 map. Memory operations
use the same segment and address-size logic as ordinary loads and stores.
The reorder buffer handles pending x87 errors as for waiting x87
instructions. LOCK, REP and operand-size overrides on these forms
are rejected in this build. This is a conservative prefix assumption.
The default build keeps the Pentium Pro decoder and identity.

A store spanning pages requires both translations before commit.
For a split device read, check the upper page before consuming the
first device bytes. Cacheable reads can execute speculatively. The
memory-order buffer checks both translations before reporting #AC.
Page-table mappings are assumed stable between probe and transfer.
The check prevents a partial write on a static missing second page.
It gives no atomicity guarantee against concurrent remapping or I/O
errors after the first transfer.

## SL264 identity and capacity

For the Pentium II build, select the SL264 signature 0633h at RESET
and CPUID.1. Return the implemented Pro feature subset plus MMX (EDX
bit 23). APIC follows its enable latch. Report SEP for the fast
system calls below. AP-485 table 9 gives leaf 2 EAX=03020101h,
EBX=ECX=0 and EDX=0C040843h. The 08h and 0Ch descriptors correspond
to the 16 KiB instruction and data arrays, respectively. Each has
128 sets of four 32-byte lines. L2 uses 4096 such sets for 512 KiB.
ASSUMPTION: use binary-tree pseudo-LRU for both four-way caches.

## Cartridge clock enables

ASSUMPTION: count the first rising edge out of reset as edge zero.
Advance L2 on even edges. Sample split bus requests, grants, responses,
snoop transactions, direct memory, I/O and outgoing beats on edges 0
and 3 modulo 7. Valid levels may span intervening clocks. A responder
must wait for bus_tick to count a transfer. One holding register covers
an incoming beat between L2 edges because bus edges are at least three
clocks apart. Hold snoop completion until a bus edge. Lock ownership,
interrupts and APIC remain core-clock sidebands. Core-only lockstep
fixtures retain full-rate memory for functional comparisons.

## Fast system calls

Intel AP-485 section 3.5 and table 5 identify SEP in CPUID.1 EDX
bit 11. SL264 (0633h) meets the model and stepping check. Follow
Intel SDM volume 2 entries SYSENTER and SYSEXIT for legacy 32-bit
execution and volume 4 IA32_SYSENTER_CS/ESP/EIP (174h through 176h).
SYSENTER (0F 34) loads the kernel stack and IP, clears IF and VM and
installs flat ring-zero CS and SS at CS & FFFCh and that value +8.
SYSEXIT (0F 35) uses ECX for ESP and EDX for EIP. It installs flat
ring-three selectors at offsets 16 and 24 with RPL 3. Neither reads
descriptors nor saves a return frame. Require PE and nonzero masked
CS for both and CPL zero for exit, otherwise raise #GP(0). LOCK
raises #UD. ASSUMPTION: reset all three MSRs to zero, preserve on
INIT, and keep only the implemented 16/32/32 bits on writes.

## Renamed MMX register operations

Use the physical x87 slot map after FXCH, ignoring TOP for MM numbers.
A register operation publishes its result through the reorder buffer
with bits 79:64 set to FFFFh for MM destinations. MOVD from a GPR
zero-extends its source. MOVD to a GPR writes a full dword. Update
the speculative TOP and tag view in decode order, including across
decoder slots. Commit TOP zero and full tags at retirement, or empty
tags for EMMS. Preserve flags and check pending x87 exceptions before
retirement. A redirect restores the surviving instruction's stack view.

ASSUMPTION: model one micro-op per register form. Bind packed multiply
to port 0, shifts to port 1 and other forms to either port. Use the
ordinary ALU result latency for this functional issue model, including
multiply. Exact latencies and port restrictions need hardware evidence.

## Queued MMX memory operations

ASSUMPTION: use three micro-ops per memory form. The first checks
pending x87 errors at retirement before a side-effecting access can
reach the head. Independent address generation may proceed earlier.
Loads write the renamed x87 temporary FT0. The final MMX micro-op
reads FT0 and, for arithmetic, the old destination. Stores use the
normal store-address and store-data pair with the mapped MM source.
Only the final micro-op commits TOP zero and nonempty tags. The
memory-order buffer owns replay, forwarding and page-split handling.
MOVD and low unpacks read four bytes. MOVD stores four bytes. Other
MMX memory forms use eight. Segment, #PF and #AC checks use that width.
