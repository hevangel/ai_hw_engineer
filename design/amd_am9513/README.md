# AMD Am9513 and Am9513A System Timing Controllers

AMD's 1979 Designer's Guide lists planned availability for the **Am9513 in
1979**. The Am9513 puts five 16-bit programmable counters, an oscillator
scaler, a frequency output, and two alarm comparators on one chip. It can
generate waveforms, measure external events and keep time without servicing
each counter tick in software. AMD documents the later **Am9513A** separately
in its 1987 data book, including the added Mode X hardware save. That book
establishes availability by 1987. It does not establish the first ship date.

- [AMD 1979 Designer's Guide](https://bitsavers.trailing-edge.com/components/amd/_dataBooks/1979_AMD_The_Designers_Guide.pdf)
- [AMD 1980 MOS/LSI Data Book](https://bitsavers.trailing-edge.com/components/amd/_dataBooks/1980_AMD_MOS_LSI_Data_Book.pdf#page=329)
- [AMD 1987 MOS Microprocessors and Peripherals Data Book](https://bitsavers.trailing-edge.com/components/amd/_dataBooks/1987_AMD_MOS_Microprocessors_and_Peripherals_Data_Book.pdf#page=46)

The SystemVerilog model selects the original part with `REV_A=0` and the
A revision with `REV_A=1`. It models the digital behavior through a sampled
interface. Connect `f1` to the sampled oscillator signal. The split data bus
has one output enable per byte and each OUT pin has its own output enable.
See the specification for pin use, sample timing and reset assumptions.

In the repository EDA toolchain, run both revisions with:

```sh
sh design/amd_am9513/scripts/run_all.sh
sh design/amd_am9513/scripts/run_coverage.sh
```

- [Specification and assumption ledger](spec/spec.md)
- [Implementation plan](plans/implementation_plan.md)
- [Test plan](plans/testplan.md)
- [Formal plan](plans/formal_plan.md)
- [Verification report](report/final_report.md)
- [Escaped defect post-mortem](../../failure_notes/2026-12-04-amd-am9513-review.md)
