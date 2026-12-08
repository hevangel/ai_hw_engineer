# Verification Report — IBM System/360 Model 65 (2065)

- **Date**: 2026-12-08
- **Toolchain**: `ai-hw-engineer:latest` (Verilator 5.054, Yosys 0.69)
- **Command**: `sh system/ibm_s360_model65/scripts/run_all.sh`

## Measured Results

| Gate | Result | Details |
|---|---|---|
| Verilator `-Wall` lint | **PASS** | 0 errors, 0 warnings |
| System simulation (`tb_ibm_s360_model65.sv`) | **PASS** | `9/9` checks passed — 128 KiB sim core, 3 channels, card IPL (0x00C), fixed-point/FP, 1403 printer, 1052 console, 2702/2741 Enable+Write |
| Yosys synthesis (`synth -run begin:fine`) | **PASS** | `9,969` cells, `Found and reported 0 problems.`, no latches inferred |

## Known Limitations

- Functional architectural RTL reconstruction; cycle-accurate TROS/CCROS microcode timing and machine-check recovery are not modeled.
- Standalone browser front panel and FST waveform bridge are not yet implemented for this model (available in `system/ibm_s360_model30/host/`).
