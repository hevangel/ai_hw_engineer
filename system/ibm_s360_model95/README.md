# IBM System/360 Model 95 (2095)

- **First introduced**: 1968
- **Primary reference**: IBM System/360 Model 91/95 Functional Characteristics (A22-6907)
- **Tracking issue**: #402

## Overview

1968 ultra-rare NASA Goddard Space Flight Center System/360 combining the Model 91 Tomasulo OOO floating-point architecture (ibm_s360_tomasulo_fp) with high-speed thin-film storage.

## Reused Chips and Subsystems

- `design/ibm_system360/src/ibm_s360_cpu.sv` & `ibm_s360_sys_chassis.sv`
- Peripherals (`design/ibm_system360/src/periph/`): 2540, 1403, 1052, 2311, 2400, 2702/2741


- `design/ibm_system360/src/ibm_s360_tomasulo_fp.sv` (Tomasulo OOO FP Engine)

## Reproducible Verification

```sh
sh system/ibm_s360_model95/scripts/run_all.sh
```

## Web interface and waveform

A standalone browser front panel and waveform capture bridge are not yet implemented for `system/ibm_s360_model95`; interactive web console and FST waveform capture are currently provided in `system/ibm_s360_model30/host/`.

## Documentation

- [Specification](spec/spec.md)
- [Implementation Plan](plans/implementation_plan.md)
- [Test Plan](plans/testplan.md)
- [Final Report](report/final_report.md)
