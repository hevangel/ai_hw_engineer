# AMD Am29517 16 x 16-bit parallel multiplier

**First documented: 1986 (ADVANCED INFORMATION chapter, 1986 Am29500
Family Handbook, page 132; final CMOS-family datasheet Publication #
09130 Rev B, February 1988).** The microprogrammed sibling of the
Am29516: the same 16 × 16-bit parallel multiplier datapath — two
17-bit input registers with registered XM/YM mode controls (two's
complement or unsigned; mixed operands give a two's-complement
product), FA format adjust (full 32-bit product or the left-shifted
31-bit two's-complement form), registered RND rounding of the MSP,
MSP/LSP output registers with FT feedthrough, the MSPSEL-multiplexed
three-state product port, and the LSP routed to the bidirectional Y
port under OEL — but clocked by a **single CLK** with three active-LOW
register enables: ENX (X data, X_M, RND), ENY (Y data, Y_M, RND), and
ENP (the entire product), for use in microprogrammed systems. A/–1
suffixes are speed grades; L suffixes are low-power.

The reconstruction uses the CMOS-family datasheet (Am29C516A/29C517A,
Publication # 09130 Rev B) as the functional contract of record — the
bipolar part's own datasheet is not in the bound sources, and the
family treats 29C derivatives as sharing the bipolar contract. The
datapath contract and its verification evidence are shared with the
[Am29516 sibling](../am29516/README.md); this member verifies the
single-clock enable structure with its own oracle, lockstep run, and
formal suite.

- [Specification and assumptions](spec/spec.md)
- [Manufacturer provenance](references/README.md)
- [Verification results](report/final_report.md)

Run from the repository toolchain:

```sh
sh design/amd_am29xxx/members/am29517/scripts/run_all.sh
```

The suite runs the transcription guard (multiply modes, FA/RND, ports,
and every enable class), lint, formal bmc/k-induction/cover
(structural-shadow commit contract with every enable class covered),
4,111 lockstep clock-state vectors independently verified against
exact integer arithmetic, then synthesis (4,597 cells with `-noabc`;
the documented die is ~7,300 gates).

## Roadmap ownership

Chip member: [ai_hw_engineer#234](https://github.com/hevangel/ai_hw_engineer/issues/234);
series card [#126](https://github.com/hevangel/ai_hw_engineer/issues/126).
