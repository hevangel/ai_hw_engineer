# AMD-K6 test plan

| Check | Oracle |
| --- | --- |
| Length of each opcode in all size combinations | Capstone |
| Meaning of the decoded operations | An interpreter of the operations against Unicorn |
| Decode type and operations of each opcode | DS tables 10 to 12, read from the document by `tb/read_tables.py` (805 rows; two IMUL rows by hand), with corrections C4 and C5 |
| Clocks of short sequences | The sample tables of OPT ch. 3, clock by clock, with C11 |
| Issue, renaming, retirement | [Proofs](formal_plan.md) |
| Microcode operations: scratch registers, wrong branches, special registers | Random groups against the interpreter |
| Shifts through carry, double shifts, multiply, divide, decimal, conditional moves in unit X | Unicorn running the x86 instruction |
| Integer programs, every retired instruction | Unicorn |
| Core with caches and paging: random programs with page faults, 4-Mbyte pages, user and supervisor, WP, non-cacheable and write-through pages, snoops | Unicorn, after every instruction and for all of memory at the end |
| Self-modifying code: stores into the instructions that follow, also in pages mapped twice | Unicorn; what A18 allows is told apart by the test |
| Replacement: programs that use few sets with many tags | Unicorn |
| Pins in every clock of every simulation with a bus: definition, strobes, floating, NA#, LOCK#, parity, inquiries | `tb/monitor.h`, a model of DS ch. 5 and 6 that sees only pins |
| Bus unit alone: all kinds of cycles, overlapped, stopped by BOFF#, with inquiries for lines in it, all clock ratios, RESET at any time | `tb/biu.cpp`: the requests that were given, and DS figure 44, each arrow of which must be taken |
| Reset options, NMI, INIT, FLUSH#, SMI# and level inputs | DS table 13, 5.22 to 5.44, 7.4, in `tb/biu.cpp` |
| Bus states, completion and order of cycles, drivers | [Proof](formal_plan.md) |
| Inquiries in each phase of a fill or write-back, BOFF#, EWBE#, A20M#, PCD, PWT and byte enables of the core | Directed rules in `tb/test_core.py` |
| Bus requests, line states, order and clocks of loads and stores | Directed rules from DS ch. 8 and OPT table 13 in `tb/test_core.py` |
| x87, 30% of the instructions with random exception masks | The host processor |
| MMX, all instructions and mixed with x87 | The host processor |
| Paging, mode changes, x87 errors | The K5 specification's list of inherited rules, each with its test |
| Protection | `design/i486_reference/tb/privilege` |
| Real software | Doom and Quake against QEMU |

Rules taken from the K5's escaped defects:

- A test that fixes a control register says so in the report.
- A lookup that is made in two places has one test for each.
- A group of operations that retires together is tested with an exception in each position.
- No sequence starts that cannot be interrupted before all its fault checks are done.
