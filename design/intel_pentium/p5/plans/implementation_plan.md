# Original Pentium build order

1. Establish the 64-bit code read and 32-byte line fill first. Both a
   cache-disabled boot fetch and later two-pipeline supply need it. Check
   Intel's timing diagrams and all burst rotations before adding tags.
2. Add reset state, physical fetch at FFFFFFF0h, redirect cancellation and
   the 8 KiB two-way code cache. Trace exact byte addresses across boundaries.
3. Implement instruction alignment, D1 pairing and D2 address generation.
   Start with U-only retirement, then legal U/V pairs, dependencies, flag
   forwarding, branch prediction and precise second-instruction faults.
4. Integrate segmentation, paging/TLBs, split write-back data cache, write
   buffers, snoops and the remaining bus protocol. Add pipelined x87 and
   P5 system instructions with a D1 errata ledger. Keep later MMX separate.
5. Compare retired state, exact next EIP and next instruction with an
   independent emulator and run historical software in a separate harness.
   Require that regression in run_all before claiming CPU verification.

### First scalar checkpoint

Separate the D1 byte collector from scalar writeback. Use a completed
packet as the stall boundary for port I/O. Redirect physical fetch on
taken branches and compare BIOS retirement against Unicorn before
introducing a second decode slot or overlapping writes.

### Data access checkpoint

Decode 16-bit addressing, then connect segment state, stack and string
operations to a stalled data interface. Check each accepted transaction
against emulator memory hooks before integrating a data cache.
