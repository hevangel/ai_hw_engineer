# Yamaha YM3812 (OPL2) Verification Report

Canonical issue: `hevangel/ai_hw_engineer#509` (transferred from `hevangel/ai_engineer#124`).

## Reproduction Command

Run inside `hevangel/ai-hw-engineer:latest`:

```sh
sh design/yamaha_ym3812/scripts/run_all.sh
```

## Results Summary

| Gate | Tool & Version | Result | Key Evidence |
|---|---|---|---|
| Lint | Verilator 5.054 (`--lint-only -Wall`) | **PASS** | 0 warnings, 0 errors across `ym3812_tables_pkg.sv`, `ym3812_dac_enc.sv`, `yamaha_ym3812.sv` |
| Simulation | Verilator 5.054 + `tb_ym3812.cpp` | **PASS** | AdLib detection (`0x00 -> 0xC0`), Timer 1 (288 ΦM), Timer 2 (1152 ΦM), IRQ/mask; **2,200/2,200** samples exact vs `scripts/ym3812_oracle.py` (2,135 nonzero, range `[-18244, 32612]`); YM3014B mantissa/exponent exact |
| Formal | SymbiYosys + Yices (`bmc`, `prove`, `cover`) | **PASS** | `bmc` (depth 8), k-induction `prove` (depth 4), and `cover` (depth 10, all 3 cover points reached) passed |
| Synthesis | Yosys 0.71 (`synth -top yamaha_ym3812`) | **PASS** | 12,078 cells (1 submodule `ym3812_dac_enc`), 0 errors |

## Known Limitations & Boundaries

- **Analog boundary (`ASSUMPTION O6`):** The YM3014B sample-and-hold capacitor, external active low-pass reconstruction filter, volume potentiometer, and LM386 amplifier are analog stages outside digital RTL scope. Digital verification covers exact 16-bit PCM samples and YM3014B floating-point mantissa/exponent + serial framing (`MO`, `SH`, `SY`).
- **Bus wait-time (`ASSUMPTION O1`):** Rapid back-to-back CPU register writes are accepted without dropping data; physical YM3812 silicon requires 12 ΦM / 84 ΦM delays between writes.
- **LSI test register (`ASSUMPTION O2`):** `0x01[4:0]` is latched, but undocumented silicon test modes are not modeled.
- **Real-driver corpus:** Polyphonic FM, additive, feedback, AM/VIB, waveform-select, and 5-voice rhythm streams are verified against the clean-room manual oracle; future system integration (`system/ibm_pc_at_5170`) will validate authentic DOS music drivers (`.DRO`/`.IMF`/game soundtracks) through the AdLib ISA card.
