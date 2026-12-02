# AMD Am29509 12 x 12-bit multiplier/accumulator

**First documented: 1986 (ADVANCED INFORMATION chapter, 1986 Am29500
Family Handbook, page 131; final CMOS-family datasheet Publication #
04986 Rev E, January 1988).** The 12-bit member of the Am29500
signal-processing family: a high-speed 12 × 12 multiplier/accumulator.
The X and Y input registers accept 12-bit two's-complement or unsigned
operands (registered TC control); a third register stores TC, RND
(round the MSP by adding a 2^11-weight bit), ACC (accumulate), and
SUB/ADD — clocked whenever either input register is clocked. The 24-bit
product is zero-filled or sign-extended to the 27-bit
accumulator/output register (3-bit extended product XTP + 12-bit MSP +
12-bit LSP), whose four functions are LOAD, ADD, SUBTRACT, and PRELOAD
from the bidirectional 27-bit P port. The three output-port sections
have dual-function pins: active-LOW output enables in normal operation
and active-HIGH per-section preload enables during PREL (Table 1's
Q/Z/PL rows). The Am29C509 is the CMOS derivative; L509 the low-power
version.

The reconstruction uses the CMOS-family datasheet (Am29C509,
Publication # 04986 Rev E) as the functional contract of record — the
bipolar part's own datasheet is not in the bound sources, and the
family treats 29C derivatives as sharing the bipolar contract.

- [Specification and assumptions](spec/spec.md)
- [Manufacturer provenance](references/README.md)
- [Verification results](report/final_report.md)

Run from the repository toolchain:

```sh
sh design/amd_am29xxx/members/am29509/scripts/run_all.sh
```

The suite runs the transcription guard (multiply modes, rounding, all
four accumulator functions, the preload matrix, and the control-
register OR-gate subtlety), lint, formal bmc/k-induction/cover
(structural-shadow commit contract), 4,132 lockstep clock-state
vectors independently verified against exact integer arithmetic, then
synthesis (2,077 cells / 28 flops with `-noabc`).

## Roadmap ownership

Chip member: [ai_hw_engineer#232](https://github.com/hevangel/ai_hw_engineer/issues/232);
series card [#126](https://github.com/hevangel/ai_hw_engineer/issues/126).
