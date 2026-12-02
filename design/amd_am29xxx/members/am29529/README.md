# AMD Am29529 High-Speed Cosine Generator (LS Byte)

**First documented: 1985 (*Bipolar Microprocessor Logic and Interface
Data Book*, pp. 7-64..7-67, Order # `05404`).** Combinational 2,048 × 8
Q15 two's-complement function table generating `-cos(theta) LS byte [7:0]` for
$\theta = A \cdot \pi / 2048$ ($0 \le A < 2048$) with 3-input three-state
output gating (`E1#`, `E2`, `E3`). Parameterization of the shared RTL core
`amd_am29526` (`IS_COS=1, IS_LSB=1`). See [`am29526/spec/spec.md`](../am29526/spec/spec.md)
for the p. 7-67 header-swap datasheet erratum ledger.

- [Specification and assumptions](spec/spec.md)
- [Manufacturer provenance](../am29526/references/README.md)
- [Verification plan](plans/testplan.md)
- [Verification results](report/final_report.md)

Run verification:

```sh
sh design/amd_am29xxx/members/am29529/scripts/run_all.sh
```

Verified inside `ai-hw-engineer:latest`: transcription guard PASS,
`verilator --lint-only -Wall` PASS (0 warnings), SBY `bmc`/`prove`/`cover`
(`smtbmc z3`) PASS, exhaustive `16,384`-vector sweep (`18,432` checks,
0 failures), and Yosys 0.71 combinational synthesis (`1891` cells, `0` FFs, `0.95s`).

## Roadmap ownership

Chip member: [ai_hw_engineer#240](https://github.com/hevangel/ai_hw_engineer/issues/240);
series card [#126](https://github.com/hevangel/ai_hw_engineer/issues/126).
