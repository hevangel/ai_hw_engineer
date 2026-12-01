# 2026-11-29 — Am29510 SUB/ADD subtracted product from accumulator instead of accumulator from product

## What broke
On `design/amd_am29xxx/members/am29510/` (landed in #313, GitHub issue #183), when `ACC=1` and `SUB/ADD=1` (`sub_q == 1`), the accumulator update in `amd_am29510.sv` computed `acc_q35 - prod_r` instead of `prod_r - acc_q35`.

## External source comparison
Inspection against primary documentation in AMD's *1985 Bipolar Microprocessor Logic and Interface Data Book* (Am29510/L510, Publication # 03563B, pp. 7-28 and 7-29), corroborated by second-source datasheets TRW *TMC2010/TDC1010* (March 1984, p. 2-3) and IDT *IDT7210L* (p. 2), showed the opposite operand order:

- **AMD 03563B, p. 7-28 (`SUB/ADD` pin description):** "When High, the accumulator contents are subtracted from the multiplier product and the result written back into the accumulator."
- **AMD 03563B, p. 7-29 (Detailed Description):** "the previous accumulator value may be subtracted from the product and the result stored in the accumulator".
- **TRW TMC2010, p. 2-3:** "Note that the previous output is subtracted from the product, not the product from the previous output."

## Root cause
PR #313 relied on a one-page 1986 PRELIMINARY summary (`03563C`) plus the Logic Devices `LMA1010/2010` replacement sheet and copied the 12×12 `Am29509` subtraction pattern (`acc_q - prod_r`). That wrong assumption was replicated across all four verification layers: `spec/spec.md`, `src/amd_am29510.sv`, `formal/amd_am29510_props.sv`, and `scripts/generate_oracle.py` (`acc_op` and `verify_random`). In addition, `check_table()` used `(acc=60, prod=30) -> 30`, which did not distinguish sign inversion until negative values were checked.

## Fix and re-verification
- Updated `amd_am29510.sv`, `formal/amd_am29510_props.sv`, `spec/spec.md`, `README.md`, and `scripts/generate_oracle.py` (`acc_op`, `verify_random`, and `check_table`) to implement `prod_r - acc_q35` and cite AMD Publication # 03563B directly alongside `TMC2010`/`TDC1010` and `IDT7210L`.
- Added asymmetric checks in `check_table()` (`30 - 60 = -30 = 0x7FFFFFE2` and `10 - (-30) = +40`) so `acc - prod` is rejected immediately.
- Re-ran `sh design/amd_am29xxx/members/am29510/scripts/run_all.sh` inside `ai-hw-engineer:latest`.

## Prevention
- When an AMD Bipolar/DSP datasheet exists in full in the 1985 Bipolar Data Book (or compatible primary TRW/IDT sheets), verify asymmetric ALU/MAC operand ordering (`A - B` vs `B - A`) against the primary AMD pin descriptions rather than extrapolating from sibling parts (`Am29509` vs `Am29510`).
- `--check-table` unit guards for asymmetric operations (`SUB`) must always use non-zero asymmetric operands that flip sign or magnitude under operand reversal.
