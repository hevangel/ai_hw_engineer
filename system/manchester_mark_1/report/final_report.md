# Manchester Mark 1 first functional run

[Historical starting point](https://curation.cs.manchester.ac.uk/computer50/www.computer50.org/mark1/MM1.html)

```sh
system/manchester_mark_1/scripts/run_all.sh --capture
system/_shared/early/check_rtl.sh manchester_mark_1
```

The [initial image](../host/panel.json) reached stop at order 3 after 4 logical steps. The raw word at 13 was `0x25`. The test also reset the store and ran the tutorial variation.

Put 29 at location 12. The selected table entry now contributes 41.

This is an original teaching input. No period software or manual example has been validated.

Icarus 12 executed the program. Verilator lint and Yosys coarse synthesis with structural checks cover the top module. Chromium exercised step, reset, run and deposit at 1280 and 390 pixel viewport widths across the browser test. The [capture](../assets/web-interface-waveform.jpg) shows the desktop run.

Teaching 20-bit halves with opcode, modifier flag and ten-bit address. Set B, add, store and stop only. One modifier, no drum. No formal proof, gate mapping, hardware timing or complete system qualification is claimed.
