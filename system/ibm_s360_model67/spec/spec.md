# IBM System/360 Model 67 (2067) System Specification

- **Target Machine**: IBM System/360 Model 67 (2067)
- **First Introduced**: 1966
- **Tracking Issue**: `hevangel/ai_hw_engineer` #398 (parent `hevangel/ai_engineer#379`)
- **Primary Reference**: IBM System/360 Model 67 Functional Characteristics (GA27-2719)

## Hardware Scope

1966 landmark timesharing System/360 introducing 24-bit Dynamic Address Translation (DAT), an 8-entry associative TLB (ibm_s360_dat), and 2702/2741 terminal timesharing for CP-67/MTS/TSS.

- **Historical Core Storage**: 256 KiB to 1 MiB+ (virtual memory)
- **RTL Simulation Core Storage**: 128 KiB + 24-bit DAT/TLB (bounded by the shared `ibm_s360_cpu` 64 × 2 KiB storage-key table)
- **Channel / Device Enable Mask**: `9'b1_1111_1111`
- **High-Speed Buffer Storage (`ibm_s360_cache`)**: `Not present`
- **24-bit DAT & 8-Entry TLB (`ibm_s360_dat`)**: `Integrated`
- **Tomasulo Out-of-Order FP Engine (`ibm_s360_tomasulo_fp`)**: `Not present`

## Assumptions and Unsupported Behavior

- Implements the functional System/360 architectural contract and model-specific hardware subsystems rather than cycle-accurate TROS/CCROS microcode timing.
- Machine-check recovery and full-size multi-megabyte main storage are out of scope for the 128 KiB simulation configuration.
