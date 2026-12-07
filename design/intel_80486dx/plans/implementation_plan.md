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
