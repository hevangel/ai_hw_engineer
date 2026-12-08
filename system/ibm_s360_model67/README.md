# IBM System/360 Model 67 (2067)

- **First introduced**: 1966
- **Primary reference**: IBM System/360 Model 67 Functional Characteristics (GA27-2719)
- **Tracking issue**: #398

## Overview

1966 landmark timesharing System/360 introducing 24-bit Dynamic Address Translation (DAT), an 8-entry associative TLB (ibm_s360_dat), and 2702/2741 terminal timesharing for CP-67/MTS/TSS.

## Reused Chips and Subsystems

- `design/ibm_system360/src/ibm_s360_cpu.sv` & `ibm_s360_sys_chassis.sv`
- Peripherals (`design/ibm_system360/src/periph/`): 2540, 1403, 1052, 2311, 2400, 2702/2741

- `design/ibm_system360/src/ibm_s360_dat.sv` (24-bit DAT & 8-Entry TLB)


## Reproducible Verification

```sh
sh system/ibm_s360_model67/scripts/run_all.sh
```

## Web interface and waveform

A standalone browser front panel and waveform capture bridge are not yet implemented for `system/ibm_s360_model67`; interactive web console and FST waveform capture are currently provided in `system/ibm_s360_model30/host/`.

## Documentation

- [Specification](spec/spec.md)
- [Implementation Plan](plans/implementation_plan.md)
- [Test Plan](plans/testplan.md)
- [Final Report](report/final_report.md)
