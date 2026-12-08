# IBM System/360 Model 22 (2022E)

- **First introduced**: 1971
- **Primary reference**: IBM System/360 Model 22 Functional Characteristics (GA24-3542)
- **Tracking issue**: #391

## Overview

Entry-level 1971 cost-reduced System/360 (repackaged 2030 core) with 32 KiB core storage, Channel 0 multiplexer, and Selector Channel 1.

## Reused Chips and Subsystems

- `design/ibm_system360/src/ibm_s360_cpu.sv` & `ibm_s360_sys_chassis.sv`
- Peripherals (`design/ibm_system360/src/periph/`): 2540, 1403, 1052, 2311, 2400




## Reproducible Verification

```sh
sh system/ibm_s360_model22/scripts/run_all.sh
```

## Web interface and waveform

A standalone browser front panel and waveform capture bridge are not yet implemented for `system/ibm_s360_model22`; interactive web console and FST waveform capture are currently provided in `system/ibm_s360_model30/host/`.

## Documentation

- [Specification](spec/spec.md)
- [Implementation Plan](plans/implementation_plan.md)
- [Test Plan](plans/testplan.md)
- [Final Report](report/final_report.md)
