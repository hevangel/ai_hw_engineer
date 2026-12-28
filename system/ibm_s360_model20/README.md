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

![Model 20 front panel after the demo and FST capture](assets/web-interface.jpg)

After launching the panel, choose **LOAD & RUN DEMO** and then
**CAPTURE 200 CYCLES (FST)**. This browser capture shows the resulting
registers and capture version. The waveform opens separately in Surfer.
Use **Tutorial** to explore this model’s architecture.

Launch the local web front panel, Verilator RTL backend, and FST waveform server:

```sh
sh system/ibm_s360_model20/scripts/run_system.sh
```

The server binds to `http://127.0.0.1:8320` (configurable via `MODEL20_PORT`), serves the interactive front panel (`host/web/`), exposes `/waveform.fst` for FST waveform capture (and `/surfer/?load_url=/waveform.fst` when Surfer is installed in `/opt/surfer/webapp`), and is verified end-to-end by `python3 system/ibm_s360_model20/scripts/test_backend.py`.
## Documentation

- [Specification](spec/spec.md)
- [Implementation Plan](plans/implementation_plan.md)
- [Test Plan](plans/testplan.md)
- [Final Report](report/final_report.md)
