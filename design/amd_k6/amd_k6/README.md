# AMD-K6 (Models 6 and 7)

**State: the instruction decoder, the integer core (scheduler, both integer units,
branch unit), the caches with TLBs, load and store path, the bus unit, and the microcode of all
integer and x87 instructions with real mode, protected mode, tasks and V86 mode, interrupts, debugging, system management mode, CPUID, the floating-point unit, MMX, branch prediction, Model 7, the self-test,
boundary scan, clock control and the top module with all pins exist and are tested. It boots PC DOS and runs shareware Doom and Quake with the same frames as QEMU.**

The K6 came out in 1997. *Microprocessor Report* of
[28 October 1996](https://www.cecs.uci.edu/~papers/mpr/MPR/ARTICLES/101406.PDF)
announced it for the first half of that year; the exact day is not sourced here.
It fits the Pentium socket and competed with the Pentium MMX and Pentium II. It is
not a faster K5: the core comes from NexGen's Nx686, and only the bus and the
idea of splitting x86 instructions into simple operations are common to both.

The files of `src` are also the core of the [K6-2](../amd_k6_2/README.md). Their parameter `GEN` is 0 for this processor, and a
change has to pass the tests of both.

- [Specification](spec/spec.md), with a comparison to the K5
- [Implementation plan](plans/implementation_plan.md)
- [Test plan](plans/testplan.md) and [formal plan](plans/formal_plan.md)
- [Results so far](report/final_report.md)
- [Handoff](plans/handoff.md): what is done, what remains, set-up; [tools for finding errors](tb/debug/README.md)

```sh
design/amd_k6/amd_k6/scripts/run_all.sh
```

This needs Verilator, Python, QEMU (`qemu-system-i386`), GNU `as` and `ld`, and a Yosys with `read_slang`. The machine has to be an x86: its own x87 unit and MMX are the reference. `run_sim.sh` installs
Unicorn and Capstone into `work/` if Python does not have them.
