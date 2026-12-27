# Verification Report — IBM System/360 Model 67 (2067)

- **Date**: 2026-12-08
- **Toolchain**: `ai-hw-engineer:latest` (Verilator 5.054, Yosys 0.69)
- **Command**: `sh system/ibm_s360_model67/scripts/run_all.sh`

## Measured Results

| Gate | Result | Details |
|---|---|---|
| Verilator `-Wall` lint | **PASS** | 0 errors, 0 warnings |
| System simulation (`tb_ibm_s360_model67.sv`) | **PASS** | `12/12` checks passed — 128 KiB sim core, 24-bit DAT segment/page table walk + 0-cycle TLB hit + invalid-page fault (0x0011), 2702/2741 Enable+Write |
| Yosys synthesis (`synth -run begin:fine`) | **PASS** | `10,166` cells, `Found and reported 0 problems.`, no latches inferred |

## Known Limitations

- Functional architectural RTL reconstruction; cycle-accurate TROS/CCROS microcode timing and machine-check recovery are not modeled.
- Standalone browser front panel and FST waveform bridge are not yet implemented for this model (available in `system/ibm_s360_model30/host/`).
