# IBM System/360 Model 195 (2195)

- **First introduced**: 1971
- **Primary reference**: IBM System/360 Model 195 Functional Characteristics (GA22-6952)
- **Tracking issue**: #403

## Overview

1971 ultimate System/360 flagship uniting the Model 85 High-Speed Buffer Storage cache (ibm_s360_cache) and the Model 91 Tomasulo out-of-order floating-point engine (ibm_s360_tomasulo_fp).

## Reused Chips and Subsystems

- `design/ibm_system360/src/ibm_s360_cpu.sv` & `ibm_s360_sys_chassis.sv`
- Peripherals (`design/ibm_system360/src/periph/`): 2540, 1403, 1052, 2311, 2400, 2702/2741
- `design/ibm_system360/src/ibm_s360_cache.sv` (High-Speed Buffer Storage)

- `design/ibm_system360/src/ibm_s360_tomasulo_fp.sv` (Tomasulo OOO FP Engine)

## Reproducible Verification

```sh
sh system/ibm_s360_model195/scripts/run_all.sh
```

## Web interface and waveform

A standalone browser front panel and waveform capture bridge are not yet implemented for `system/ibm_s360_model195`; interactive web console and FST waveform capture are currently provided in `system/ibm_s360_model30/host/`.

## Documentation

- [Specification](spec/spec.md)
- [Implementation Plan](plans/implementation_plan.md)
- [Test Plan](plans/testplan.md)
- [Final Report](report/final_report.md)
