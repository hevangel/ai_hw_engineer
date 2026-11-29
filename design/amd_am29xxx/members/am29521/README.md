# AMD Am29521 multilevel pipeline register

**First documented: 1986 (ADVANCED INFORMATION chapter, 1986 Am29500
Family Handbook, page 133, Order # 03569A).** The overwrite sibling of
the [Am29520](../am29520/README.md) multilevel pipeline register pair:
the same four 8-bit positive-edge-triggered registers, dual 2-level /
single 4-level operation, two-bit instruction, and S1/S0-multiplexed
8-bit three-state output — but where the Am29520 moves the first-level
data to the second level when I=1/I=2 loads a first level (B1←D with
B2←B1; A1←D with A2←A1), the Am29521 simply overwrites the first level
and the second level holds. The 4-level push instruction (I=0) is
identical on both parts. In the Am29500 reference architectures the
pair provides temporary address/data storage alongside the Am29540 FFT
address sequencer.

The reconstruction uses the Harris HSP9520/9521 datasheet (February
1994) as the functional contract of record — a pin-for-pin compatible
replacement whose Table 1 '9521 column documents the overwrite
behavior — cross-checked against the AMD 1986 one-pager. The datapath
contract and its evidence are shared with the Am29520 sibling; this
member verifies the overwrite variant with its own oracle, lockstep
run, and formal suite.

- [Specification and assumptions](spec/spec.md)
- [Manufacturer provenance](../am29520/references/README.md)
- [Verification results](report/final_report.md)

Run from the repository toolchain:

```sh
sh design/amd_am29xxx/members/am29521/scripts/run_all.sh
```

The suite runs the transcription guard (every instruction row of
Table 1's '9521 column, the Table 2 register select, OE gating), lint,
formal bmc/k-induction/cover (structural-shadow commit contract with
the overwrite behavior covered), 3,037 lockstep clock-state vectors
independently verified against an integer shadow, then synthesis (104
cells / 32 flops).

## Roadmap ownership

Chip member: [ai_hw_engineer#185](https://github.com/hevangel/ai_hw_engineer/issues/185);
series card [#126](https://github.com/hevangel/ai_hw_engineer/issues/126).
