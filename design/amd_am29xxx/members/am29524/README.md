# AMD Am29524 Dual 7-Deep Pipeline Register

**First documented: 1986 (*Array Processing and Digital Signal Processing
Handbook*, page 134, Publication # `07593A`, block diagram `BD006030`).**
Dual 7-deep (14 × 8-bit) or single 14-deep cascaded pipeline register with
16:1 combinational output multiplexer (`S3..S0 -> A0..A6, Zero, B0..B6, D`)
and active-LOW three-state output enable (`OE# -> Y0..Y7`). Shares one
parameterized SystemVerilog core (`VARIANT_9525 = 0`) with its
[Am29525](../am29525/README.md) 8-deep sibling.

- [Specification and assumption ledger](spec/spec.md)
- [Manufacturer provenance](references/README.md)
- [Implementation plan](plans/implementation_plan.md)
- [Verification plan](plans/testplan.md)
- [Verification results](report/final_report.md)

Run verification:

```sh
sh design/amd_am29xxx/members/am29524/scripts/run_all.sh
```

Verified inside `ai-hw-engineer:latest`: transcription guard PASS,
`verilator --lint-only -Wall` PASS (0 warnings), SBY `bmc`/`prove`/`cover`
(`smtbmc z3`) PASS, 4,090 lockstep simulation vectors (`6,167` checks,
0 failures), and Yosys 0.71 synthesis (`393` cells, `112` FFs, `0.18s`).

## Roadmap ownership

Chip member: [ai_hw_engineer#235](https://github.com/hevangel/ai_hw_engineer/issues/235);
series card [#126](https://github.com/hevangel/ai_hw_engineer/issues/126).
