# AMD Am29520 multilevel pipeline register

**First documented: 1986 (ADVANCED INFORMATION chapter, 1986 Am29500
Family Handbook, page 133, Order # 03569A).** One of the multilevel
pipeline register pair for Am29500-family array processors: four 8-bit
positive-edge-triggered registers operable as a dual 2-level pipeline
or a single 4-level push-only stack, with a two-bit instruction (I1,
I0) — I=0 performs the single-4-level push (A1←D, A2←A1, B1←A2,
B2←B1), I=1 and I=2 load the B and A pipeline first levels with the
first-level-to-second-level move that defines the Am29520 (the Am29521
sibling instead overwrites the first level), and I=3 holds all
registers. A two-bit register select (S1, S0) routes any of the four
registers to the 8-bit three-state Y port under OE. In the Am29500
reference architectures the part provides temporary address/data
storage alongside the Am29540 FFT address sequencer.

The reconstruction uses the Harris HSP9520/9521 datasheet (February
1994) as the functional contract of record — a pin-for-pin compatible
replacement whose Table 1 instruction-flow diagrams and Table 2
register-select table are the only complete instruction tables known
for this architecture — cross-checked against the AMD 1986 one-pager.

- [Specification and assumptions](spec/spec.md)
- [Manufacturer provenance](references/README.md)
- [Verification results](report/final_report.md)

Run from the repository toolchain:

```sh
sh design/amd_am29xxx/members/am29520/scripts/run_all.sh
```

The suite runs the transcription guard (every instruction row of
Table 1 with the move-vs-overwrite distinction, the Table 2 register
select, OE gating), lint, formal bmc/k-induction/cover (structural-
shadow commit contract), 3,037 lockstep clock-state vectors
independently verified against an integer shadow, then synthesis
(104 cells / 32 flops).

## Roadmap ownership

Chip member: [ai_hw_engineer#184](https://github.com/hevangel/ai_hw_engineer/issues/184);
series card [#126](https://github.com/hevangel/ai_hw_engineer/issues/126).
