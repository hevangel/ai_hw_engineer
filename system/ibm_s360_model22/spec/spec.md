# IBM System/360 Model 22 (2022E) System Specification

- **Target Machine**: IBM System/360 Model 22 (2022E)
- **First Introduced**: 1971
- **Tracking Issue**: `hevangel/ai_hw_engineer` #391 (parent `hevangel/ai_engineer#379`)
- **Primary Reference**: IBM System/360 Model 22 Functional Characteristics (GA24-3542)

## Hardware Scope

Entry-level 1971 cost-reduced System/360 (repackaged 2030 core) with 32 KiB core storage, Channel 0 multiplexer, and Selector Channel 1.

- **Historical Core Storage**: 24 KiB or 32 KiB
- **RTL Simulation Core Storage**: 32 KiB (bounded by the shared `ibm_s360_cpu` 64 × 2 KiB storage-key table)
- **Channel / Device Enable Mask**: `9'b0_0001_1111`
- **High-Speed Buffer Storage (`ibm_s360_cache`)**: `Not present`
- **24-bit DAT & 8-Entry TLB (`ibm_s360_dat`)**: `Not present`
- **Tomasulo Out-of-Order FP Engine (`ibm_s360_tomasulo_fp`)**: `Not present`

## Assumptions and Unsupported Behavior

- Implements the functional System/360 architectural contract and model-specific hardware subsystems rather than cycle-accurate TROS/CCROS microcode timing.
- Machine-check recovery and full-size multi-megabyte main storage are out of scope for the 128 KiB simulation configuration.
