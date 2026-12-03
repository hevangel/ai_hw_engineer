# AMD Am29040 — Two-Bus RISC Microprocessor with I/D Caches & Hardware Multiplier

**First documented: 1995\* (*Am29040 Data Sheet*, Publication # `18459` Rev. B Amendment `/0`, June 1995; exact launch month unestablished).** Member of the Am29xxx series ([#162](https://github.com/hevangel/ai_hw_engineer/issues/162)).

## History and Significance

The Am29040 extends the two-bus Am29030 architecture with a 4-Kbyte two-way set-associative data cache alongside the 8-Kbyte instruction cache and a hardware 32×32 integer multiplier (`MULTIPLY`/`MULTIPLU`/`MULTM`/`MULTMU`), delivering up to 66.8 VAX MIPS at 50 MHz while remaining pin- and bus-compatible with the Am29030/Am29035.

## Verification

```sh
sh design/amd_am29xxx/members/am29040/scripts/run_all.sh
```

## Documents

- [Specification and assumption ledger](spec/spec.md)
- [Manufacturer provenance](references/README.md)
- [Implementation plan](plans/implementation_plan.md) and [test plan](plans/testplan.md)
- [Verification results and final report](report/final_report.md)
