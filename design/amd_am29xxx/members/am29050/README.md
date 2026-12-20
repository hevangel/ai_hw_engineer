# AMD Am29050 — 3-Bus RISC Microprocessor with On-Chip FPU

**First documented: 1991\* (*Am29050 User's Manual*, 1991; primary datasheet Publication # `15039` Rev. B Amendment `/0`, December 1994; exact commercial introduction month unestablished).** Member of the Am29xxx series ([#163](https://github.com/hevangel/ai_hw_engineer/issues/163)).

## History and Significance

The Am29050 is AMD's high-performance three-bus 29K processor integrating an IEEE-754 single/double-precision floating-point unit (including 4×64-bit MAC accumulators), a doubled 1-Kbyte Branch Target Cache, two Region Mapping Units (`RMA0`/`RMC0`, `RMA1`/`RMC1`), Monitor Mode (`RSN`, `SPC0..2`), two hardware instruction breakpoints (`IBA0..1`, `IBC0..1`), and a Condition Code Accumulator (`gr2`/`gr3`) in a 169-lead PGA pin-compatible with the Am29000.

## Architecture and Implementation

- [`src/amd_am29050_fpu.sv`](src/amd_am29050_fpu.sv) — IEEE-754 SP/DP FPU with 4×64-bit accumulators and iterative restoring `FDIV`/`DDIV`/`SQRT`.
- [`src/amd_am29050_btc.sv`](src/amd_am29050_btc.sv) — 1-Kbyte (2-way × 32 × 4-word) Branch Target Cache.
- [`src/amd_am29050.sv`](src/amd_am29050.sv) — Am29050 top-level core reusing [`amd_am29000_alu`](../am29000/src/amd_am29000_alu.sv) and [`amd_am29000_mmu`](../am29000/src/amd_am29000_mmu.sv).

## Verification

```sh
sh design/amd_am29xxx/members/am29050/scripts/run_all.sh
```

## Documents

- [Specification and assumption ledger](spec/spec.md)
- [Manufacturer provenance](references/README.md)
- [Implementation plan](plans/implementation_plan.md) and [test plan](plans/testplan.md)
- [Verification results and final report](report/final_report.md)
