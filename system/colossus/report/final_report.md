# Colossus first functional run

[Historical starting point](https://www.tnmoc.org/rebuilding-colossus)

```sh
system/colossus/scripts/run_all.sh --capture
system/_shared/early/check_rtl.sh colossus
```

The [initial image](../host/panel.json) reached stop at order 12 after 13 logical steps. The raw word at 13 was `0xc`. The test also reset the store and ran the tutorial variation.

Put 20 at location 6. This is the end marker, so the reader should count six frames.

This is an original teaching input. No period software or manual example has been validated.

Icarus 12 executed the program. Verilator lint and Yosys coarse synthesis with structural checks cover the top module. Chromium exercised step, reset, run and deposit at 1280 and 390 pixel viewport widths across the browser test. The [capture](../assets/web-interface-waveform.jpg) shows the desktop run.

Exhibit of five-channel transport and frame counting only. Synthetic end marker 32. No cipher processing. No formal proof, gate mapping, hardware timing or complete system qualification is claimed.
