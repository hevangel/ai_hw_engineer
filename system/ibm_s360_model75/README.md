# IBM System/360 Model 75 (2075)

- **First introduced**: 1966
- **Primary reference**: IBM System/360 Model 75 Functional Characteristics (A22-6889)
- **Tracking issue**: #399

## Overview

1966 high-speed hardwired System/360 (famous for NASA Apollo RTCC and the University of Waterloo Red Room) with high-throughput scientific FP and multi-channel I/O.

## Reused Chips and Subsystems

- `design/ibm_system360/src/ibm_s360_cpu.sv` & `ibm_s360_sys_chassis.sv`
- Peripherals (`design/ibm_system360/src/periph/`): 2540, 1403, 1052, 2311, 2400, 2702/2741




## Reproducible Verification

```sh
sh system/ibm_s360_model75/scripts/run_all.sh
```

## Web interface and waveform

A standalone browser front panel and waveform capture bridge are not yet implemented for `system/ibm_s360_model75`; interactive web console and FST waveform capture are currently provided in `system/ibm_s360_model30/host/`.

## Documentation

- [Specification](spec/spec.md)
- [Implementation Plan](plans/implementation_plan.md)
- [Test Plan](plans/testplan.md)
- [Final Report](report/final_report.md)
