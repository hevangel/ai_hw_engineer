# Pipeline verification

Run the assembled ROM from the architectural reset vector. Hold an
old-path fetch through a far jump and check that the returned bytes are
discarded. Check a later short jump to an unaligned target and verify
that wrong-path instructions leave no architectural side effects.

Count each retirement in a warm run of twelve NOPs followed by four
dependent register ADDs. Require consecutive clocks throughout the
sequence and verify the forwarded register value. Check that an immediate
write to the base register introduces one address-generation bubble
for the succeeding load. Hold the data response and measure the
32-byte prefetch high-water mark.

Fill the four posted-write entries with a stalled data port and check
FIFO order for six writes. A following load must wait for all older
writes and return the final stored value. Check HLT after all older
writes have completed. In a second boot, check that an unsupported
instruction preserves its PC and suppresses the younger instruction.

Keep the earlier reference simulation, firmware and OS evidence
with the transaction reference. Requalify those workloads when the
pipelined core supports their instructions and interfaces.

## Unified L1 verification

Boot with CD and NW set, read CR0, enable fills and verify sharing an
instruction line with a data load. Count external read and write beats
while a ROM exercises a split store, a split load crossing two lines,
a warm reread, and a store miss followed by a load. Require XOR burst
ordering and reject any write allocation.

Run the cache-only checks for four-way tree replacement, controller
ownership as request selection changes, CD and NW behavior, flush, snoop
invalidation, and in-flight fill cancellation on a matching snoop or
negated final-beat KEN.

## Numeric errors and pointers

`tb/fpu_rom.s` checks the instruction and operand pointers in real, 16-bit
and 32-bit protected and virtual-8086 mode, with segment overrides. It
checks vector 16 from WAIT, a waiting ESC and a store, a store that must
leave memory unchanged, and the priority of device-not-available. With NE
clear it checks `ferr_n`, IGNNE#, and an interrupt taken while the
instruction is held.

## Protection and exceptions

`../i486_reference/scripts/run_privilege.sh pipe` runs the shared
[protection cases](../../i486_reference/tb/privilege/README.md) on the cached
pipeline. The gate and task-switch benches check each fault of the two
sequencers, its error code and the state that it leaves. `tb/interrupt_rom.s`
checks the segment limit in real mode.

## Historical software and system instructions

Run the directed page-walk test for nonidentity mapping, A/D updates,
write protection, absent pages and translation invalidation. Check
software INT uses the vector, pushes the expected three words, clears
IF for the handler, and restores the exact CS:IP and flags with IRET.

Run `../i486_reference/scripts/run_arbitration.sh 486dx` for locked instructions,
page-table and Busy bit updates against a second bus master. The L1, page-walk and
task-switch benches check the lock of each transfer.

Run the archive checkpoint probe for the Linux page-table handoff and
the Bochs first POST call. Run the full board fixtures for Linux
kernel and user-space startup and Windows Program Manager. The boot
probes can pass while the full board fixtures still report incomplete.
