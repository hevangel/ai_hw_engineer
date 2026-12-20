# AMD Am29337 16-bit bounds checker

**First documented: June 1987 (Publication # 08546 Rev B, in the 1988
Am29C300/29300 Data Book, pages 3-104..3-114).** The Am29337 compares a
16-bit signed or unsigned number against lower and upper limit
registers, flags out-of-bounds values (OOB = ¬(CO_L·CO_U) — high for
everything outside the L < D < U window, including the boundary
equalities), and cascades to 32 bits and beyond by chaining CO_L/CO_U
into the next slice's CI_L/CIU (Table 1: the carry relaxes the strict
comparison to non-strict, so lower-slice equalities propagate). The
most significant slice presents the overall outputs; its SIGNED input
selects the signed interpretation for the whole word while the low
slices compare magnitudes. Intended to trigger counters on in-range
values in DSP front ends.

The reconstruction implements the limit registers with active-HIGH
ENL/ENU load enables (per the WF023040 loading waveform), the
signed/unsigned comparators and the exact carry/region semantics
verified against rendered page images — see the spec ledger for the
prose/table OOB contradiction and the render-verified corrections.

- [Specification and assumptions](spec/spec.md)
- [Manufacturer provenance](references/README.md)
- [Verification results](report/final_report.md)

Run from the repository toolchain:

```sh
sh design/amd_am29xxx/members/am29337/scripts/run_all.sh
```

The suite runs the transcription guard (every Table 1/2 row, EN
behavior, and the Figure 1 two-slice cascade against true 32-bit
comparisons), lint, formal bmc/k-induction/cover (commit contract and
the combinational comparator contracts; region covers for every
Table 2 row, both polarities, boundary equalities), 31,032 lockstep
comparisons with register loads driven through the D bus, then
synthesis (220 cells / 32 flops; the documented die is 250 gates).
Electrical timing remains outside the contract.

## Roadmap ownership

Chip member: [ai_hw_engineer#173](https://github.com/hevangel/ai_hw_engineer/issues/173);
series card [#126](https://github.com/hevangel/ai_hw_engineer/issues/126).
