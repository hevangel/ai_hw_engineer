# IBM 650 (1953)

Punched-card offices needed affordable arithmetic. The next instruction had its own address so a programmer could choose a spot approaching the drum head.

[System issue #513](https://github.com/hevangel/ai_engineer/issues/513) · [Historical starting point](https://opensimh.org/simdocs/i650_doc.html) · [Simulator opcode reference](https://github.com/simh/simh/blob/master/I650/i650_defs.h)

## Web interface and waveform

![IBM 650 after the example with sampled signals](assets/web-interface-waveform.jpg)

**Schedule the drum.** Read an order as two digits for the operation and four each for data and next order. Follow slots 0, 7 and 14. Watch the head wait for data before the sum 42 goes to 12.

The screenshot shows the stop after 122 steps. The trace covers the last 16 steps. It samples the low order bit before each edge and the low two display bits and stop signal afterwards.

### Punch a polynomial table

![Final two-word card and last 16 drum steps](assets/soap.jpg)

Choose **Load SOAP example**, then **Run**. The model evaluates 2x² + 3x + 4 for x from 1 to 100. Open **Punched cards** to read the stack. The last card shows 100 and 20,304 after 57,765 logical steps. The panel magnifies the first twenty columns. In each column the row with a hole gives the digit.

This is a hand allocation of [SOAP example 1](https://github.com/simh/simh/blob/5e8db0018aaae10be045bb7165a212cdc85d9ceb/I650/sw/soap/soap_example_1_src.txt) from SIMH. The host loads its numeric orders directly. The SOAP assembler and a historical object deck are outside this test.

## Run

From the hardware repository root with Python 3.10+ and Icarus Verilog 12 on PATH, run

```sh
python3 system/ibm_650/host/server.py
```

Open [the console](http://127.0.0.1:8080/) and choose **Tutorial**. Press **Reset**, then **Run** to reproduce the screenshot. Use `--port 8081` to run another machine alongside it. The example is included and needs no ROM.

## Verification and boundaries

This is a first functional study in [SystemVerilog](src/system_top.sv) with no microprocessor model. The panel illustrates the operating principle. Its layout and timing are interpretive.

Two thousand ten-digit BCD words. Operations 00, 01, 10, 11, 15, 19, 20, 21, 44, 60, 65 and 71. Positive multiplication and two-word punch. Subtraction uses modular ten’s complement. No sign hardware, card transport timing or distributor.

The test relocates the first operand to slot 1. Avoiding one extra rotation reduces the count from 122 to 72 while retaining the decimal answer 42. The scheduling demonstration uses original input. The second demonstration adapts a simulator example.

Run `system/ibm_650/scripts/run_all.sh` for simulation. Add `--capture` with Python Playwright and Chromium installed to exercise the browser and refresh the screenshot.

[Specification](spec/spec.md) · [Implementation plan](plans/implementation_plan.md) · [Test plan](plans/testplan.md) · [Results](report/final_report.md) · [Common host](../_shared/early/README.md)
