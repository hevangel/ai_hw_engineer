# Bell Labs TRADIC (1954)

Airborne equipment had strict power and weight limits. Bell Labs built the experimental TRADIC for the US Air Force. The 1954 prototype preceded the lighter airborne version.

[Issue #516](https://github.com/hevangel/ai_engineer/issues/516) · [Reference](https://www.computerhistory.org/siliconengine/transistorized-computers-emerge/)

## Web interface and waveform

![Bell Labs TRADIC after the example with sampled signals](assets/web-interface-waveform.jpg)

**Wire a serial calculation.** Lines 10, 11 and 12 hold readings of 7, 5 and 9. Rows 32–36 of the plugboard load, add twice, store and stop. Step 16 pulses to circulate one word, low bit first. Run to see 21 (hex 15) on line 13.

The capture shows the stop after 65 logical steps and the last 16 samples.

## Run

Install Python 3.10+ and Icarus Verilog 12, then run from the hardware repository root.

```sh
python3 system/tradic/host/server.py
```

Open [the panel](http://127.0.0.1:8080/) and choose **Tutorial**. Press **Reset** and **Run** to reproduce the screenshot. No firmware is required. Pass `--port 8081` if another panel occupies 8080.

Reset and deposit 30B at line 33 to replace ADD 11 with SUB 11. Run for 7 − 5 + 9 = 11 (hex B).

[Felker’s 1954 paper, p. 46](https://bitsavers.trailing-edge.com/pdf/afips/1954-12_%2306.pdf) documents the 18 electric delay lines, 13 toggle constants and plugboard. The panel shows the active row in amber. Add 32 to the Order counter to find its maintenance location. The six sockets on each row represent stop, load, add, subtract, store and jump on nonzero. This is a new exercise. No period program has been verified.

## Verification and boundaries

Four circulations of 16 pulses and one stop leave 21 on line 13. Changing row 33 to subtraction yields 11. The regression also counts down from three with a conditional branch, checks carry across the sign bit and rejects a store into a switch constant.

Phase One storage counts and serial addition follow Felker (1954), p. 46. Plugboard codes and the sample are reconstructed for teaching. No original program, multiply/divide or aircraft equipment. The layout is interpretive and timing uses logical steps.

Run `system/tradic/scripts/run_all.sh` for simulation. Add `--capture` with Chromium and Python Playwright installed to exercise the controls and refresh the image.

[SystemVerilog](src/system_top.sv) · [Specification](spec/spec.md) · [Implementation plan](plans/implementation_plan.md) · [Test plan](plans/testplan.md) · [Report](report/final_report.md) · [Shared host](../_shared/early/README.md)
