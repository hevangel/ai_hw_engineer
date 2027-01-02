# AMD-K6-2 test plan

All tests of the [K6](../../amd_k6/plans/testplan.md) run again with `GEN` 1 and 2. This table lists what is added or
has another reference.

| Check | Oracle |
| --- | --- |
| 3DNow! units alone: every operation, 111 million operand pairs with the edges of all ranges; accuracy of the reciprocals | `tb/threednow.h`, written from 3DN in integer and rational arithmetic; the limits published in HC |
| Decode type and operations of each opcode | DS2 tables 14 to 17, read from the document (`tb/decode_table.txt`), with C202 |
| Length with a suffix byte, all suffixes, prefixes, LOCK | Rules from 3DN in `amd_k6/tb/test_decode.py` |
| Two multimedia operations per clock, the shared units | OPT table 5, all ten instructions clock by clock; random groups against the interpreter |
| AMD's transform of vertices by a 4x4 matrix, plain and optimized: results and clocks | OPT ch. 5; integers, so that the results are exact. `tb/test_new.py` |
| 3DNow! programs on the whole core, mixed with MMX and x87, with page faults, task switches, SMI# and wrong branches | The host for x87 and MMX. The host's kernel stops at each 3DNow! instruction and `tb/host3d.cpp` carries it out with `tb/threednow.h` |
| Exceptions 6, 7, 13, 16 of 3DNow! instructions, LOCK, FEMMS, the examples of PMULHRW, a store to a suffix byte | Rules from 3DN in `tb/test_new.py` |
| PREFETCH: no exception for limits, pages, null selectors, EM and TS; which line, and that no other follows | Rules from 3DN and DS2 7.8 on the bus, `tb/test_new.py` |
| Data prefetching, on and off, either line, KEN#, code cache; no line comes from the memory of SMM or between a locked read and its write | DS2 7.8 on the bus |
| The K6's rules that count bus cycles, with `GEN` 1 | The bench holds `dpe` at 0 for them, because Model 8/[7:0] cannot switch prefetching off |
| CPUID, names, reset values, EFER, WHCR, UWCCR, PSOR, PFIR, reserved bits, INIT | DS2, ID; `amd_k6/tb/test_pins.py` and `tb/test_new.py` |
| UC and WC ranges, merging, what empties the buffer, byte enables with gaps | DS2 ch. 8 on the bus |
| Any program with random ranges, EFER and WHCR: loads, stores, faults, self-modifying code, snoops | Unicorn, the core tests of the K6 |
| Order of writes for each value of EWBEC and kind of memory | DS2 8.1, with an inquiry during EWBE#; the bus unit alone in `amd_k6/tb/biu.cpp` |
| PFIR: write-back, without, only this page, no page | DS2 7.10 |
| Global pages: CR3, INVLPG, CR4.PGE | ID function 1 and Intel's description of PGE |
| Top: ratio 6.0, identification, both orders of the boundary scan, VCC2H/L# | DS2 tables 18, 32, 47 to 49 in `amd_k6/tb/k6.cpp` |
| Scheduler with two units, TLB with global pages, bus unit, write merge buffer | [Proofs](formal_plan.md) |
| The K6 is unchanged | All of its tests and proofs |
