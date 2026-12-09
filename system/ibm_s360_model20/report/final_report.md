# Verification Report — IBM System/360 Model 20 (2020)

- **Date**: 2026-12-08
- **Toolchain**: `ai-hw-engineer:latest` (Verilator 5.054, Yosys 0.69)
- **Command**: `sh system/ibm_s360_model20/scripts/run_all.sh`

## Measured Results

| Gate | Result | Details |
|---|---|---|
| Verilator `-Wall` lint | **PASS** | 0 errors, 0 warnings |
| System simulation (`tb_ibm_s360_model20.sv`) | **PASS** | `10/10` checks passed — Authentic 16-bit Model 20 CPU (R8..R15, 32-bit PSW, BAS/BCR, 16 KiB core, integrated 2560 MFCM & 2203 printer, 2020 panel) |
| Yosys synthesis (`synth -run begin:fine`) | **PASS** | `951` cells, `Found and reported 0 problems.`, no latches inferred |

## Known Limitations

- Functional architectural RTL reconstruction; cycle-accurate TROS/CCROS microcode timing and machine-check recovery are not modeled.
- Standalone browser front panel and FST waveform bridge are not yet implemented for this model (available in `system/ibm_s360_model30/host/`).
