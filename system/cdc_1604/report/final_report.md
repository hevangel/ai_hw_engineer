# CDC 1604 · functional study

[Issue #521](https://github.com/hevangel/ai_engineer/issues/521) · [Reference](https://bitsavers.trailing-edge.com/pdf/cdc/1604/031a_1604_Computer_Vol_1_Description_and_Operation_196012.pdf)

```sh
system/cdc_1604/scripts/run_all.sh --capture
system/_shared/early/check_rtl.sh cdc_1604
```

Icarus Verilog 12 stopped at counter 4 after 5 steps with raw value `0x2a` at location 12. The first half loads B1 with 2. The second fetches 27 from address 10. Adding 15 and storing yields 42. Replacing 27 with 32 yields 47.

Control Data 031a, Computer Volume 1, Description and Operation, December 1960, section 1, Instruction Format and Address System and entries 12–15, 20, 50 and 76 octal. A six-bit function, three-bit designator and fifteen-bit address occupy each half. The upper half is fetched first. B0 is unmodified. The test uses B1 and positive values. An original exercise uses the documented order codes.

The [browser capture](../assets/web-interface-waveform.jpg) uses the default run. The test exercises step, reset, run, tutorial navigation and deposit across desktop and narrow layouts. Verilator lint and Yosys coarse synthesis with structural checks cover the top module. No formal verification or mapped hardware timing is claimed.

Manual-based ENI, LDA, LAC, ADD, SUB, STA and unconditional SLS subset. One’s complement. Stop freezes the order counter before the restart jump. No floating point, interrupts or peripheral channels. The screen is an interpretation of the operating principle. The instrument layout and timing are approximate. This is an original exercise. No period program has been validated.
