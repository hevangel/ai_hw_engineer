# IBM 650 first functional run

[Historical starting point](https://opensimh.org/simdocs/i650_doc.html) · [Simulator opcode reference](https://github.com/simh/simh/blob/master/I650/i650_defs.h)

```sh
system/ibm_650/scripts/run_all.sh --capture
system/_shared/early/check_rtl.sh ibm_650
```

The [initial image](../host/panel.json) reached stop at order 21 after 122 logical steps. The raw word at 12 was `0x42`. The test also reset the store and ran the tutorial variation.

Put 6500010007 at 0 and copy 27 from 10 to 1. The head can now reach 7 just after reading 1. The same sum should take 72 steps instead of 122.

The test relocates the first operand to slot 1. Avoiding one extra rotation reduces the count from 122 to 72 while retaining the decimal answer 42. The scheduling demonstration uses original input. The second demonstration adapts a simulator example.

Icarus 12 executed the program. Verilator lint and Yosys coarse synthesis with structural checks cover the top module. Chromium exercised step, reset, run and deposit at 1280 and 390 pixel viewport widths across the browser test. The [capture](../assets/web-interface-waveform.jpg) shows the desktop run.

Two thousand ten-digit BCD words. Operations 00, 01, 10, 11, 15, 19, 20, 21, 44, 60, 65 and 71. Positive multiplication and two-word punch. Subtraction uses modular ten’s complement. No sign hardware, card transport timing or distributor. No formal proof, gate mapping, hardware timing or complete system qualification is claimed.

## SOAP regression

The second image halted at 1014 after 57,765 steps. The test compares all 100 ordered card pairs with Python integer evaluation of 2x² + 3x + 4. Repeating with the constant at 45 changed to 5 gives another 100 matching pairs. Chromium loaded the default example, checked the count and last result, and captured [card 100](../assets/soap.jpg). This checks the translated calculation rather than assembler compatibility.
