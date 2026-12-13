# IBM System/360 Model 44 (2044G) System Specification

- **Target Machine**: IBM System/360 Model 44 (2044G)
- **First Introduced**: 1966
- **Tracking Issue**: `hevangel/ai_hw_engineer` #395 (parent `hevangel/ai_engineer#379`)
- **Primary Reference**: IBM System/360 Model 44 Functional Characteristics (A22-6875)

## Hardware Scope

1966 scientific and real-time data-acquisition System/360 with hardwired scientific floating-point execution, high-speed multiplexer/selector I/O, and PS/44-style workload focus.

- **Historical Core Storage**: 32 KiB to 256 KiB
- **RTL Simulation Core Storage**: 128 KiB (bounded by the shared `ibm_s360_cpu` 64 × 2 KiB storage-key table)
- **Channel / Device Enable Mask**: `9'b0_0111_1111`
- **High-Speed Buffer Storage (`ibm_s360_cache`)**: `Not present`
- **24-bit DAT & 8-Entry TLB (`ibm_s360_dat`)**: `Not present`
- **Tomasulo Out-of-Order FP Engine (`ibm_s360_tomasulo_fp`)**: `Not present`

## Assumptions and Unsupported Behavior

- Implements the functional System/360 architectural contract and model-specific hardware subsystems rather than cycle-accurate TROS/CCROS microcode timing.
- Machine-check recovery and full-size multi-megabyte main storage are out of scope for the 128 KiB simulation configuration.
