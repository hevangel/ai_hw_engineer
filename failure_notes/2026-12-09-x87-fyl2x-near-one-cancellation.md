# 2026-12-09 — x87 core: FYL2X lost precision for arguments just below 1.0

**Design:** `design/intel_8087` (`intel_8087_trans.sv`, shared across 8087, 80287, and 80387).
**Found by:** Kahan's Paranoia (`paranoia.c` compiled for 16-bit 8086 + hardware 8087 via OpenWatcom `-bt=dos -0 -fpi87`) running on `system/ibm_pc_xt_5160` under unmodified PC DOS 2.00.

## What broke

Paranoia's test of `X^((X + 1) / (X - 1))` against `exp(2)` as `X -> 1` reported a defect:

```
DEFECT: Calculated 7.40087224474621941e+00 for
        (1 + (-1.11022302462515654e-16) ^ (-1.80143985094819840e+16);
        differs from correct value by 1.18161458155672250e-02 .
```

The exact double-precision value is `7.389056098930651`.

## Root cause

In `design/intel_8087/src/intel_8087_trans.sv`, `FYL2X` (`op_i == 1`) normalized the input significand `x_i` strictly into `[1, 2)` by setting `x = {1'b0, 15'h3fff, x_i[63:0]}` and `base_exp = exponent(x_i)`.

For `x_i = 1 - 2^-53` (exponent `-1`, `x_i[63:0] = 0xFFFFFFFFFFFFF000`), this mapped `x` to `2 - 2^-52` with `base_exp = -1`. The series computed `log2(2 - 2^-52) = 1 - 1.60e-16` in a 64-bit significand—discarding ~53 bits of precision near `1.0`—and then added `base_exp = -1`, leaving only ~11 bits of precision in `FYL2X(1 - 2^-53)`. Multiplying by `-2^54` and exponentiating amplified that cancellation into the `1.18e-2` error.

The existing `transcendental()` regression in `design/intel_8087/tb/test_8087.cpp` only sampled `FYL2X` at `1 + i/32` (`[1.03125, 1.375]`), which already had `base_exp = 0` and never tested values just below `1.0`.

## Fix and re-verification

- In `design/intel_8087/src/intel_8087_trans.sv`, `FYL2X` now reduces `x` to `[sqrt(2)/2, sqrt(2)]` using threshold `64'hb504f333f9de6484`: when `x_i[63:0] >= 64'hb504f333f9de6484`, `x` takes exponent `15'h3ffe` and `base_exp = e + 1` (so `x = 1 - 2^-53` stays at `base_exp = 0` and `(x - 1) / (x + 1)` preserves all 64 bits of precision).
- Added directed `FYL2X` tests in `design/intel_8087/tb/test_8087.cpp` at `1 - 2^-53` (with `y = -2^54`), `1 - 2^-30`, and `1 + 2^-52` against host `long double` (`4e-18` relative tolerance).
- Re-ran `design/intel_8087/scripts/run_lint.sh`, `run_sim.sh`, `run_synth.sh`, rebuilt `system/ibm_pc_xt_5160`, and re-ran Paranoia (`PARANOIA.OUT`: 0 failures, 0 serious defects, 0 defects, 0 flaws).

## Prevention

- Transcendental range reduction must keep `0` integer offset around fixed points (`1.0` for `log2`), and unit tests must sample both `1 - 2^-k` and `1 + 2^-k` near the cancellation boundary.
