# IBM System/360 Model 91 (2091) System Specification

- **Target Machine**: IBM System/360 Model 91 (2091)
- **First Introduced**: 1967
- **Tracking Issue**: `hevangel/ai_hw_engineer` #401 (parent `hevangel/ai_engineer#379`)
- **Primary Reference**: IBM System/360 Model 91 Functional Characteristics (A22-6907) & IBM J. Res. Dev. Jan 1967

## Hardware Scope

1967 supercomputer System/360 that introduced Robert Tomasulo's dynamic out-of-order floating-point execution algorithm (reservation stations, register renaming, Common Data Bus via ibm_s360_tomasulo_fp).

- **Historical Core Storage**: 2 MiB to 4 MiB interleaved
- **RTL Simulation Core Storage**: 128 KiB + Tomasulo OOO FP Unit (bounded by the shared `ibm_s360_cpu` 64 × 2 KiB storage-key table)
- **Channel / Device Enable Mask**: `9'b1_1111_1111`
- **High-Speed Buffer Storage (`ibm_s360_cache`)**: `Not present`
- **24-bit DAT & 8-Entry TLB (`ibm_s360_dat`)**: `Not present`
- **Tomasulo Out-of-Order FP Engine (`ibm_s360_tomasulo_fp`)**: `Integrated`

## Assumptions and Unsupported Behavior

- Implements the functional System/360 architectural contract and model-specific hardware subsystems rather than cycle-accurate TROS/CCROS microcode timing.
- Machine-check recovery and full-size multi-megabyte main storage are out of scope for the 128 KiB simulation configuration.
