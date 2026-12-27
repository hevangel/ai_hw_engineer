# IBM System/360 Model 25 (2025E) System Specification

- **Target Machine**: IBM System/360 Model 25 (2025E)
- **First Introduced**: 1968
- **Tracking Issue**: `hevangel/ai_hw_engineer` #392 (parent `hevangel/ai_engineer#379`)
- **Primary Reference**: IBM System/360 Model 25 Functional Characteristics (GA24-3510)

## Hardware Scope

1968 entry-level System/360 featuring writable control storage, integrated peripheral attachments, and up to 48 KiB core storage.

- **Historical Core Storage**: 16 KiB to 48 KiB
- **RTL Simulation Core Storage**: 48 KiB (bounded by the shared `ibm_s360_cpu` 64 × 2 KiB storage-key table)
- **Channel / Device Enable Mask**: `9'b0_0011_1111`
- **High-Speed Buffer Storage (`ibm_s360_cache`)**: `Not present`
- **24-bit DAT & 8-Entry TLB (`ibm_s360_dat`)**: `Not present`
- **Tomasulo Out-of-Order FP Engine (`ibm_s360_tomasulo_fp`)**: `Not present`

## Assumptions and Unsupported Behavior

- Implements the functional System/360 architectural contract and model-specific hardware subsystems rather than cycle-accurate TROS/CCROS microcode timing.
- Machine-check recovery and full-size multi-megabyte main storage are out of scope for the 128 KiB simulation configuration.
