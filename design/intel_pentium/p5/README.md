# Intel Pentium P5

[Issue #414](https://github.com/hevangel/ai_hw_engineer/issues/414) ·
[Family and sources](../README.md) · [Specification](spec/spec.md) ·
[Plan](plans/implementation_plan.md) · [Results](report/final_report.md)

The first block is a non-pipelined 64-bit code-read controller for the
original Pentium. It has no dependency on the 386 or 486 cores. No
instructions execute yet.

Run `./scripts/run_all.sh` here with Yosys, Verilator, Make and a C++
compiler. The checks cover only this block.
