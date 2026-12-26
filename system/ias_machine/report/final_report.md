# IAS machine first functional run

[Historical starting point](https://www.ias.edu/ideas/electronic-computer-project)

```sh
system/ias_machine/scripts/run_all.sh --capture
system/_shared/early/check_rtl.sh ias_machine
```

The [initial image](../host/panel.json) reached stop at order 3 after 4 logical steps. The raw word at 12 was `0x2a`. The test also reset the store and ran the tutorial variation.

Reset and open Order editor. Keep word 0 and its left order. Change the right order to Divide, address 11. Press Write pair, then Run. Dividing 27 by 15 leaves quotient 1 in MQ and remainder 12 in AC. The next order stores that remainder at 12.

This is an original teaching input. No period software or manual example has been validated.

Icarus 12 executed the program. Verilator lint and Yosys coarse synthesis with structural checks cover the top module. Chromium exercised step, reset, run and deposit at 1280 and 390 pixel viewport widths across the browser test. The [capture](../assets/web-interface-waveform.jpg) shows the desktop run.

Textbook IAS format with 21 order types and a teaching stop. Signed two’s-complement integer arithmetic, no drum or historical timing. No formal proof, gate mapping, hardware timing or complete system qualification is claimed.

[Directed tests](../tb/orders.py) check signed results, both halves of products, quotients and remainders, conditional branches for negative, zero and positive inputs, exact fetch paths, address rewriting, buffered execution and faults. The browser exercise changes only the right order of word zero and checks AC and MQ.
