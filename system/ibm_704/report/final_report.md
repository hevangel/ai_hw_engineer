# IBM 704 first functional run

[Historical starting point](https://sky-visions.com/ibm/ibm704_soft.shtml) · [Simulator opcode reference](https://github.com/simh/simh/blob/master/I7094/i7094_cpu.c)

```sh
system/ibm_704/scripts/run_all.sh --capture
system/_shared/early/check_rtl.sh ibm_704
```

The [initial image](../host/panel.json) reached stop at order 4 after 5 logical steps. The raw word at 13 was `0x2a`. The test also reset the store and ran the tutorial variation.

Put 1 at location 9 to select location 11 twice. The new total is 30.

This is an original teaching input. No period software or manual example has been validated.

Icarus 12 executed the program. Verilator lint and Yosys coarse synthesis with structural checks cover the top module. Chromium exercised step, reset, run and deposit at 1280 and 390 pixel viewport widths across the browser test. The [capture](../assets/web-interface-waveform.jpg) shows the desktop run.

Positive integer CLA, ADD, STO, LXA and HTR subset. Index tags combine by OR. No floating point, channels or traps yet. No formal proof, gate mapping, hardware timing or complete system qualification is claimed.
