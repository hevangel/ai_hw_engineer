# AMD Am29035 — Two-Bus RISC Microprocessor with 4-KB Instruction Cache

**First documented: 1991\* (*Evaluating and Programming the 29K RISC Family*, Section 1.5; datasheet Publication # `18150` Rev. A, August 1993; exact launch month unestablished).** Member of the Am29xxx series ([#161](https://github.com/hevangel/ai_hw_engineer/issues/161)).

## History and Significance

The AMD Am29035 is a two-bus 29K RISC processor pairing the Am29000 integer/MMU core with a 4-Kbyte, direct-mapped instruction cache (256 sets × 1 way × 4 words), programmable 16/32-bit data and 8/16/32-bit ROM bus sizing, Scalable Clocking, and IEEE 1149.1 JTAG boundary scan.

## Verification

```sh
sh design/amd_am29xxx/members/am29035/scripts/run_all.sh
```

## Documents

- [Specification and assumption ledger](spec/spec.md)
- [Manufacturer provenance](references/README.md)
- [Implementation plan](plans/implementation_plan.md) and [test plan](plans/testplan.md)
- [Verification results and final report](report/final_report.md)
