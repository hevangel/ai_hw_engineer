# IBM System/360 Model 40 (2040G) System Specification

- **Target Machine**: IBM System/360 Model 40 (2040G)
- **First Introduced**: 1965
- **Tracking Issue**: `hevangel/ai_hw_engineer` #394 (parent `hevangel/ai_engineer#379`)
- **Primary Reference**: IBM System/360 Model 40 Functional Characteristics (A22-6881)

## Hardware Scope

High-volume 1965 mid-range System/360 (IBM Hursley TROS microcode design) with 3 channels, dual 2311 disks, dual 2400 tapes, and 2702/2741 telecommunications.

- **Historical Core Storage**: 16 KiB to 256 KiB
- **RTL Simulation Core Storage**: 128 KiB (bounded by the shared `ibm_s360_cpu` 64 × 2 KiB storage-key table)
- **Channel / Device Enable Mask**: `9'b1_1111_1111`
- **High-Speed Buffer Storage (`ibm_s360_cache`)**: `Not present`
- **24-bit DAT & 8-Entry TLB (`ibm_s360_dat`)**: `Not present`
- **Tomasulo Out-of-Order FP Engine (`ibm_s360_tomasulo_fp`)**: `Not present`

## Assumptions and Unsupported Behavior

- Implements the functional System/360 architectural contract and model-specific hardware subsystems rather than cycle-accurate TROS/CCROS microcode timing.
- Machine-check recovery and full-size multi-megabyte main storage are out of scope for the 128 KiB simulation configuration.
