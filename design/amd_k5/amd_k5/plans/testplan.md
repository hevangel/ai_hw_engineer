# AMD-K5 test plan

Each check compares the RTL with something that was not derived from it.

| Check | Oracle | Script |
| --- | --- | --- |
| Random integer programs, 16- and 32-bit, every retired instruction | Unicorn 2.1.4 (QEMU's translator) | `tb/gen_int.py`, `tb/lockstep.cpp` |
| Random x87 programs, status after each instruction, full state after every fourth | The host's x86 processor | `tb/test_x87.py` |
| Accuracy of the eight transcendental instructions | 90-digit decimal arithmetic; limit one unit in the last place | `tb/test_trans.py` |
| Clocks and execution units per instruction | SDG tables 2-1 to 2-3 | `tb/test_timing.py` |
| Protected mode, paging, tasks, V86, SMM, interrupts, debugging | Intel and AMD manuals; programs shared with the 386/486/P5 cores | `tb/test_system.py` |
| K5 features: new instructions, CR4, MSRs, write allocate, array access, I/O restart, Stop Grant, R/S#, branch trace | TRM, SDG, CPUID and WA documents | `tb/k5_programs.py` |
| Instruction cache tags under conflict and replacement | Known sums of executed constants | `k5icache` in `tb/k5_programs.py` |
| Reset configuration, BIST, boundary scan, checker mode | DS, SDG tables 4-5 to 4-8 | `tb/pins.cpp` |
| Bus protocol: strobes, bursts, inquire cycles, back-off, hold | Rules of TRM chapter 5, checked in every run | `tb/k5_monitor.h` |
| Real software: Bochs BIOS, PC DOS 3.30, DOS/4GW, Doom, Quake | Frames drawn by QEMU from the same disk | `scripts/run_games.sh` |

The system programs run with eleven bus variations: wait states, random wait
states, write-through, 2:1 and 7:4 clocks, inquire cycles, BOFF# and HOLD.

Rules for new tests:

- Assert the exact EIP and values; no padding for unknown landings.
- A cache test runs cacheable code or data, and more lines compete for a set
  than it has ways ([why](../../../../failure_notes/2026-12-23-amd-k5-icache-way-reuse.md)).
- A defect found by software gets a directed test that fails without the fix.
