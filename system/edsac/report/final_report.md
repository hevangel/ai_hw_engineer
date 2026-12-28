# EDSAC first functional run

[Historical starting point](https://www.dcs.warwick.ac.uk/~edsac/Home.html) · [Program listing](https://github.com/nishio/EDSAC-on-browser/blob/b1a1c06db81dbce89a15cc6179f57529033b351f/square.txt)

```sh
system/edsac/scripts/run_all.sh --capture
system/_shared/early/check_rtl.sh edsac
```

The [initial image](../host/panel.json) reached stop at order 122 after 62,826 logical steps. The raw word at 77 was `0x4e20`. The test also reset the store and ran the tutorial variation.

Open Paper tape and change the second P100S (just before E95S) to P10S. Press Mount, then Run. The last line should read 10, 100 and 19. Reset restores the full tape.

The 31 [Initial Orders](https://github.com/nishio/EDSAC-on-browser/blob/b1a1c06db81dbce89a15cc6179f57529033b351f/initial_order.txt) read 348 frames in 3,392 orders. All 92 loaded words match the linked listing before execution. The test compares all 100 printed triples against n, n² and 2n−1 and repeats with a limit of ten. Teleprinter decoding handles the digits and spacing in that program only.

Icarus 12 executed the program. Verilator lint and Yosys coarse synthesis with structural checks cover the top module. Chromium exercised step, reset, run and deposit at 1280 and 390 pixel viewport widths across the browser test. The [capture](../assets/web-interface-waveform.jpg) shows the desktop run.

Initial Orders 1 and Squares. The reader accepts five-channel symbols. Short arithmetic, long transfer, shifts and printing run in RTL. No delay-line timing or general long arithmetic. No formal proof, gate mapping, hardware timing or complete system qualification is claimed.
