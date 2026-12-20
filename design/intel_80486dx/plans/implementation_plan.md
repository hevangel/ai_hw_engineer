# Implementation plan

1. Establish the overlapped five-stage integer pipeline, autonomous 32-byte
   fetch queue, reset and redirect path, forwarding, and address-generation
   interlock and four posted writes. Verify the first integer subset at documented
   stage boundaries.
2. Add shared instruction/data cache arbitration, the original write-through
   cache, and CR0 cache-mode controls. Verify reset with fills disabled,
   shared code and data hits, bus beat ordering, snoop cancellation and
   write-through. Cache-dependent read bypass, I/O and lock drains follow
   once the write buffer exposes hit history and the core issues those cycles.
3. Extend x86 decode and execution, add precise interrupts and exceptions,
   segmentation and paging, and integrate x87 arithmetic through an on-chip
   operand and exception path.
4. Qualify native bus timing and run the reference model's BIOS, DOS, Linux
   and Windows workloads on this implementation.

## Hardware task switching

Linux 1.2.13 reaches a far indirect JMP through its scheduler's TSS
pointer. Decode the memory far pointer and distinguish a GDT TSS
descriptor from a code-segment descriptor before beginning the transfer.
Verify present, available and minimum-limit checks in the outgoing
task. Save the outgoing task's next EIP and register state, clear its
busy bit for JMP, and load the incoming TSS with the new busy bit set
and CR0.TS set. Reload CR3 and validate the incoming LDTR and segment
descriptors under the incoming address space. Use the incoming task
context for faults after the task-switch commit point.

Test both directions of an indirect task JMP and require exact saved EIP,
TR and descriptor busy bits, the new CR3, and the first instruction
executed in each task. Check outgoing and incoming fault contexts
against the different checks in Intel's task-switch table before running
the Linux scheduler again.
[Intel i486 Programmer's Reference Manual §7.5 and Tables 7-1 and 7-2](https://bitsavers.trailing-edge.com/components/intel/80486/)
