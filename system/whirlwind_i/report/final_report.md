# Whirlwind I first functional run

[Historical starting point](https://github.com/gfedorkow/Whirlwind-Instruction-Simulator) · [Program listing](https://github.com/gfedorkow/Whirlwind-Instruction-Simulator/blob/d4f9e50f2af2d03001f2cf56d3e76792e3f29458/Code-Samples/Summary-Report-20-Test-Programs/Ax-squared-plotter-demo.lst)

```sh
system/whirlwind_i/scripts/run_all.sh --capture
system/_shared/early/check_rtl.sh whirlwind_i
```

The [initial image](../host/panel.json) reached stop at order 44 after 9,980 logical steps. The raw word at 2 was `0x7f01`. The test also reset the store and ran the tutorial variation.

Deposit 400 at line 5 to quadruple the horizontal increment. Look for the wider gaps between dots. Reset restores the fine spacing.

The listing is an adaptation of the third-quarter 1949 report rather than a surviving production tape. The regression compares all 1,536 QD coordinates with signed integer products truncated after each multiply. With a fourfold increment it checks 384 points. The stop is a host exercise boundary implemented in RTL, not an original stop order.

Icarus 12 executed the program. Verilator lint and Yosys coarse synthesis with structural checks cover the top module. Chromium exercised step, reset, run and deposit at 1280 and 390 pixel viewport widths across the browser test. The [capture](../assets/web-interface-waveform.jpg) shows the desktop run.

Adaptation of the 1949 Summary Report, p. 37, via the simulator listing. Uses its added QH instruction, fixes the comparison at 6 to CA 51 and restores CA 49 from 53. The panel stops on the first positive addition overflow. Fraction products truncate. Only the orders in this exercise are implemented. No formal proof, gate mapping, hardware timing or complete system qualification is claimed.
