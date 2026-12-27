# AMD-K5

AMD introduced the K5 in **March 1996** as the AMD5K86: Microprocessor Report
of 25 March 1996 reports the announcement of the P75 and P90 parts, shipping
that week.
[Microprocessor Report 10-4](https://www.cecs.uci.edu/~papers/mpr/MPR/ARTICLES/100401.pdf)
Secondary sources give 27 March 1996 as the exact day.

It was the first x86 processor of AMD's own design rather than an Intel-derived
one. Its decoder splits x86 instructions into simple operations that run out
of order, the approach AMD kept in all later x86 processors. It arrived late
and at low clock rates, but did more work per clock than a Pentium, which is
why AMD sold it by P-rating: the PR133 runs at 100 MHz.

This design is new RTL written from AMD's manuals. It uses no core RTL from the
386, 486, Am5x86 or P5 folders. Implemented:

- **Core:** four operations dispatched and retired per clock, 16-entry reorder
  buffer, renaming, reservation stations, two ALUs, two load/store units,
  branch unit, pipelined x87 unit and microcode
- **Caches:** 16 KB instruction cache with predecode bits and branch
  prediction, 8 KB two-port MESI data cache, 4 KB and 4 MB page TLBs
- **Pins:** the Pentium-compatible 64-bit bus with bursts, NA# pipelining,
  parity, inquire cycles, EWBE# write ordering, machine check, BF ratio pins, R/S# and PRDY
- **Instructions:** CMPXCHG8B, RDTSC, RDMSR, WRMSR, CR4 and its functions, the
  K5's own MSRs with write allocate and array access
- **Test:** BIST, boundary scan with RUNBIST, branch trace, functional
  redundancy checking

The [specification](spec/spec.md) lists the differences between Models 0 and 3,
the assumptions and what is not modelled.

## Run

```sh
SKIP_SOFTWARE=1 design/amd_k5/amd_k5/scripts/run_all.sh
```

This needs an x86 host. `run_sim.sh` installs Unicorn and Keystone into `work/`
if Python does not have them. Synthesis and proofs need a Yosys with
`read_slang`.

### Doom and Quake

`scripts/run_games.sh` boots PC DOS 3.30 on a simulated PC around the chip's
pins and plays the built-in `demo1` of the shareware games. With
`qemu-system-i386` installed it compares the frames with QEMU's. The inputs,
their download and the variables are those of the
[Am5x86](../../amd_am5x86/amd_am5x86/README.md#doom-and-quake); nothing
copyrighted is stored here.

```sh
scripts/run_games.sh doom work/doom
scripts/run_games.sh quake work/quake
```

The first frame comes after 111 million CLK in Doom and 197 million in Quake, at
about 0.12 million CLK per second of host time. `GAME_FRAMES` sets the number of
frames.

![Doom drawn by the RTL](report/assets/doom.png)
![Quake drawn by the RTL](report/assets/quake.png)

[Implementation plan](plans/implementation_plan.md) ·
[Test plan](plans/testplan.md) ·
[Formal plan](plans/formal_plan.md) ·
[Test benches](tb/README.md) ·
[Verification report](report/final_report.md) ·
[Chip tracker #388](https://github.com/hevangel/ai_hw_engineer/issues/388)

Sources: [Technical reference manual 18524C](https://www.ardent-tool.com/CPU/docs/AMD/K5/18524c.pdf) ·
[Software development guide 20007E](https://www.ardent-tool.com/CPU/docs/AMD/K5/20007e.pdf) ·
[Data sheet 18522F](https://www.ardent-tool.com/CPU/docs/AMD/K5/18522f.pdf)
