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
| Microcoded instructions in flat code with paging and faults: random programs | Unicorn, with corrections for ENTER, LOCK NEG and TEST /1, and without what the manuals leave undefined (`tb/vectors.py`) |
| Real mode: random programs with far transfers, interrupts, IRET, faults and their handlers, ports, strings that something interrupts | Unicorn for the instructions; limits, delivery through the table and ports from `tb/test_real.py` |
| Limits, IDT limit, frames, LOCK rules, invalid opcodes, transfers, system registers, order and bytes of I/O and special cycles | Directed rules from Intel's manuals and DS in `tb/test_sys.py` |
| Protected mode: random programs with their own tables, gates, levels, stacks and pages | QEMU 8.2.2, all of memory at the end, in `tb/test_levels.py`. What QEMU leaves out is told apart there |
| Limits and types of segments, room on stacks, pairs of exceptions, EXT, accessed bits, LAR and LSL of every type | Directed rules from Intel's manuals in `tb/test_segments.py` |
| Tasks and V86 mode: random programs with up to 30 more tasks of 16 and 32 bits, reached and left in all ways | QEMU 8.2.2, all of memory at the end, in `tb/test_tasks.py`, which lists what QEMU leaves out |
| Task switches: what is saved and loaded, order of checks, a fault in each position of the old and the new task, exceptions through task gates | Directed rules from Intel's manuals in `tb/test_switch.py` |
| VME and PVI, which QEMU does not have: each instruction with each IOPL, VIF, VIP, IF, image and map bit | A model of the tables in Intel's manual, in `tb/test_switch.py` |
| Bus unit alone: all kinds of cycles, overlapped, stopped by BOFF#, with inquiries for lines in it, all clock ratios, RESET at any time | `tb/biu.cpp`: the requests that were given, and DS figure 44, each arrow of which must be taken |
| Reset options, NMI, INIT, FLUSH#, SMI# and level inputs | DS table 13, 5.22 to 5.44, 7.4, in `tb/biu.cpp` |
| Bus states, completion and order of cycles, drivers | [Proof](formal_plan.md) |
| Inquiries in each phase of a fill or write-back, BOFF#, EWBE#, A20M#, PCD, PWT and byte enables of the core | Directed rules in `tb/test_core.py` |
| Bus requests, line states, order and clocks of loads and stores | Directed rules from DS ch. 8 and OPT table 13 in `tb/test_core.py` |
| Floating-point unit alone: random instructions and operands of all formats, a third with random exception masks, up to eight in the window, some cancelled; complete state after each | The host processor, `tb/fpu.cpp`. Transcendental results may be one unit off |
| x87 programs on the whole core, with page faults, INTR that switches the x87 context, CR0.TS, SMI#, unmasked exceptions and wrong branches | The host processor; instruction and data pointers from a model in `tb/test_x87.py` |
| FERR# and IGNNE# with each kind of waiting instruction, what ends the wait, exceptions 7 and 16, unlisted encodings, formats of the environment, x87 stores to code, breakpoints on x87 operands | Directed rules from DS 5.21, 5.27 and Intel's manuals in `tb/test_pins.py` |
| The multimedia unit alone: all operations | The host processor, `tb/mmx.cpp` |
| MMX programs on the whole core, mixed with x87, with the events of the x87 programs | The host processor, `tb/test_x87.py --mmx` |
| Exceptions, registers, tags and TOS, faults, wrong ways and stores to code of MMX instructions | Directed rules from Intel's manuals and DS 9.3 in `tb/test_pins.py` |
| SMI#, FLUSH# and STPCLK# at random times in the random programs, and single step in those of real mode | The same references: SMM must not be visible; traps are modelled in `tb/test_real.py` |
| Events, their order, masks and shadows, acknowledge, Halt, stop grant and flush cycles, shutdown; debug traps and breakpoints; the state map, I/O restart and failing RSM; CPUID and MSRs | Directed rules from DS ch. 5, 10, 11, 12, GUIDE and ID in `tb/test_pins.py` |
| The top with its pads: levels and floating pins in RESET, clock ratios, Tri-State Test mode, a program from the reset vector to Halt | DS tables 13 and 25, 11.2, in `tb/k6.cpp` |
| Paging, mode changes, x87 errors | The K5 specification's list of inherited rules, each with its test |
| Protection | `design/i486_reference/tb/privilege`, by `tb/test_protect.py` |
| Branch prediction: results, clocks, emptying of the target cache, wrong ways | Unicorn, clock counts and directed cases in `tb/test_branch.py`; rules `branch.*` in `tb/test_pins.py` |
| Self-test: no fault gives 0; a stuck bit in each array sets its bit of EAX, and no other; its time | `tb/bist.cpp`; one start of `tb/k6.cpp`, also with INIT afterwards |
| Boundary scan: controller, instructions, identification, all 281 bits in SAMPLE, EXTEST and HIGHZ, TRST#, when pins and TDO change | DS 11.3, tables 36 to 39, in `tb/k6.cpp`, which reads `spec/bsr.txt` |
| Model 7: EFER, STAR, SYSCALL and SYSRET, CPUID, reset values; Model 6 without them | DS ch. 24 and SYS, rules `model6.*` and `model7.*` in `tb/test_pins.py` |
| Clock control: the clock stands in Halt and stop grant, the TSC runs, events and inquiries are served | DS ch. 12, rules `clock.*` in `tb/test_pins.py` |
| Real software: PC DOS 3.30 with Doom and Quake on a PC around the pins, with the bus monitor and inquiries | QEMU, frame by frame, `scripts/run_games.sh` |

Rules taken from the K5's escaped defects:

- A test that fixes a control register says so in the report.
- A lookup that is made in two places has one test for each.
- A group of operations that retires together is tested with an exception in each position.
- No sequence starts that cannot be interrupted before all its fault checks are done.
- For each x87 status bit that an instruction does not compute, the specification says whether it is kept or cleared, and a test looks.
