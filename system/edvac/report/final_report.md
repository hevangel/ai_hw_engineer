# EDVAC first functional run

[Historical starting point](https://archives.upenn.edu/collections/finding-aid/upd8_4/)

```sh
system/edvac/scripts/run_all.sh --capture
system/_shared/early/check_rtl.sh edvac
```

The [initial image](../host/panel.json) reached stop at order 5 after 3 logical steps. The raw word at 13 was `0xc`. The test also reset the store and ran the tutorial variation.

Put F at location 10. After adding and removing 8 the answer should be 15.

This is an original teaching input. No period software or manual example has been validated.

Icarus 12 executed the program. Verilator lint and Yosys coarse synthesis with structural checks cover the top module. Chromium exercised step, reset, run and deposit at 1280 and 390 pixel viewport widths across the browser test. The [capture](../assets/web-interface-waveform.jpg) shows the desktop run.

44-bit teaching layout with four ten-bit addresses and a four-bit function. Add, subtract and stop only. Parallel store and modular integers. No formal proof, gate mapping, hardware timing or complete system qualification is claimed.
