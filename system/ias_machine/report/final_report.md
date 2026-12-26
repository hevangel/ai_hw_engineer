# IAS machine first functional run

[Historical starting point](https://www.ias.edu/ideas/electronic-computer-project)

```sh
system/ias_machine/scripts/run_all.sh --capture
system/_shared/early/check_rtl.sh ias_machine
```

The [initial image](../host/panel.json) reached stop at order 3 after 4 logical steps. The raw word at 12 was `0x2a`. The test also reset the store and ran the tutorial variation.

Put 19 at location 10. The new sum is 40. Order numbers count half-words.

This is an original teaching input. No period software or manual example has been validated.

Icarus 12 executed the program. Verilator lint and Yosys coarse synthesis with structural checks cover the top module. Chromium exercised step, reset, run and deposit at 1280 and 390 pixel viewport widths across the browser test. The [capture](../assets/web-interface-waveform.jpg) shows the desktop run.

Textbook IAS left then right order format. Load, add, subtract, store, jump and zero as teaching stop. Two’s complement subset without MQ or drum. No formal proof, gate mapping, hardware timing or complete system qualification is claimed.
