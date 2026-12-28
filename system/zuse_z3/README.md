# Zuse Z3 (1941)

Engineers needed to repeat calculations for aircraft structures. The Z3 kept numbers in relays while a strip of perforated film supplied the operations. Changing a coefficient meant changing a number in memory. Changing the calculation meant punching a different strip.

[Issue #500](https://github.com/hevangel/ai_engineer/issues/500) · [Zuse archive](https://zuse.zib.de/z3) · [Rojas, 1997, pp. 7–8](https://ed-thelen.org/comp-hist/Zuse_Z1_and_Z3.pdf)

## Web interface and waveform

![Z3 showing the fourteen punched rows, the result 49 and the two register traces](assets/web-interface-waveform.jpg)

From the hardware repository root with Python 3.10+ and Icarus Verilog 12 on PATH, run

```sh
python3 system/zuse_z3/host/server.py
```

Open [the console](http://127.0.0.1:8080/) and choose **Tutorial**. Use `--port 8081` to run another panel alongside it.

## Read the film

Press **Reset** and **Step** twice. The first read fills R1 with 4, the second fills R2 with 2. The next row multiplies those numbers and frees R2. **Run** completes the polynomial. The final row transfers 49 to the display and releases R1.

| Film rows | Bytes | Calculation for x = 2 |
|---|---|---|
| 0–4 | C4 C5 48 C3 60 | 4 × 2 + 3 = 11 |
| 5–8 | C5 48 C2 60 | 11 × 2 + 2 = 24 |
| 9–12 | C5 48 C1 60 | 24 × 2 + 1 = 49 |
| 13 | 78 | Display and stop |

The strip follows the Horner example published by Raúl Rojas in 1997. The coefficients and input are our choices. This is a later reconstruction. We have no surviving 1941 film for this exercise.

**Try another program.** Open **Film editor**, enter `70 58 78` and press **Mount**. Run, enter 9 at the keyboard stop, then run again to see 3. The [specification](spec/spec.md) gives the complete byte table and memory map.

## Verification and boundaries

All nine instructions execute in [SystemVerilog](src/system_top.sv). Each step represents one row. The panel uses modern decimal conversion and a 62-row strip. The model truncates each arithmetic result to store precision and omits relay timing and overlap.

Run `system/zuse_z3/scripts/run_all.sh` for simulation. Add `--capture` with Python Playwright and Chromium installed to exercise the browser and refresh the screenshot.

[Implementation plan](plans/implementation_plan.md) · [Test plan](plans/testplan.md) · [Arithmetic tests](tb/film.py) · [Results](report/final_report.md) · [Shared host](../_shared/early/README.md)
