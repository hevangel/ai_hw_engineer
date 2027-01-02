# AMD Athlon Model 1 ("Argon")

The first Athlon. AMD announced it and began shipping it to selected manufacturers in June 1999 at 500, 550 and
600 MHz ([*Microprocessor Report*, 12 July 1999](https://www.cecs.uci.edu/~papers/mpr/MPR/19990712/130901.pdf));
the [sandpile.org page of that year](https://datasheets.chipdb.org/AMD/Amd-NexGen/Athlon/sandpile.org/k7.htm) gives
23 June, and 9 August for 650 MHz. It has 22 million transistors on 184 mm² in 0.25 micron
([*Microprocessor Report*, 26 October 1998](https://www.cecs.uci.edu/~papers/mpr/MPR/19981026/121401.pdf)).

It matters because it gave AMD the lead: the July article expected it to be the fastest x86 processor available if
AMD's own results held. Its x87 unit, unlike the K6's, is pipelined and can start an addition and a multiplication
every clock. It was also the first PC processor to leave the shared bus for a point-to-point one (October article).

**State: steps 1 to 7 and 8a of 12. Fetch, decoders, integer core, microcode of all integer instructions, protected mode with levels, gates, tasks and V86 mode, SYSCALL and SYSENTER, interrupts, debugging, system management mode, CPUID, the model-specific registers with counters and machine check, LOCK, load/store unit, both 64-KB L1 caches, both TLB levels, the page walker, memory
types with MTRRs and PAT, write buffers, the L2 cache and the bus unit exist and are verified together: random programs run out of order, with
paging, faults, probes, uncached accesses and code that changes itself, and reach memory through the pins of the system bus, next to a model of a second
processor. Two video BIOSes run on it like on the reference emulator. The floating-point unit exists and agrees bit by bit with the processor of the
computer that runs the tests, but on its own: it is not connected to the core yet. MMX, 3DNow!, branch prediction, the local APIC and clock control are missing.**

- [Specification](spec/spec.md): sources, structure, instructions, bus, assumptions, what is unknown
- [Implementation plan](plans/implementation_plan.md)
- [Verification report](report/final_report.md); [debugging tools](tb/debug/README.md)
- [Test plan](plans/testplan.md) and [formal plan](plans/formal_plan.md)
- [Family overview](../README.md); issue [#429](https://github.com/hevangel/ai_hw_engineer/issues/429)
