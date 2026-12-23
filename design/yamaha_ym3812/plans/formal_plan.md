# Yamaha YM3812 (OPL2) Formal Plan

Formal verification uses SymbiYosys (`formal/yamaha_ym3812.sby`) with tasks `bmc`, `prove`, and `cover`.

## Assertions
1. **Reset invariants:** Immediately after synchronous `rst_n == 0` or `ic_n_i == 0`, timer flags `FT1`/`FT2` are 0, `irq_n_o == 1`, `sample_o == 0`, `sample_valid_o == 0`.
2. **Data-bus output enable:** `d_oe_o == (!cs_n_i && !rd_n_i)`.
3. **Status / IRQ consistency:** `d_o[4:0] == 5'b00000` (when `a0_i == 0`), `d_o[7] == (d_o[6] || d_o[5])`, and `irq_n_o == !d_o[7]`.
4. **Timer mask safety:** When `MT1 == 1`, `FT1 == 0`; when `MT2 == 1`, `FT2 == 0`.
5. **Sample strobe cadence:** `sample_valid_o` only pulses on an `osc_ce_i` cycle when the 72-cycle slot/phase counter wraps.
6. **YM3014B exponent bounds:** `dac_exp_o <= 3'd7` and `dac_exp_o` / `dac_mant_o` match `sample_o` sign/range.

## Covers (Non-Vacuity)
- Reach Timer 1 overflow setting `FT1` and asserting `irq_n_o == 0`.
- Reach `IRQ_RST` clearing `irq_n_o` back to `1`.
- Reach `sample_valid_o == 1` with non-zero `sample_o`.
