# IBM System/360 Model 75 (2075) System Specification

- **Target Machine**: IBM System/360 Model 75 (2075)
- **First Introduced**: 1966
- **Tracking Issue**: `hevangel/ai_hw_engineer` #399 (parent `hevangel/ai_engineer#379`)
- **Primary Reference**: IBM System/360 Model 75 Functional Characteristics (A22-6889)

## Hardware Scope

1966 high-speed hardwired System/360 (famous for NASA Apollo RTCC and the University of Waterloo Red Room) with high-throughput scientific FP and multi-channel I/O.

- **Historical Core Storage**: 256 KiB to 1 MiB
- **RTL Simulation Core Storage**: 128 KiB (bounded by the shared `ibm_s360_cpu` 64 × 2 KiB storage-key table)
- **Channel / Device Enable Mask**: `9'b1_1111_1111`
- **High-Speed Buffer Storage (`ibm_s360_cache`)**: `Not present`
- **24-bit DAT & 8-Entry TLB (`ibm_s360_dat`)**: `Not present`
- **Tomasulo Out-of-Order FP Engine (`ibm_s360_tomasulo_fp`)**: `Not present`

## Assumptions and Unsupported Behavior

- Implements the functional System/360 architectural contract and model-specific hardware subsystems rather than cycle-accurate TROS/CCROS microcode timing.
- Machine-check recovery and full-size multi-megabyte main storage are out of scope for the 128 KiB simulation configuration.
