# Cache array test plan

Check reset and flush, all 128 sets and four ways, every word offset, conflicting tags, replacement isolation, refresh of resident lines, partial and empty store masks, store miss, and line invalidation including an address within the line. Check command priority with coincident inputs. Expected values come from the written line, with independent byte-by-byte construction of store results.

Full CPU qualification requires historical software and an independent execution and bus oracle. Cache array tests do not exercise those paths.

The controller test checks critical-word order, KEN sampling, invalid-first
and pseudo-LRU allocation, write-through and write-around, CD/NW and PCD,
locked and non-memory bypasses, stalled transfers, and snoops during fills.

The processor test uses an assembled ROM loaded at reset. Check every
post-instruction EIP, reset signature, 486 integer instructions, misaligned
memory transfers, cache special cycles and x87 arithmetic. Assert the x87
result in memory and inspect the external bus for leaked coprocessor cycles.

Run the reset program through both the word interface and pin sequencer.
Check an unmasked x87 exception, FERR#, and WAIT resuming with IGNNE#.
On the native sequencer, test wait states, simultaneous RDY#/BRDY#, fresh
ADS# on non-burst beats, continued BRDY# transfers, and HOLD versus LOCK#.

The protected-mode paging ROM checks the exact saved EIP and error
code on supervisor write-protect, user permission, nonpresent page,
alignment and privileged INVLPG faults. Monitor page walks to verify
four-way replacement and page-local invalidation. Check PCD/PWT
on both halves of a page-split access and run from CPL 0 into CPL 3
through the programmed GDT, IDT and TSS.

The narrow-bus tests vary BS8# and BS16# between data edges, check
physical byte lanes, and exercise 8- and 16-bit cache fills. The paging
ROM simulates a second bus master changing both a PDE and a PTE before
the locked rereads. Check preserved software bits, the new page frame,
and continued LOCK across each read/write pair.

The hardware IRQ ROM verifies the second INTA vector, the interrupted
program's exact return address, CS and flags on the stack, and the IRET
return. It then modifies a cached word with an externally addressed
AHOLD/EADS# invalidation and checks the new value after the reload.

The optional Bochs legacy BIOS ROM uses the unmodified image from the
pinned Bochs revision. Check the high reset vector, the exact instruction
offsets of 45 DMA, CMOS, PIT, port-probe, RTC and PIC transactions, the
cleared BIOS data area, timer and video vector installation, and the
BIOS tick count for a fixed RTC time. Check the keyboard controller
command order, response consumption and buffer polling.

With the pinned VGA option ROM, check entry at `C000:0003`, the exact
INT 10h vector `C000:0147`, and mode 3 with 80 columns in the BIOS data
area. Check the system BIOS banner in the character bytes at `B8000`
after returning to `F000:E232`. The fixture supplies indexed VGA
registers and text memory for POST.

For the FreeDOS disk run, check the primary master ATA reset and IDENTIFY
flow, the BIOS disk count, and entry to INT 19h. Check the MBR signature
at `0000:7C00` and drive `80h` in DL at the boot handoff. Follow the boot
through the FreeDOS kernel and FreeCOM. Check the startup batch file's
output in VGA text memory and IRQ0 delivery through the BIOS timer
handler. The fixture supplies a simulated PIT and a read-only ATA disk
with CHS and LBA28 PIO16 reads.

The optional Windows 3.1 standard-mode run uses the PCjs demo disk
on its original ATA geometry. Check BIOS POST and the disk handoff
before PC DOS loads HIMEM and launches `WIN /S`. Identify the archived
Program Manager's window procedure in protected mode, verify creation
and paint messages, and observe VGA graphics writes. Run the same
disk on the i486DX transaction interface and i386DX pins.

The native pin tests check PLOCK# against BLAST# on accepted cache-fill
and narrow-bus beats.

Parity tests check even write parity, ignore a mismatch on inactive
narrow-bus lanes and on an aborted read, and observe a one-clock PCHK#
pulse after an accepted bad byte.

## Protection cases

`scripts/run_privilege.sh` runs one set of protection cases on the 80286, the
shared 386 core in both profiles, the 80486DX pipeline and the Pentium. See
[tb/privilege](../tb/privilege/README.md).

## Bus arbitration

`scripts/run_arbitration.sh` runs each CPU against a second bus master and checks
locked operations, coherency and the update of Accessed, Dirty and Busy bits. See the
[arbitration cases](../tb/arbitration/README.md).
