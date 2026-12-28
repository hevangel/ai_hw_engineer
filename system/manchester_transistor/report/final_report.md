# Manchester Transistor Computer · functional study

[Issue #515](https://github.com/hevangel/ai_engineer/issues/515) · [Reference](https://www.curation.cs.manchester.ac.uk/computer50/www.computer50.org/kgill/transistor/trans.html)

```sh
system/manchester_transistor/scripts/run_all.sh --capture
system/_shared/early/check_rtl.sh manchester_transistor
```

Icarus Verilog 12 stopped at counter 25 after 26 steps with raw value `0x2a` at location 24. The default image visits slots 0, 8, 9, 16, 17, 24 and 25, including data waits. It stops in 26 ticks. The second run changes 23 to 31 and stores 50.

The university account specifies one 64-word track on the prototype and four syllables per word. This exercise places the function in bits 43–33, operand in 32–22 and next order in 21–11. Only six address bits are connected. The last syllable is spare. No 1955 multiplier or B store is implied.

The [browser capture](../assets/web-interface-waveform.jpg) uses the default run. The test exercises step, reset, run, tutorial navigation and deposit across desktop and narrow layouts. Verilator lint and Yosys coarse synthesis with structural checks cover the top module. No formal verification or mapped hardware timing is claimed.

Prototype geometry. Four 11-bit syllables hold a teaching function, operand, next address and spare bits. Parallel load, add, subtract, store and stop only. No historical opcode or serial timing claim. The screen is an interpretation of the operating principle. The instrument layout and timing are approximate. This is an original exercise. No period program has been validated.
