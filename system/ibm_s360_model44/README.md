# IBM System/360 Model 44 (2044G)

- **First introduced**: 1966
- **Primary reference**: IBM System/360 Model 44 Functional Characteristics (A22-6875)
- **Tracking issue**: #395

## Overview

1966 scientific and real-time data-acquisition System/360 with hardwired scientific floating-point execution, high-speed multiplexer/selector I/O, and PS/44-style workload focus.

## Reused Chips and Subsystems

- `design/ibm_system360/src/ibm_s360_cpu.sv` & `ibm_s360_sys_chassis.sv`
- Peripherals (`design/ibm_system360/src/periph/`): 2540, 1403, 1052, 2311, 2400




## Reproducible Verification

```sh
sh system/ibm_s360_model44/scripts/run_all.sh
```

## Web interface and waveform

A standalone browser front panel and waveform capture bridge are not yet implemented for `system/ibm_s360_model44`; interactive web console and FST waveform capture are currently provided in `system/ibm_s360_model30/host/`.

## Documentation

- [Specification](spec/spec.md)
- [Implementation Plan](plans/implementation_plan.md)
- [Test Plan](plans/testplan.md)
- [Final Report](report/final_report.md)
