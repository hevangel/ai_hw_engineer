# UNIVAC I first functional run

[Historical starting point](https://emulators.org/emulator/univac-1/)

```sh
system/univac_i/scripts/run_all.sh --capture
system/_shared/early/check_rtl.sh univac_i
```

The [initial image](../host/panel.json) reached stop at order 3 after 4 logical steps. The raw word at 12 was `0x2125`. The test also reset the store and ran the tutorial variation.

Put 1000 at location 10. The digits represent decimal 1000 and the total is 1875.

This is an original teaching input. No period software or manual example has been validated.

Icarus 12 executed the program. Verilator lint and Yosys coarse synthesis with structural checks cover the top module. Chromium exercised step, reset, run and deposit at 1280 and 390 pixel viewport widths across the browser test. The [capture](../assets/web-interface-waveform.jpg) shows the desktop run.

Positive numeric records only. Twelve BCD digits, compact teaching orders for read, add, write and stop. No character conversion or block buffering. No formal proof, gate mapping, hardware timing or complete system qualification is claimed.
