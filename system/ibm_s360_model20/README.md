# IBM System/360 Model 20 (2020)

- **First introduced**: 1966 (announced November 1964)
- **Primary reference**: IBM System/360 Model 20 Functional Characteristics (A26-5847)
- **Tracking issue**: `#390`

## Overview

Smallest member of the IBM System/360 family, built around a dedicated 16-bit architectural subset (`R8..R15`, 16-bit addressing, 32-bit PSW, `BAS`/`BASR`, and integrated 2560 MFCM / 2203 printer I/O) rather than the full 32-bit System/360 ISA.

## Reused Chips

- `design/ibm_system360/src/ibm_s360_m20_cpu.sv`

## Reproducible Verification

```sh
sh system/ibm_s360_model20/scripts/run_all.sh
```

## Web interface and waveform

A standalone browser front panel and waveform capture bridge are not yet implemented for `system/ibm_s360_model20`; interactive web console and FST waveform capture are currently provided in `system/ibm_s360_model30/host/`.

## Documentation

- [Specification](spec/spec.md)
- [Implementation Plan](plans/implementation_plan.md)
- [Test Plan](plans/testplan.md)
- [Final Report](report/final_report.md)
