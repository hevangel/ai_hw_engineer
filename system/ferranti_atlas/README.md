# Ferranti Atlas (1962)

Manchester needed to run calculations larger than the available core memory. Atlas made the drum and core appear to be one store. Page transfers became a system responsibility.

[Issue #522](https://github.com/hevangel/ai_engineer/issues/522) · [Reference](https://www.curation.cs.manchester.ac.uk/atlas/)

## Web interface and waveform

![Ferranti Atlas after the example with sampled signals](assets/web-interface-waveform.jpg)

**Bring a page into core.** Read the two virtual pages. On a miss the model transfers 512 words into a core frame before retrying. A third read reuses the first page. The result is 12 + 7 + 12 at location 12.

The capture shows the stop after 1,030 logical steps and the last 16 samples. The trace records the low order bit before each step, two display bits after it and the stop signal.

## Run

Install Python 3.10+ and Icarus Verilog 12, then run from the hardware repository root.

```sh
python3 system/ferranti_atlas/host/server.py
```

Open [the panel](http://127.0.0.1:8080/) and choose **Tutorial**. Press **Reset** and **Run** to reproduce the screenshot. No firmware is required. Pass `--port 8081` if another panel occupies 8080.

Deposit 10 at line 10. The first value is read twice so the sum increases by eight to 39.

## Verification and boundaries

The controller takes two misses, transfers 1,024 words and hits on the third request. The test checks two transfers and 1,030 logical steps. Editing the first operand changes 31 to 39.

Teaching controller with two 512-word core frames and four backing pages. The exercise reads logical words 10, 522 and 10. No Atlas order decoder, replacement policy, supervisor or extracodes. The screen is an interpretation of the operating principle. The instrument layout and timing are approximate. This is an original exercise. No period program has been validated.

Run `system/ferranti_atlas/scripts/run_all.sh` for simulation. Add `--capture` with Chromium and Python Playwright installed to exercise the controls and refresh the image.

[SystemVerilog](src/system_top.sv) · [Specification](spec/spec.md) · [Implementation plan](plans/implementation_plan.md) · [Test plan](plans/testplan.md) · [Report](report/final_report.md) · [Shared host](../_shared/early/README.md)
