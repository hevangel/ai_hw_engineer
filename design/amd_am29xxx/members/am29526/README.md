# AMD Am29526 High-Speed Sine Generator (MS Byte)

**First documented: 1985 (*Bipolar Microprocessor Logic and Interface
Data Book*, pp. 7-64..7-67, Order # `05404`).** Combinational 2,048 × 8
Q15 two's-complement function table generating `-sin(theta) MS byte [15:8]` for
$\theta = A \cdot \pi / 2048$ ($0 \le A < 2048$) with 3-input three-state
output gating (`E1#`, `E2`, `E3`). Parameterization of the shared RTL core
`amd_am29526` (`IS_COS=0, IS_LSB=0`). See [`am29526/spec/spec.md`](spec/spec.md)
for the p. 7-67 header-swap datasheet erratum ledger.

- [Specification and assumptions](spec/spec.md)
- [Manufacturer provenance](references/README.md)
- [Verification plan](plans/testplan.md)
- [Verification results](report/final_report.md)

Run verification:

```sh
sh design/amd_am29xxx/members/am29526/scripts/run_all.sh
```

Verified inside `ai-hw-engineer:latest`: transcription guard PASS,
`verilator --lint-only -Wall` PASS (0 warnings), SBY `bmc`/`prove`/`cover`
(`smtbmc z3`) PASS, exhaustive `16,384`-vector sweep (`18,432` checks,
0 failures), and Yosys 0.71 combinational synthesis (`604` cells, `0` FFs, `0.40s`).

## Roadmap ownership

Chip member: [ai_hw_engineer#237](https://github.com/hevangel/ai_hw_engineer/issues/237);
series card [#126](https://github.com/hevangel/ai_hw_engineer/issues/126).
