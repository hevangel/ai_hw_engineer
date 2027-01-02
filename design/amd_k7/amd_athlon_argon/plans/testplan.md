# AMD Athlon Model 1: test plan

**State:** decode path, pipe, lengths, MacroOps, integer latencies and timing, forwarding, caches, TLBs, paging, code that changes
itself, disputes for lines, memory types, write buffers, L2, bus, random integer programs, all integer instructions in real mode with their faults, and protected mode with levels, gates, tasks, V86 mode and fast system calls, interrupts, debugging, SMM, CPUID, MSRs, counters, machine check and LOCK are tested, and the floating-point unit alone
(`scripts/run_sim.sh`, [report](../report/final_report.md)). All else here has not run yet.

## References, all independent of the RTL

| Behaviour | Reference |
| --- | --- |
| Decode path, pipe, latency | OPT app. F, read by a script from the PDF text into a table |
| Integer timing | OPT tables 7 and 8 |
| Integer instructions, paging, faults | Unicorn; QEMU for system instructions |
| x87 | The host processor executes each instruction from the state after the one before (`tb/x87_host.h`, `tb/x87.cpp`) |
| MMX, MMX extensions | The host processor |
| 3DNow! | The K6-2's exact-arithmetic model, extended from EXT for the five new instructions |
| Division tables | Bound of DIV lemma 4.2, for all 32,768 indices |
| Write combining, memory types | OPT tables 9, 10, 15, 16, typed in from the page (`tb/memtypes.py`) |
| Bus | Model of the system at the pins (`tb/bus.h`), written from EV6, NB and DS, not from `k7_biu.sv`; it checks formats, credits, states and data order, and holds a second processor with caches of its own |
| Real mode | Unicorn, one instruction at a time. Limits, delivery of exceptions, ports and RETF are computed in `tb/test_real.py` from the manuals, because Unicorn does not check them or does it otherwise |
| Protected mode | The cases, rules and random programs of the K6 suites, unchanged (`tb/test_prot.py`): expected results from Intel's manuals, and QEMU, which runs the same bytes. `tb/calls_cases.py` for what the K6 does not have; QEMU has to agree there, too |
| Real software | Two video BIOSes from Linux distributions, next to Unicorn after each instruction (`scripts/run_bios.sh`) |
| Interrupts, debugging, SMM | The rules of the K6 suite for its pins (`tb/test_events.py`), with expected results from AMD's and Intel's manuals, changed where the PRM or the specification differs; single steps next to Unicorn (`steps` in `tb/test_real.py`) |
| CPUID, MSRs, counters, machine check | ID table 19, OPT, DS and volume 3 of 243192 (`tb/event_rules.py`); what a counter has to show follows from the program |
| SMI# and STPCLK# at random | No program may see them: one fifth of the random programs runs with pulses, against the same reference |
| LOCK | A second processor adds to the same words; the sums have to agree, and do not without LOCK |

Known gaps of the references, from the K6: undefined flags, Unicorn with LOCK and x87, QEMU's signed task limit. A
difference is always traced to its cause.

## What has to be exercised on purpose

- Direct and vector path instructions next to each other in every order, and lines with one, two and three places used.
- All 72, 18 and 36 entries, 88 FP registers, 12 and 32 load/store entries full, then a mispredicted branch or a fault.
- Each forwarding rule with a store of every size and offset; two accesses to one bank in one clock.
- Accesses across two lines through different linear addresses, so many that they dispute the lines: the program has to end.
- Every cell of OPT tables 15 and 16; every closing event of table 9; buffers for each rule of table 10.
- Pages of all types next to each other and under each other's MTRRs, code and page tables in them, too; uncached accesses in program order.
- Lines that leave the L2 all the time (a simulator with 16 sets), at each clock ratio, with wrong bits in the RAMs.
- Probes at every state of a line, also while it is a victim, in LS2, or between a request and its data.
- Data returned out of order, with every wrap order; credits at zero; probe queue full.
- Disconnection cancelled in each state of DS-G figure 7.
- Every fault of every vector-path instruction, with a check that registers, flags and memory are as before; a fault in each element of a repeated string instruction; a second and a third fault during delivery.
- String counts of more than 8 and more than 16 bits; operands of two parts, frames and strings that run over the end of 64K.
- Every type and level of a descriptor with every level of a selector, for each instruction that looks at them, at levels 0 and 3.
- Microcode whose loads need three lines of one set of the L2: it has to end.
- Each pin that interrupts, at every clock of a short program, in front of and behind MOV SS, STI, HLT and RSM; two at once; each inside the handler of another.
- Wrong bits in the L2 and on the bus, in data, code and page tables, with the exception on and off.
- x87: both ends of the range with each rounding and precision, masked and not; quotients and roots next to a number or next to the middle of two (OBE 5.1); every kind of operand on a full, an empty and a half-filled stack; loads that come late or
  twice, and wrong branches, while the scheduler is full.
- Each planted fault must be found by the bench of its module.

From step 7 on, real software is part of the regression, as AGENTS.md demands of processors.
