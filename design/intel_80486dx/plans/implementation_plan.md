# Implementation plan

1. Establish the overlapped five-stage integer pipeline, autonomous 32-byte
   fetch queue, reset and redirect path, forwarding, and address-generation
   interlock and four posted writes. Verify the first integer subset at documented
   stage boundaries.
2. Add shared instruction/data cache arbitration, the original write-through
   cache and the documented cache-dependent read bypass, I/O and lock drains.
3. Extend x86 decode and execution, add precise interrupts and exceptions,
   segmentation and paging, and integrate x87 arithmetic through an on-chip
   operand and exception path.
4. Qualify native bus timing and run the reference model's BIOS, DOS, Linux
   and Windows workloads on this implementation.
