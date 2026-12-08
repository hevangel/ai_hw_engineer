# IBM System/360 Model 195 (2195) System Specification

- **Target Machine**: IBM System/360 Model 195 (2195)
- **First Introduced**: 1971
- **Tracking Issue**: `hevangel/ai_hw_engineer` #403 (parent `hevangel/ai_engineer#379`)
- **Primary Reference**: IBM System/360 Model 195 Functional Characteristics (GA22-6952)

## Hardware Scope

1971 ultimate System/360 flagship uniting the Model 85 High-Speed Buffer Storage cache (ibm_s360_cache) and the Model 91 Tomasulo out-of-order floating-point engine (ibm_s360_tomasulo_fp).

- **Historical Core Storage**: 1 MiB to 4 MiB + 32 KiB Buffer Storage
- **RTL Simulation Core Storage**: 128 KiB + High-Speed Buffer Storage + Tomasulo OOO FP (bounded by the shared `ibm_s360_cpu` 64 × 2 KiB storage-key table)
- **Channel / Device Enable Mask**: `9'b1_1111_1111`
- **High-Speed Buffer Storage (`ibm_s360_cache`)**: `Enabled (64 lines, write-through)`
- **24-bit DAT & 8-Entry TLB (`ibm_s360_dat`)**: `Not present`
- **Tomasulo Out-of-Order FP Engine (`ibm_s360_tomasulo_fp`)**: `Integrated`

## Assumptions and Unsupported Behavior

- Implements the functional System/360 architectural contract and model-specific hardware subsystems rather than cycle-accurate TROS/CCROS microcode timing.
- Machine-check recovery and full-size multi-megabyte main storage are out of scope for the 128 KiB simulation configuration.
