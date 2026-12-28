# AMD Athlon Model 1 ("Argon")

The first Athlon. AMD announced it and began shipping it to selected manufacturers in June 1999 at 500, 550 and
600 MHz ([*Microprocessor Report*, 12 July 1999](https://www.cecs.uci.edu/~papers/mpr/MPR/19990712/130901.pdf));
the [sandpile.org page of that year](https://datasheets.chipdb.org/AMD/Amd-NexGen/Athlon/sandpile.org/k7.htm) gives
23 June, and 9 August for 650 MHz. It has 22 million transistors on 184 mm² in 0.25 micron
([*Microprocessor Report*, 26 October 1998](https://www.cecs.uci.edu/~papers/mpr/MPR/19981026/121401.pdf)).

It matters because it gave AMD the lead: the July article expected it to be the fastest x86 processor available if
AMD's own results held. Its x87 unit, unlike the K6's, is pipelined and can start an addition and a multiplication
every clock. It was also the first PC processor to leave the shared bus for a point-to-point one (October article).

**State: step 3 of 12. The decoders and the integer core behind them exist and are verified: from the bytes of a fetch window to
retired instructions, out of order, with recovery from wrong branches and faults. Programs run on a bench with a simple memory.
Caches, microcode, floating point and the bus are missing.**

- [Specification](spec/spec.md): sources, structure, instructions, bus, assumptions, what is unknown
- [Implementation plan](plans/implementation_plan.md)
- [Verification report](report/final_report.md); [debugging tools](tb/debug/README.md)
- [Test plan](plans/testplan.md) and [formal plan](plans/formal_plan.md)
- [Family overview](../README.md); issue [#429](https://github.com/hevangel/ai_hw_engineer/issues/429)
