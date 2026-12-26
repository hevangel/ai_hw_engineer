# Zuse Z3 first functional run

[Historical starting point](https://zuse.zib.de/z3)

```sh
system/zuse_z3/scripts/run_all.sh --capture
system/_shared/early/check_rtl.sh zuse_z3
```

The [initial image](../host/panel.json) reached stop at order 3 after 4 logical steps. The raw word at 10 was `0x6000`. The test also reset the store and ran the tutorial variation.

Put 0 at location 9 to supply 1.0 instead of 1.5. The result 2.5 is 5000 in hex.

This is an original teaching input. No period software or manual example has been validated.

Icarus 12 executed the program. Verilator lint and Yosys coarse synthesis with structural checks cover the top module. Chromium exercised step, reset, run and deposit at 1280 and 390 pixel viewport widths across the browser test. The [capture](../assets/web-interface-waveform.jpg) shows the desktop run.

Positive normal addition only. Separate teaching film orders 01 load, 02 add, FF end. Truncation, no exceptional values or relay timing. No formal proof, gate mapping, hardware timing or complete system qualification is claimed.
