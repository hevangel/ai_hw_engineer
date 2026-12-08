# IBM System/360 Model 40 (2040G)

- **First introduced**: 1965
- **Primary reference**: IBM System/360 Model 40 Functional Characteristics (A22-6881)
- **Tracking issue**: #394

## Overview

High-volume 1965 mid-range System/360 (IBM Hursley TROS microcode design) with 3 channels, dual 2311 disks, dual 2400 tapes, and 2702/2741 telecommunications.

## Reused Chips and Subsystems

- `design/ibm_system360/src/ibm_s360_cpu.sv` & `ibm_s360_sys_chassis.sv`
- Peripherals (`design/ibm_system360/src/periph/`): 2540, 1403, 1052, 2311, 2400, 2702/2741




## Reproducible Verification

```sh
sh system/ibm_s360_model40/scripts/run_all.sh
```

## Web interface and waveform

A standalone browser front panel and waveform capture bridge are not yet implemented for `system/ibm_s360_model40`; interactive web console and FST waveform capture are currently provided in `system/ibm_s360_model30/host/`.

## Documentation

- [Specification](spec/spec.md)
- [Implementation Plan](plans/implementation_plan.md)
- [Test Plan](plans/testplan.md)
- [Final Report](report/final_report.md)
