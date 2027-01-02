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

![Model 95 front panel after the demo and FST capture](assets/web-interface.jpg)

After launching the panel, choose **LOAD & RUN CARD IPL (00C)** and then
**CAPTURE 200 CYCLES (FST)**. This browser capture shows the resulting
registers and capture version. The waveform opens separately in Surfer.
Use **Tutorial** to explore this model’s architecture.

Launch the local web front panel, Verilator RTL backend, and FST waveform server:

```sh
sh system/ibm_s360_model95/scripts/run_system.sh
```

The server binds to `http://127.0.0.1:8395` (configurable via `MODEL95_PORT`), serves the interactive front panel (`host/web/`), exposes `/waveform.fst` for FST waveform capture (and `/surfer/?load_url=/waveform.fst` when Surfer is installed in `/opt/surfer/webapp`), and is verified end-to-end by `python3 system/ibm_s360_model95/scripts/test_backend.py`.
## Documentation

- [Specification](spec/spec.md)
- [Implementation Plan](plans/implementation_plan.md)
- [Test Plan](plans/testplan.md)
- [Final Report](report/final_report.md)
