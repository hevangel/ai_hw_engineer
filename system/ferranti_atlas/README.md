# Ferranti Atlas (1962)

Manchester needed to run calculations larger than the available core memory. Atlas made the drum and core appear to be one store. Page transfers became a system responsibility.

[Issue #522](https://github.com/hevangel/ai_engineer/issues/522) · [Reference](https://www.curation.cs.manchester.ac.uk/atlas/)

## Web interface and waveform

![Ferranti Atlas after the example with sampled signals](assets/web-interface-waveform.jpg)

**Sum a countdown across two pages.** Step once to start fetching page 0 from the drum. Run to add 5 + 4 + 3 + 2 + 1 in B6. The loop uses B127 as the next instruction address. Our extra orders send 15 through page 1 and back to line 12 (hex F).

The capture shows the stop after 1,050 logical steps and the last 16 samples.

## Run

Install Python 3.10+ and Icarus Verilog 12, then run from the hardware repository root.

```sh
python3 system/ferranti_atlas/host/server.py
```

Open [the panel](http://127.0.0.1:8080/) and choose **Tutorial**. Press **Reset** and **Run** to reproduce the screenshot. No firmware is required. Pass `--port 8081` if another panel occupies 8080.

Reset and deposit 144180000006 at line 0 to start at six. Run for 21 (hex 15). To run the archive version instead, reset and copy 93c000000000 to line 5. Read B6 directly at stop.

The B-lines are registers. The program uses B3 as a countdown, B6 as a running sum and B127 to repeat orders 2–4. The display shows decimal values. The maintenance editor takes hex words. The branch target follows the archive’s printed order numbers.

## Verification and boundaries

The [Chilton program](https://www.chilton-computing.org.uk/acl/technology/atlas/p007.htm) stops at order 5 with B3 zero and B6 equal to 15 after 531 steps. The default panel inserts a store to word 522, a load into B3 and a store to word 12. That version stops at order 8 after two page transfers. A third test evicts and reloads both code and data across five transfers.

B-line subset with two core frames, four drum pages and alternating replacement. Control transfers use listing word numbers. Stop is direct. Floating point, supervisor and general extracodes remain unimplemented. The layout is interpretive and timing uses logical steps.

Run `system/ferranti_atlas/scripts/run_all.sh` for simulation. Add `--capture` with Chromium and Python Playwright installed to exercise the controls and refresh the image.

[SystemVerilog](src/system_top.sv) · [Specification](spec/spec.md) · [Implementation plan](plans/implementation_plan.md) · [Test plan](plans/testplan.md) · [Report](report/final_report.md) · [Shared host](../_shared/early/README.md)
