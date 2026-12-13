# IBM System/360 Model 85 (2085) System Specification

- **Target Machine**: IBM System/360 Model 85 (2085)
- **First Introduced**: 1969
- **Tracking Issue**: `hevangel/ai_hw_engineer` #400 (parent `hevangel/ai_engineer#379`)
- **Primary Reference**: IBM System/360 Model 85 Functional Characteristics (A22-6916)

## Hardware Scope

1969 System/360 that pioneered the first commercial CPU cache ('High-Speed Buffer Storage', implemented via ibm_s360_cache) between the processor and main core storage.

- **Historical Core Storage**: 512 KiB to 4 MiB + 16-32 KiB Buffer Storage
- **RTL Simulation Core Storage**: 128 KiB + 64-line High-Speed Buffer Storage (bounded by the shared `ibm_s360_cpu` 64 × 2 KiB storage-key table)
- **Channel / Device Enable Mask**: `9'b1_1111_1111`
- **High-Speed Buffer Storage (`ibm_s360_cache`)**: `Enabled (64 lines, write-through)`
- **24-bit DAT & 8-Entry TLB (`ibm_s360_dat`)**: `Not present`
- **Tomasulo Out-of-Order FP Engine (`ibm_s360_tomasulo_fp`)**: `Not present`

## Assumptions and Unsupported Behavior

- Implements the functional System/360 architectural contract and model-specific hardware subsystems rather than cycle-accurate TROS/CCROS microcode timing.
- Machine-check recovery and full-size multi-megabyte main storage are out of scope for the 128 KiB simulation configuration.
