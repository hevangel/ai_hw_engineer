# AMD Am29525 Dual 8-Deep Pipeline Register

**First documented: 1986 (*Array Processing and Digital Signal Processing
Handbook*, page 134, Publication # `07593A`, block diagram `BD006020`).**
Dual 8-deep (16 × 8-bit) or single 16-deep cascaded pipeline register exposing
all 16 registers (`A0..A7`, `B0..B7`) on its 16:1 combinational output
multiplexer (`S3..S0 -> OE# -> Y0..Y7`). Instantiates the shared parameterized
core `amd_am29524 #(.VARIANT_9525(1'b1))` from [am29524](../am29524/README.md).

- [Specification and variant delta](spec/spec.md)
- [Manufacturer provenance](../am29524/references/README.md)
- [Verification plan](plans/testplan.md)
- [Verification results](report/final_report.md)

Run verification:

```sh
sh design/amd_am29xxx/members/am29525/scripts/run_all.sh
```

Verified inside `ai-hw-engineer:latest`: transcription guard PASS,
`verilator --lint-only -Wall` PASS (0 warnings), SBY `bmc`/`prove`/`cover`
(`smtbmc z3`) PASS, 4,098 lockstep simulation vectors (`6,150` checks,
0 failures), and Yosys 0.71 synthesis (`425` cells, `128` FFs, `0.19s`).

## Roadmap ownership

Chip member: [ai_hw_engineer#236](https://github.com/hevangel/ai_hw_engineer/issues/236);
series card [#126](https://github.com/hevangel/ai_hw_engineer/issues/126).
