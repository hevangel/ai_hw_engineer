# AMD-K5 test plan

Each check compares the RTL with something that was not derived from it.

| Check | Oracle | Script |
| --- | --- | --- |
| Random integer programs, 16- and 32-bit, every retired instruction | Unicorn 2.1.4 (QEMU's translator) | `tb/gen_int.py`, `tb/lockstep.cpp` |
| Random x87 programs, status after each instruction, full state after every fourth; 30% of the instructions with random exception masks and the full state after each | The host's x86 processor | `tb/test_x87.py` |
| Accuracy of the eight transcendental instructions | 90-digit decimal arithmetic; limit one unit in the last place | `tb/test_trans.py` |
| Clocks and execution units per instruction | SDG tables 2-1 to 2-3 | `tb/test_timing.py` |
| Protected mode, paging, tasks, V86, SMM, interrupts, debugging | Intel and AMD manuals; programs shared with the 386/486/P5 cores | `tb/test_system.py` |
| Protection cases of the 486 and Pentium cores | Intel's manuals, with AMD's where they differ | `../../i486_reference/tb/privilege`, `tb/privilege.cpp` |
| K5 features: new instructions, CR4, MSRs, write allocate, array access, I/O restart, Stop Grant, R/S#, branch trace | TRM, SDG, CPUID and WA documents | `tb/k5_programs.py` |
| Instruction cache tags under conflict and replacement | Known sums of executed constants | `k5icache` in `tb/k5_programs.py` |
| Page faults, write protection, A and D bits, big pages, double fault, address of #MF | Intel and AMD manuals | `k5fault` in `tb/k5_programs.py` |
| Stores into code that is cached, being fetched or about to be fetched, with up to three stores before them | Sums of the constants written | `k5smc` in `tb/k5_programs.py` |
| Interrupts during accesses that take two bus cycles | Sums and counts in memory | `k5irq` in `tb/k5_programs.py` |
| Order of stores as another bus master sees it | Two counters in memory, compared every clock | `k5order` in `tb/k5_programs.py`, `tb/system.cpp` |
| Locked operands across lines and pages: nothing between the locked cycles, faults come first | TRM p. 5-73 and 5-93; values computed by the generator | `k5lock` in `tb/k5_programs.py`, `tb/k5_monitor.h` |
| Another master changes code while its line is fetched | Sum of the constants written; memory gives a burst the values from before the inquire cycle | `k5dma` in `tb/k5_programs.py` |
| Pipelined cycles: pair, order, turnaround, EWBE# | DS p. 47 to 50, TRM p. 5-62 | `tb/k5_monitor.h`, `formal/k5_biu_props.sv` |
| Reset configuration, BIST, boundary scan, checker mode | DS, SDG tables 4-5 to 4-8 | `tb/pins.cpp` |
| Bus protocol: strobes, bursts, inquire cycles, back-off, hold | Rules of TRM chapter 5, checked in every run | `tb/k5_monitor.h` |
| Real software: Bochs BIOS, PC DOS 3.30, DOS/4GW, Doom, Quake | Frames drawn by QEMU from the same disk | `scripts/run_games.sh` |

The system programs run with eleven bus variations: wait states, random wait
states, write-through, 2:1 and 7:4 clocks, inquire cycles, BOFF# and HOLD, and
with eight more in which NA# and EWBE# change at random.

Rules for new tests:

- Assert the exact EIP and values; no padding for unknown landings.
- A cache test runs cacheable code or data, and more lines compete for a set
  than it has ways ([why](../../../../failure_notes/2026-12-23-amd-k5-icache-way-reuse.md)).
- A defect found by software gets a directed test that fails without the fix.
