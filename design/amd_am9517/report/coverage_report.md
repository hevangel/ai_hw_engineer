# Am9517 observed coverage

The complete flow passed on December 3, 2026. The xezim code-coverage run uses
the native seed-1 testbench (`REV_A=0`) and reports scope `tb_top.dut`:

| Metric | Covered / total | Percentage |
|---|---:|---:|
| Statement | 174 / 176 | 98.86% |
| Branch | 119 / 125 | 95.20% |
| Toggle | 296 / 304 | 97.37% |

These are tool-reported metrics for that scope, not proof of exhaustive historical
state coverage. The two uncovered statements under `REV_A=0` are:
- RTL line 346 (`demand_wait_edge_q[bus_channel] <= 1'b1;`), which is gated by
  `REV_A == 1'b1` and covered by `tb_top_a` and formal task `cover_a`.
- RTL line 374 (`default: state_q <= IDLE;`), the illegal-FSM recovery default,
  which the formal legal-state assertion excludes during supported operation.

Six branch alternatives and eight toggle bits (the four `REV_A=1`-only
`demand_wait_edge_q` bits) remain uncovered in the `REV_A=0` run; their absence
is retained in the results rather than silently excluded from the denominator.

UVM covers all four channels crossed with the three legal transfer types,
checks 144 DMA transfers and 216 register reads, and reports zero errors/fatals.
The native suite checks 351,063 expectations and 66,892 transfers for both
`REV_A=0` and `REV_A=1`, plus 19 directed checks in `tb_top_a`. Separate
original-software and actual cascade suites provide additional integration
evidence without inflating the native code-coverage numbers.

All 11 formal covers for `REV_A=0` (`cover`) and all 12 formal covers for
`REV_A=1` (`cover_a`, adding `demand_wait_edge_q != 4'b0000`) are reached within
depth 36, including all channels, verify service, READY wait, cascade, terminal
count/reload and memory-copy source/destination phases. BMC (depth 32) and
unbounded PDR pass for both `REV_A=0` and `REV_A=1`.

Run `scripts/run_coverage.sh` to regenerate `work/coverage/rtl.json` and its
summary. See the [validation report](final_report.md) for scope and diagnostics.
