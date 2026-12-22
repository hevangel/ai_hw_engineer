# AdLib Music Synthesizer Card (1987) Verification Report

Related canonical issues: `hevangel/ai_engineer#137`, `hevangel/ai_hw_engineer#509`.

## Reproduction Command

Run inside `hevangel/ai-hw-engineer:latest`:

```sh
sh design/adlib_msc/scripts/run_all.sh
```

## Results Summary

| Gate | Tool & Version | Result | Key Evidence |
|---|---|---|---|
| Lint | Verilator 5.054 (`--lint-only -Wall`) | **PASS** | 0 warnings, 0 errors across `adlib_msc.sv` and `yamaha_ym3812` sources |
| Simulation | Verilator 5.054 + `tb_adlib_msc.cpp` | **PASS** | ISA address decode isolation (`388h`/`389h` only), `AEN=1` DMA suppression, DOS AdLib detection (`0x00 -> 0xC0` at 14.31818 MHz `OSC/4`), `RESET DRV` propagation, **2,200/2,200** ISA samples exact vs independent YM3812 oracle (2,135 nonzero) |
| Formal | SymbiYosys + Yices (`bmc`, `prove`, `cover`) | **PASS** | `bmc` (depth 8), k-induction `prove` (depth 4), and `cover` (depth 10, all 6 card + chip cover points reached) passed |
| Synthesis | Yosys 0.71 (`synth -top adlib_msc`) | **PASS** | 12,098 cells (1 submodule `yamaha_ym3812`), 0 errors |

## Known Limitations & Boundaries

- **Unconnected ISA IRQ (`ASSUMPTION A1`):** Faithful to the 1987 AdLib PCB, YM3812 `IRQ#` is not wired to any ISA IRQ line (`ym_irq_n_o` is provided for bench/board inspection only).
- **Analog output stage:** Reconstruction filter, volume thumbwheel, and LM386 power amplifier are outside digital RTL scope; `sample_o`/`sample_valid_o` (~49,716 Hz signed 16-bit PCM) and YM3014B `dac_mant_o`/`dac_exp_o`/`dac_mo_o`/`dac_sh_o`/`dac_sy_o` provide the digital handoff for browser WebAudio and FPGA I2S/DAC bridges.
- **System integration:** ISA slot ports match `ibm_ega` / `ibm_vga` conventions; plugging `adlib_msc` into `system/ibm_pc_at_5170` with authentic DOS AdLib software is tracked separately (`hevangel/ai_engineer#228`).
