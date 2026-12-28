# IBM 701 first functional run

[Historical starting point](https://opensimh.org/simdocs/i701_doc.html) · [Simulator opcode reference](https://github.com/open-simh/simh/blob/master/I7000/i701_cpu.c)

```sh
system/ibm_701/scripts/run_all.sh --capture
system/_shared/early/check_rtl.sh ibm_701
```

The [initial image](../host/panel.json) reached stop at order 3 after 4 logical steps. The raw word at 12 was `0x2a`. The test also reset the store and ran the tutorial variation.

Put 20 at word 10. This is half-word address 20 in decimal. The new total is 47.

This is an original teaching input. No period software or manual example has been validated.

Icarus 12 executed the program. Verilator lint and Yosys coarse synthesis with structural checks cover the top module. Chromium exercised step, reset, run and deposit at 1280 and 390 pixel viewport widths across the browser test. The [capture](../assets/web-interface-waveform.jpg) shows the desktop run.

Positive full-word subset using 12-bit half-word addressing. No negative arithmetic, I/O or electrostatic refresh. No formal proof, gate mapping, hardware timing or complete system qualification is claimed.
