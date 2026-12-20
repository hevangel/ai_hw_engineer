# AMD Am486DX

AMD shipped the Am486DX starting in the second quarter of 1993. The original
single-clock design offered a 486-compatible integer core, integrated x87,
and an 8 KiB write-through cache. [AMD 1993 annual filing](https://ir.amd.com/financial-information/sec-filings/content/0000891618-94-000068/0000891618-94-000068.pdf#page=3)
 · [AMD hardware reference manual](https://bitsavers.trailing-edge.com/components/amd/x86/1993_AM486_DX_DX2_Microprocessor_Hardware_Reference_Manual.pdf)

The RTL models the original Bx revision with reset signature `00000411h`
on the shared 486 word-transaction interface. The `amd_am486dx_native32`
top adds the package bus pins and AMD boundary-scan TAP.

Run the variant reset ROM and package diagnostic from the repository root.

```sh
design/i486_reference/scripts/run_variants.sh
design/amd_am486/amd_am486dx/scripts/run_package.sh
```

[Specification](spec/spec.md) ·
[Implementation plan](plans/implementation_plan.md) ·
[Test plan](plans/testplan.md) ·
[Verification report](report/final_report.md) ·
[Chip tracker #404](https://github.com/hevangel/ai_hw_engineer/issues/404)
