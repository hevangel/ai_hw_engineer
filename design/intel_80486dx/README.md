# Intel i486DX pipeline

Intel introduced the i486DX in 1989. Its original single-clock design
overlapped instruction fetch, two decode stages, execute, and write-back
and integrated the cache and x87 numeric unit.
[Intel i486 data sheet](https://bitsavers.trailing-edge.com/components/intel/80486/240440-002_i486_Microprocessor_Nov89.pdf)

This implementation has a 32-byte prefetch queue, dedicated effective-address
generation and a four-entry posted-write buffer. The boot subset executes
real-address and protected-mode code, supports 4 KiB paging and ring
transitions, and connects the pipeline to a shared x87 execution unit.
It checks segment limits, access rights, privilege levels and IOPL, and delivers
every exception, with task gates, nested tasks and debug traps. Numeric errors
arrive as vector 16 or on `ferr_n`. Some instructions are still missing. The
[specification](spec/spec.md#limits) lists them.
Paged memory supports split-page writes and the PUSHA and POPA
instruction families. Protected indirect far jumps select the code
transfer or task-switch path from the destination descriptor.
The `intel_80486dx_cached` top
connects the pipeline to an 8 KiB unified write-through L1 and exposes a
word-transaction memory bus. The [486 transaction reference](../i486_reference/)
contains the earlier implementation and the historical software results
for that model.

From the repository root, run the pipeline and cache tests with Verilator, GNU
binutils and a C++ toolchain.

```sh
design/intel_80486dx/scripts/run_sim.sh
```

The OS boot command uses the archived Slackware 3.0 and PC DOS/Windows
3.1 fixtures. It returns a failing status if either workload misses its
end-to-end checks. Linux 1.2.13 runs the original Slackware shell and
passes its user-space tests. Windows 3.1 boots from Bochs POST through
PC DOS and reaches the Program Manager paint event.

```sh
export LINUX12_BOOT_DISK=/path/to/bare
export LINUX12_ROOT_DISK=/path/to/color.gz
export I486_POST_ROM=/path/to/BIOS-bochs-legacy
export I486_VGA_ROM=/path/to/VGABIOS-lgpl-latest
export I486_WINDOWS_DISK=/path/to/pcdos-win31.json
design/intel_80486dx/scripts/run_os_boot.sh
```

Set `I486_BOOTS=linux` to run only Linux, which needs only the first two files.
Follow the [Linux media instructions](../../system/linux_1_2_13/)
and the [Windows media instructions](../i486_reference/) for pinned inputs.
With the same inputs, `scripts/run_all.sh` runs the directed and OS regressions.
The [verification report](report/final_report.md) records boot checkpoints
and the remaining hardware and ISA work.

[Specification](spec/spec.md) · [Implementation plan](plans/implementation_plan.md)
 · [Test plan](plans/testplan.md) · [Verification report](report/final_report.md)
 · [Chip tracker #399](https://github.com/hevangel/ai_hw_engineer/issues/399)
