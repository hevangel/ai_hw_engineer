# AMD-K5 test benches

`tb_k5.sv` wraps the chip for the C++ benches. It resolves the tri-state pins,
checks the instruction cache tags in every run and, with `K5_DEBUG`, prints the
pipeline.

| File | Content |
| --- | --- |
| `k5_bus.h`, `k5_monitor.h` | Memory and I/O on the 64-bit bus; protocol monitor |
| `lockstep.cpp`, `gen_int.py` | Integer programs against Unicorn |
| `system.cpp`, `test_system.py`, `k5_programs.py` | Self-checking system programs; ports drive the pins |
| `privilege.cpp` | Runs the cases of `../../i486_reference/tb/privilege` |
| `pins.cpp`, `bsr_cells.h` | Reset, BIST, boundary scan, checker mode |
| `test_x87.py`, `test_trans.py`, `test_timing.py` | x87 against the host, accuracy, instruction timing |
| `pc_board.cpp` | PC board for DOS games |

`scripts/run_sim.sh` builds and runs all but the PC board.

`system` takes bus options: `-w N` wait states, `-r SEED` random ones, `-wt`,
`-ratio P Q`, `-snoop`, `-boff`, `-hold`, `-na`, `-ewbe`, and `-nocode` to keep
the snoops away from code.

Useful options of a `K5_DEBUG` build: `+dbg` one line per processor clock,
`+rob` reorder buffer, `+fet` fetch unit, `+tim` dispatch and result clocks,
`+from=N +to=N` a range of clocks. `pc_board` also takes `--trace CLK`, which
writes each group of retired instructions and the memory.
