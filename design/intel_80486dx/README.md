# Intel i486DX pipeline

Intel introduced the i486DX in 1989. Its original single-clock design
overlapped instruction fetch, two decode stages, execute, and write-back
and integrated the cache and x87 numeric unit.
[Intel i486 data sheet](https://bitsavers.trailing-edge.com/components/intel/80486/240440-002_i486_Microprocessor_Nov89.pdf)

This implementation starts with a pipelined real-address-mode integer
subset, a 32-byte prefetch queue, dedicated effective-address generation
and a four-entry posted-write buffer. The `intel_80486dx_cached` top
connects the pipeline to an 8 KiB unified write-through L1 and exposes a
word-transaction memory bus. The [486 transaction reference](../i486_reference/)
contains the earlier implementation and the historical software results
for that model.

From the repository root, run the pipeline and cache tests with Verilator, GNU
binutils and a C++ toolchain.

```sh
design/intel_80486dx/scripts/run_sim.sh
```

[Specification](spec/spec.md) · [Implementation plan](plans/implementation_plan.md)
 · [Test plan](plans/testplan.md) · [Verification report](report/final_report.md)
 · [Chip tracker #399](https://github.com/hevangel/ai_hw_engineer/issues/399)
