# Intel Pentium Pro

Intel announced the Pentium Pro in **November 1995**
([Microprocessor Report 9-15](https://www.cecs.uci.edu/~papers/mpr/MPR/ARTICLES/091501.pdf), 13 November 1995).
Secondary sources give 1 November.

It was the first P6 processor: the first Intel x86 chip that translates instructions into micro-ops and
executes them out of order. The L2 cache sits in the same package on its own full-speed bus.
The Pentium II and III, and much later the Core line, build on this design.

**State: in progress.** The [plan](plans/implementation_plan.md) lists the steps. The out-of-order engine,
branch predictor, fetch unit, 4-1-1 decoders, microcode sequencer, integer units, memory order buffer and first-level caches
form a core, with the 256 KB second-level cache, with the twelve pipeline stages of the P6 that runs 16- and 32-bit integer programs in lockstep with an emulator ([results](report/final_report.md)).
Paging with its TLBs and page walker is in, exceptions and hardware interrupts go through the IDT in 32-bit protected mode,
and segment registers load in real and protected mode. Real-mode interrupts and IRET work, and so do the common x87 instructions with saving and restoring the state.
Directed tests cover call gates, the LDT, code limits, virtual-8086 entry and interrupts,
self-modifying code with L2, x87 exceptions, packed BCD and transcendental instructions.
The optional bus model supports retries and deferred replies. Hardware task switches
support 16-bit and 32-bit TSS layouts. The local APIC uses a message interface. MTRRs and page attributes select the memory type. Locked instructions and descriptor updates use an exclusive grant. Pin-level
bus timing and a complete PC boot remain unverified.

Run `scripts/run_reset.sh` for the package test. It maps a one-MiB test ROM
at the reset vector and observes the external memory and I/O handshakes.
The test covers the startup sequence through protected mode and HLT.
It requires GNU as and ld with i386 support and Verilator.

To exercise the original FreeDOS 1.3 boot sector, run these commands here
with Python, Unicorn 2.1.4, GNU binutils and Verilator installed.

```sh
scripts/build_core.sh bus -GBUS=1
scripts/run_freedos.sh work/bus/lockstep
```

The script downloads the pinned Floppy Edition archive from ibiblio with
curl. Pass an existing archive as the second argument for an offline run.
This CPU test starts in real mode with a minimal BIOS fixture. It stops
at the kernel entry breakpoint and checks all 46,485 loaded bytes.
The kernel and command interpreter have yet to run in this fixture.

[Specification](spec/spec.md) · [Implementation plan](plans/implementation_plan.md) ·
[Test plan](plans/testplan.md) · [Handoff](plans/handoff.md) · [Report](report/final_report.md) · [Tracker #422](https://github.com/hevangel/ai_hw_engineer/issues/422)
