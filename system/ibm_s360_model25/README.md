# IBM System/360 Model 25 (2025E)

- **First introduced**: 1968
- **Primary reference**: IBM System/360 Model 25 Functional Characteristics (GA24-3510)
- **Tracking issue**: #392

## Overview

1968 entry-level System/360 featuring writable control storage, integrated peripheral attachments, and up to 48 KiB core storage.

## Reused Chips and Subsystems

- `design/ibm_system360/src/ibm_s360_cpu.sv` & `ibm_s360_sys_chassis.sv`
- Peripherals (`design/ibm_system360/src/periph/`): 2540, 1403, 1052, 2311, 2400




## Reproducible Verification

```sh
sh system/ibm_s360_model25/scripts/run_all.sh
```

## Web interface and waveform

A standalone browser front panel and waveform capture bridge are not yet implemented for `system/ibm_s360_model25`; interactive web console and FST waveform capture are currently provided in `system/ibm_s360_model30/host/`.

## Documentation

- [Specification](spec/spec.md)
- [Implementation Plan](plans/implementation_plan.md)
- [Test Plan](plans/testplan.md)
- [Final Report](report/final_report.md)
