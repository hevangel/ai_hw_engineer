# Harvard Mark I / IBM ASCC first functional run

[Historical starting point](https://chsi.harvard.edu/harvard-ibm-mark-1-manual)

```sh
system/harvard_mark_i/scripts/run_all.sh --capture
system/_shared/early/check_rtl.sh harvard_mark_i
```

The [initial image](../host/panel.json) reached stop at order 2 after 3 logical steps. The raw word at 67 was `0x500`. The test also reset the store and ran the tutorial variation.

Put 200 at location 65. Each group of four bits is one decimal digit. The new total is 575.

This is an original teaching input. No period software or manual example has been validated.

Icarus 12 executed the program. Verilator lint and Yosys coarse synthesis with structural checks cover the top module. Chromium exercised step, reset, run and deposit at 1280 and 390 pixel viewport widths across the browser test. The [capture](../assets/web-interface-waveform.jpg) shows the desktop run.

Unsigned 23-digit BCD counters. Compact teaching tape uses source, destination and control bytes. Control 1 adds, 2 copies, 0 ends. No multiplication or card peripherals. No formal proof, gate mapping, hardware timing or complete system qualification is claimed.
