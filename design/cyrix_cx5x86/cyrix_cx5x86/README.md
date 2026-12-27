# Cyrix 5x86

**First introduced: 1995** ([Microprocessor Report, 10 July 1995](https://www.cecs.uci.edu/~papers/mpr/MPR/ARTICLES/090901.pdf)).

A 486-socket processor with a six-stage pipeline, branch prediction and a 16 KB
unified write-back cache. It mattered as an upgrade path: Pentium-style ideas on
an existing 486 motherboard. Member of the [5x86 family](../README.md),
[issue #413](https://github.com/hevangel/ai_hw_engineer/issues/413).

This model reproduces documented behaviour. It is not Cyrix's circuit design,
and no cycle, electrical or silicon equivalence is claimed.

| Block | Source |
| --- | --- |
| Device top | [cyrix_cx5x86.sv](src/cyrix_cx5x86.sv) |
| Pipeline | [intel_80486dx.sv](../../intel_80486dx/src/intel_80486dx.sv) with `CX5X86 = 1` |
| Branch target buffer and return stack | [cyrix_cx5x86_bpu.sv](src/cyrix_cx5x86_bpu.sv) |
| 48-byte instruction buffer | [cyrix_cx5x86_prefetch.sv](src/cyrix_cx5x86_prefetch.sv) |
| Write-back cache | [cyrix_cx5x86_l1.sv](src/cyrix_cx5x86_l1.sv) |
| Configuration registers | [cyrix_cx5x86_config.sv](src/cyrix_cx5x86_config.sv) |

- [Specification and assumptions](spec/spec.md)
- [Architecture notes from the sources](spec/architecture.md)
- [Implementation plan](plans/implementation_plan.md), [test plan](plans/testplan.md), [formal plan](plans/formal_plan.md)
- [Final report](report/final_report.md)

```bash
export LINUX12_BOOT_DISK=/path/to/slackware-3.0/bare
export LINUX12_ROOT_DISK=/path/to/slackware-3.0/color.gz
bash design/cyrix_cx5x86/cyrix_cx5x86/scripts/run_all.sh
```
