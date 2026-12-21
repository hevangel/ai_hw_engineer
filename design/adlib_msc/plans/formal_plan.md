# AdLib Music Synthesizer Card Formal Plan

Formal verification uses SymbiYosys (`formal/adlib_msc.sby`) with tasks `bmc`, `prove`, and `cover`.

## Assertions
1. **ISA OE isolation:** `d_oe_o` is `1` if and only if `!aen_i && (a_i[9:1] == 9'h1C4) && !ior_n_i`.
2. **DMA (`AEN=1`) suppression:** Whenever `aen_i == 1`, `d_oe_o == 0` and internal YM3812 chip select is deasserted.
3. **Reset propagation:** Asserting `reset_drv_i == 1` clears YM3812 `ym_irq_n_o` to `1` and `sample_valid_o` to `0`.
4. **OSC ÷4 divider:** `ym_osc_ce` pulses exactly once every 4 `osc_ce_i` cycles (never when `osc_ce_i == 0`).

## Covers (Non-Vacuity)
- Reach valid ISA status read at `388h` with `d_oe_o == 1`.
- Reach valid ISA data write at `389h`.
- Reach `sample_valid_o == 1` after ÷4 clock division.
