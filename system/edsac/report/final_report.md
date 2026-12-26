# EDSAC first functional run

[Historical starting point](https://www.dcs.warwick.ac.uk/~edsac/Home.html) · [Program listing](https://github.com/nishio/EDSAC-on-browser/blob/b1a1c06db81dbce89a15cc6179f57529033b351f/square.txt)

```sh
system/edsac/scripts/run_all.sh --capture
system/_shared/early/check_rtl.sh edsac
```

The [initial image](../host/panel.json) reached stop at order 122 after 59,434 logical steps. The raw word at 77 was `0x4e20`. The test also reset the store and ran the tutorial variation.

Put 14 at 82 to set the stopping comparison to 10 in doubled units. The paper should end at 10 and 100. Location 77 stores twice the square.

The image transcribes the linked Squares binary rows 31–122. Location 4 contains P1S left by the bootstrap. The test compares all 100 printed triples against n, n² and 2n−1 and repeats with a limit of ten. Teleprinter decoding handles the digits and spacing in that program only.

Icarus 12 executed the program. Verilator lint and Yosys coarse synthesis with structural checks cover the top module. Chromium exercised step, reset, run and deposit at 1280 and 390 pixel viewport widths across the browser test. The [capture](../assets/web-interface-waveform.jpg) shows the desktop run.

Preloaded Squares at 31 with constant P1S at 4. Short orders A S T U H V L R E G O Z, 71-bit accumulator. No Initial Orders loader, long arithmetic or delay timing. No formal proof, gate mapping, hardware timing or complete system qualification is claimed.
