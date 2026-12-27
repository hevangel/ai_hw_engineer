# 2026-12-09 — x87 core: projective infinity comparison raised IE instead of equal

**Design:** `design/intel_8087` (shared x87 controller; `VARIANT = 0` for 8087 and `VARIANT = 1` for 80287).
**Found by:** DOS 8087 detection test (`system/ibm_pc_xt_5160/tb/savage_8087.S`, `A2 PROJ INF`), checking the standard Intel 8087/80287 vs. 80387 projective/affine infinity probe (`FLD1; FLDZ; FDIVP; FLD ST(0); FCHS; FCOMPP`) against Intel 121586-001 (*The 8086 Family User's Manual, Numerics Supplement*, July 1980), page S-72 and Table S-27 (page S-73).

## What broke

When Infinity Control was projective (`IC = 0`, the `FINIT` default `0x03FF` on 8087 and 80287), comparing two infinities (`±∞` against `±∞`, including `+∞` against `-∞`) raised Invalid Operation (`IE = 1`) and returned `C3=1, C2=1, C0=1` (unordered / not comparable, `0x4500`).

Per Intel 121586-001 page S-72 ("infinity cannot be compared with any value except infinity") and Table S-27 (page S-73, "Compare"):
- Projective `±∞ : ±∞` compares **equal** (`A = B`, `C3=1, C2=0, C0=0` = `0x4000`, `IE = 0`).
- Projective `±∞ : ±Y`, `±∞ : ±0`, and `FTST ±∞` remain **not comparable** (`A ? B`, `C3=1, C2=1, C0=1` = `0x4500`, `IE = 1`).
- Affine (`IC = 1`) compares signed infinities (`-∞ < finite < +∞`, `IE = 0`).

Because real DOS 8087/287/387 detection code relies on `FCOMPP` of `+∞` vs `-∞` setting `ZF` (`C3 = 1, C2 = 0, C0 = 0`) to identify an 8087/80287, `savage_8087.S` failed at `A2 PROJ INF`.

## Root cause

In `design/intel_8087/src/intel_8087.sv`, `compare_value()` treated *any* infinity under `!cw_q[12]` as invalid (`!cw_q[12] && (fp_inf(st0) || fp_inf(other))`) without distinguishing whether both operands were infinity, and its equality branch did not group `+∞` and `-∞` together when `VARIANT != 2 && !cw_q[12]`.

The existing `design/intel_8087/tb/test_8087.cpp` checked projective vs. affine infinity only for `FADD` (`∞ + ∞`), never for `FCOM`/`FCOMPP`/`FTST`, and the host x87 differential oracle runs in modern affine-only mode.

## Fix and re-verification

- In `design/intel_8087/src/intel_8087.sv` (`compare_value()`):
  - Raise `flags[0]` (`IE`) for projective infinity only when `fp_inf(st0) ^ fp_inf(other)` (one infinity against a finite/zero operand, including `FTST ±∞`).
  - Set `next_sw[14]` (`C3 = 1`, equal) when `VARIANT != 2 && !cw_q[12] && fp_inf(st0) && fp_inf(other)` (with no NaN/invalid flags).
- Added five directed checks in `design/intel_8087/tb/test_8087.cpp` covering projective `-∞ == +∞`, projective `+∞ == +∞`, projective `+∞ vs 1.0`, projective `FTST +∞`, and affine `-∞ < +∞`.
- Re-ran `sh design/intel_8087/scripts/run_all.sh` (lint, formal, simulation, synthesis) and rebuilt + re-ran `system/ibm_pc_xt_5160/scripts/test_8087_savage.py` (`A2 PROJ INF PASS`, `SAVAGE87 PASS`).

## Prevention

- Compare/test unit suites for legacy x87 variants must cover all Table S-27 operand combinations (including `±∞ : ±∞`, `±∞ : finite`, and `FTST ±∞`) in both `IC = 0` and `IC = 1` modes rather than extrapolating projective behavior from `FADD` alone.
