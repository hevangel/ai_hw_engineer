# AMD-K5 implementation plan

Tracker: [#388](https://github.com/hevangel/ai_hw_engineer/issues/388).
Contract: [spec](../spec/spec.md).

The core is written from AMD's manuals. It shares no RTL with the 386, 486,
Am5x86 or P5 designs in this repository, because those execute in order and
the K5 does not.

## Modules

```
amd_k5              pins, BF decode, boundary scan, checker mode
├── k5_tap          IEEE 1149.1 port
└── k5_chip         core and bus clock domains
    ├── k5_core
    │   ├── k5_fetch / k5_predecode     instruction cache, prefetch lines, branch prediction
    │   ├── k5_decode / k5_fastpath     byte queue, four converters
    │   ├── k5_useq / k5_urom / k5_uentry   microcode
    │   ├── k5_rob                      renaming, dispatch, retirement
    │   ├── k5_rs × 5                   reservation stations
    │   ├── k5_alu × 2, k5_bru, k5_lsu
    │   ├── k5_fpu / k5_fround / k5_fprom
    │   ├── k5_dcache, k5_mem           data cache, TLBs, physical tags, page walks
    │   ├── k5_sreg, k5_act             control state, MSRs, special cycles
    │   └── k5_bist
    └── k5_biu                          bus unit
```

`k5_urom`, `k5_uentry` and `k5_uaddr_pkg` are generated from `ucode/` by
`scripts/k5_uasm.py`; `k5_fprom` by `scripts/k5_fprom.py`. `run_lint.sh` fails
if they are out of date.

## Decisions

| Decision | Reason |
| --- | --- |
| One RTL with `MODEL` | The members differ in identification, ratio, write allocate, one pin and test formats |
| Physical registers in the reorder buffer | TRM sec. 2.3 |
| x87 on two result buses with 82-bit values split in halves | TRM: the FPU works on pairs of 41-bit ROP halves |
| Transcendentals in microcode over the adder and multiplier | SDG timing shows ROP sequences |
| Loads speculate only within TLB and cache | Side effects of device reads |
| Table walks always read memory | Pentium-compatible snooping of page tables |
| Related clocks with a clock enable at each CLK edge | Every ratio, 1.75 included, without synchronizers |

## Phases

| Phase | Status |
| --- | --- |
| Integer core and microcode | Done |
| x87 and transcendentals | Done |
| MMU, caches, bus unit | Done |
| SMM, debug, clock control, MSRs | Done |
| BIST, TAP, checker mode, array access | Done |
| Models 0 to 3 | Done |
| Real software | See the [report](../report/final_report.md) |
