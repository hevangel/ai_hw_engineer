# Intel i486SX

Intel introduced the i486SX in April 1991 as a lower-cost 486 for systems
that could use the 32-bit integer core and cache without the integrated
floating-point unit. [Intel 1991 annual report](https://www.intel.com/content/dam/www/central-libraries/us/en/documents/2025-05/history-1991-annual-report.pdf#page=4)

The RTL models an early pre-CPUID i486SX with signature `00000420h` on the
shared 486 word-transaction interface. It has an 8 KiB write-through cache
and traps x87 instructions for software emulation.

Run the variant reset ROM from the repository root.

```sh
design/i486_reference/scripts/run_variants.sh
```

[Specification](spec/spec.md) ·
[Implementation plan](plans/implementation_plan.md) ·
[Test plan](plans/testplan.md) ·
[Verification report](report/final_report.md) ·
[Chip tracker #400](https://github.com/hevangel/ai_hw_engineer/issues/400)
