# AMD Am5x86 (AMD-X5-133)

AMD introduced the Am5x86 in **November 1995**: Microprocessor Report of
13 November 1995 reports the introduction of the 133 MHz part, then in
production, at $93.
[Microprocessor Report 9-15](https://www.cecs.uci.edu/~papers/mpr/MPR/MSB/0915msb.pdf)
Some later accounts put the announcement in September 1995, so the exact day
is not settled here. AMD's BIOS guide already documents the chip in August 1995.

It is a 486-class processor in a 486 socket, not a fifth-generation core. It
matters as the last widely sold step of the 486 line: a 0.35 µm die that runs
four times faster than a 33 MHz board, with twice the usual cache. The "P75"
rating claimed integer speed near a 75 MHz Pentium. It let owners of 486
systems delay a new motherboard.

What sets it apart from the original 486, and is implemented here:

- a 4x (or 3x) internal clock
- a 16 KB write-back cache with MESI states, snooping and burst write-back
- System Management Mode, Stop Grant, SRESET and CPUID

The [specification](spec/spec.md) has the full comparison, the assumptions and
the parts that are not modelled.

## Run

```sh
SKIP_SOFTWARE=1 design/amd_am5x86/amd_am5x86/scripts/run_all.sh
```

Without `SKIP_SOFTWARE`, set `LINUX12_BOOT_DISK` and `LINUX12_ROOT_DISK` as
described for the [Linux 1.2.13 boot](../../../system/linux_1_2_13/README.md).

[Implementation plan](plans/implementation_plan.md) ·
[Test plan](plans/testplan.md) ·
[Formal plan](plans/formal_plan.md) ·
[Verification report](report/final_report.md) ·
[Chip tracker #407](https://github.com/hevangel/ai_hw_engineer/issues/407)

Sources: [AMD data sheet 19751C](https://www.amd.com/content/dam/amd/en/documents/archived-tech-docs/datasheets/19751.pdf) ·
[AMD BIOS guide 19720C](https://www.amd.com/content/dam/amd/en/documents/archived-tech-docs/application-notes/19720.pdf)
