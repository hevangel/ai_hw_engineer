# Intel Pentium P5

[Issue #414](https://github.com/hevangel/ai_hw_engineer/issues/414) ·
[Family and sources](../README.md) · [Specification](spec/spec.md) ·
[Plan](plans/implementation_plan.md) · [Results](report/final_report.md)

[p5_fetch](src/p5_fetch.sv) starts at physical FFFFFFF0h after reset.
Its 8 KiB two-way code cache uses [p5_code_read](src/p5_code_read.sv)
for uncached reads and 32-byte line fills. The output is a byte stream
with backpressure and redirects. No instructions execute yet.

Run `./scripts/run_all.sh` here with Yosys, Verilator, Make and a C++
compiler. The design has no dependency on the 386 or 486 cores.
