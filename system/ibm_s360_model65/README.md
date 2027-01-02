# IBM System/360 Model 65 (2065)

- **First introduced**: 1965
- **Primary reference**: IBM System/360 Model 65 Functional Characteristics (A22-6884)
- **Tracking issue**: #397

## Overview

1965 large-scale enterprise System/360 workhorse with 64-bit internal datapath, interleaved core storage, 3 channels, and full commercial/scientific I/O.

## Reused Chips and Subsystems

- `design/ibm_system360/src/ibm_s360_cpu.sv` & `ibm_s360_sys_chassis.sv`
- Peripherals (`design/ibm_system360/src/periph/`): 2540, 1403, 1052, 2311, 2400, 2702/2741




## Reproducible Verification

```sh
sh system/ibm_s360_model65/scripts/run_all.sh
```

## Web interface and waveform

![Model 65 front panel after the demo and FST capture](assets/web-interface.jpg)

After launching the panel, choose **LOAD & RUN CARD IPL (00C)** and then
**CAPTURE 200 CYCLES (FST)**. This browser capture shows the resulting
registers and capture version. The waveform opens separately in Surfer.
Use **Tutorial** to explore this model’s architecture.

Launch the local web front panel, Verilator RTL backend, and FST waveform server:

```sh
sh system/ibm_s360_model65/scripts/run_system.sh
```

The server binds to `http://127.0.0.1:8365` (configurable via `MODEL65_PORT`), serves the interactive front panel (`host/web/`), exposes `/waveform.fst` for FST waveform capture (and `/surfer/?load_url=/waveform.fst` when Surfer is installed in `/opt/surfer/webapp`), and is verified end-to-end by `python3 system/ibm_s360_model65/scripts/test_backend.py`.
## Documentation

- [Specification](spec/spec.md)
- [Implementation Plan](plans/implementation_plan.md)
- [Test Plan](plans/testplan.md)
- [Final Report](report/final_report.md)
