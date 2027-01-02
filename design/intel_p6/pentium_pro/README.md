# Intel Pentium Pro

Intel announced the Pentium Pro in **November 1995**
([Microprocessor Report 9-15](https://www.cecs.uci.edu/~papers/mpr/MPR/ARTICLES/091501.pdf), 13 November 1995).
Secondary sources give 1 November.

It was the first P6 processor: the first Intel x86 chip that translates instructions into micro-ops and
executes them out of order. The L2 cache sits in the same package on its own full-speed bus.
The Pro package asserts the shared L2 advance input every clock.
The [SL264 package](../pentium_ii/) enables it every other clock.
Only the Pentium II build enables the fast system call instructions
and the three SYSENTER model-specific registers. That build also
uses the two ALU ports and the shared x87 aliases for MMX registers.
MMX accesses use the same load and store queues as integer accesses.
In free-running tests, combine `-snoop-read PA` or `-snoop-write PA`
with `-snoop-nmi` or `-snoop-intr` to request one interrupt as the
snoop starts. INTR uses vector 30h with five acknowledge wait cycles.
The Pentium II and III, and much later the Core line, build on this design.

**Transaction-level model ready for review.** See the [acceptance criteria and limits](report/chip_acceptance.md).

The [plan](plans/implementation_plan.md) lists the steps. The out-of-order engine,
branch predictor, fetch unit, 4-1-1 decoders, microcode sequencer, integer units, memory order buffer and first-level caches
form a twelve-stage core with a 256 or 512 KiB second-level cache. It runs 16- and 32-bit integer programs in lockstep with an emulator ([results](report/final_report.md)).
Paging with its TLBs and page walker is in, exceptions and hardware interrupts go through the IDT in 32-bit protected mode,
and segment registers load in real and protected mode. Real-mode interrupts and IRET work, and so do the common x87 instructions with saving and restoring the state.
Directed tests cover call gates, the LDT, code limits, virtual-8086 entry and interrupts,
self-modifying code with L2, x87 exceptions, packed BCD and transcendental instructions.
The optional bus model supports retries and deferred replies. Hardware task switches
support 16-bit and 32-bit TSS layouts. The local APIC uses a message interface. MTRRs and page attributes select the memory type. Locked instructions and descriptor updates use an exclusive grant. Pin-level
bus timing and a complete PC boot remain unverified.

Run `scripts/run_reset.sh` for the package tests. Each maps a one-MiB image
at the reset vector and observes the external memory and I/O handshakes.
The baseline and split-lock ROMs both enter protected mode and halt.
The second checks real-mode XCHG and LOCK ADD under delayed bus grants.
Startup tests send a startup IPI before and after the L2 tag sweep.
A two-package test lets the bootstrap processor send INIT and a startup
IPI to AP 3 through the local APIC, then waits for its I/O signal.
The bench tests both external roles and dynamic election over the APIC
message interface. Tie `elect`, `application_processor` and `mp_error` low
for a single processor. Tie `init_pin` low when unused. The INIT tests
restart a protected-mode loop from the pin and an IPI, then restart a
halted secondary processor on a different page. The tests require
GNU as and ld with i386 support and Verilator.

To exercise the original FreeDOS 1.3 boot sector, run these commands here
with Python, Unicorn 2.1.4, GNU binutils and Verilator installed.

```sh
scripts/build_core.sh bus -GBUS=1
scripts/run_freedos.sh work/bus/lockstep
```

The script downloads the pinned Floppy Edition archive from ibiblio with
curl. Pass an existing archive as the second argument for an offline run.
The first CPU test starts in real mode with a minimal BIOS fixture and
checks all 46,485 loaded bytes at the kernel entry breakpoint. The second
resumes the kernel and checks its startup banner through INT 10h. The
third boots to FreeCOM, types `VER` through INT 16h and checks both the
response and the second prompt. The runner mirrors BIOS text with `-tty`.

To run the shell test on the package from the reset vector, use

```sh
scripts/run_reset.sh
scripts/run_freedos.sh --package
```

The shell tests place the original boot sector, kernel and command
interpreter on a compact FAT12 volume with a minimal CONFIG.SYS and
AUTOEXEC.BAT. BIOS services use RAM-backed sectors, a fixed clock and a
scripted keyboard. This tests CPU startup without the installer, PC POST
or a physical floppy controller. The full `scripts/run_all.sh` regression runs all four tests. Set
`FREEDOS_ZIP` to an absolute local path for offline use. Otherwise
the runner downloads the official archive and verifies its SHA-256.

[Specification](spec/spec.md) · [Implementation plan](plans/implementation_plan.md) ·
[Test plan](plans/testplan.md) · [Handoff](plans/handoff.md) · [Report](report/final_report.md) · [Tracker #422](https://github.com/hevangel/ai_hw_engineer/issues/422)
