# Manchester Baby / SSEM first functional run

[Historical starting point](https://curation.cs.manchester.ac.uk/computer50/www.computer50.org/mark1/firstprog.html)

```sh
system/manchester_baby/scripts/run_all.sh --capture
system/_shared/early/check_rtl.sh manchester_baby
```

The [initial image](../host/panel.json) reached stop at order 13 after 146 logical steps. The raw word at 27 was `0x9`. The test also reset the store and ran the tutorial variation.

For 24, deposit FFFFFFE8 at 23 and 17 at 24. The largest proper factor should be 12. The listing follows Tootill’s revised notebook version. The first program was lost.

The University of Manchester reproduces the July 1948 notebook revision, including its extra restart instructions. The image encodes lines 1–19, uses relative jump 20 on line 8 and initializes 20–24 to −3, 1, 4, −18, 17. Line 27 held the largest proper factor for 3, 7, 16, 18, 24, 25 and 37. The extended test found 131,072 for 262,144 in 2,097,154 orders. Its oracle searches downward using integer remainder.

Icarus 12 executed the program. Verilator lint and Yosys coarse synthesis with structural checks cover the top module. Chromium exercised step, reset, run and deposit at 1280 and 390 pixel viewport widths across the browser test. The [capture](../assets/web-interface-waveform.jpg) shows the desktop run.

All seven operations including both subtract codes. CI advances before fetch. Parallel 32 × 32 store replaces serial regeneration. Tootill revision with smaller input. No formal proof, gate mapping, hardware timing or complete system qualification is claimed.
