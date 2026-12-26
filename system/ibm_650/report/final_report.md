# IBM 650 first functional run

[Historical starting point](https://opensimh.org/simdocs/i650_doc.html) · [Simulator opcode reference](https://github.com/simh/simh/blob/master/I650/i650_defs.h)

```sh
system/ibm_650/scripts/run_all.sh --capture
system/_shared/early/check_rtl.sh ibm_650
```

The [initial image](../host/panel.json) reached stop at order 21 after 122 logical steps. The raw word at 12 was `0x42`. The test also reset the store and ran the tutorial variation.

Put 6500010007 at 0 and copy 27 from 10 to 1. The head can now reach 7 just after reading 1. The same sum should take 72 steps instead of 122.

The test relocates the first operand to slot 1. Avoiding one extra rotation reduces the count from 122 to 72 while retaining the decimal answer 42. This is an original teaching input. No period software or manual example has been validated.

Icarus 12 executed the program. Verilator lint and Yosys coarse synthesis with structural checks cover the top module. Chromium exercised step, reset, run and deposit at 1280 and 390 pixel viewport widths across the browser test. The [capture](../assets/web-interface-waveform.jpg) shows the desktop run.

Positive ten-digit decimal subset 65, 15, 20, 01. Logical 50-slot rotation for instruction and data access. No distributor or card unit. No formal proof, gate mapping, hardware timing or complete system qualification is claimed.
