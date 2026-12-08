# IBM System/360 Model 85 (2085)

- **First introduced**: 1969
- **Primary reference**: IBM System/360 Model 85 Functional Characteristics (A22-6916)
- **Tracking issue**: #400

## Overview

1969 System/360 that pioneered the first commercial CPU cache ('High-Speed Buffer Storage', implemented via ibm_s360_cache) between the processor and main core storage.

## Reused Chips and Subsystems

- `design/ibm_system360/src/ibm_s360_cpu.sv` & `ibm_s360_sys_chassis.sv`
- Peripherals (`design/ibm_system360/src/periph/`): 2540, 1403, 1052, 2311, 2400, 2702/2741
- `design/ibm_system360/src/ibm_s360_cache.sv` (High-Speed Buffer Storage)



## Reproducible Verification

```sh
sh system/ibm_s360_model85/scripts/run_all.sh
```

## Web interface and waveform

A standalone browser front panel and waveform capture bridge are not yet implemented for `system/ibm_s360_model85`; interactive web console and FST waveform capture are currently provided in `system/ibm_s360_model30/host/`.

## Documentation

- [Specification](spec/spec.md)
- [Implementation Plan](plans/implementation_plan.md)
- [Test Plan](plans/testplan.md)
- [Final Report](report/final_report.md)
