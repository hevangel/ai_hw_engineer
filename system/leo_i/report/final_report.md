# LEO I first functional run

[Historical starting point](https://www.computinghistory.org.uk/sec/46234/LEO-Archive-at-CCH/)

```sh
system/leo_i/scripts/run_all.sh --capture
system/_shared/early/check_rtl.sh leo_i
```

The [initial image](../host/panel.json) reached stop at order 4 after 5 logical steps. The raw word at 13 was `0x48`. The test also reset the store and ran the tutorial variation.

Put 10 at location 12. With 16 already packed there are 68 still to prepare.

This is an original teaching input. No period software or manual example has been validated.

Icarus 12 executed the program. Verilator lint and Yosys coarse synthesis with structural checks cover the top module. Chromium exercised step, reset, run and deposit at 1280 and 390 pixel viewport widths across the browser test. The [capture](../assets/web-interface-waveform.jpg) shows the desktop run.

EDSAC-style short order demonstration on 17-bit quantities. A S T U E G Z subset. No LEO instruction compatibility or concurrent I/O claimed. No formal proof, gate mapping, hardware timing or complete system qualification is claimed.
