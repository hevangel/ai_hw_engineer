# Bell Labs TRADIC · functional study

[Issue #516](https://github.com/hevangel/ai_engineer/issues/516) · [Reference](https://www.computerhistory.org/siliconengine/transistorized-computers-emerge/)

```sh
system/tradic/scripts/run_all.sh --capture
system/_shared/early/check_rtl.sh tradic
```

Icarus Verilog 12 stopped at counter 48 after 48 steps with raw value `0x15` at location 13. Three groups of 16 ticks produce 21, then 29 with the edited input. A fourth register receives the sum.

Each clock feeds a low-order accumulator bit and one input bit into a full adder. Register 10 is consumed first. After 16 pulses the accumulator is back in its original orientation. Carry out is discarded at each boundary. This demonstrates serial arithmetic only. The museum reference establishes the prototype history, not this invented datapath.

The [browser capture](../assets/web-interface-waveform.jpg) uses the default run. The test exercises step, reset, run, tutorial navigation and deposit across desktop and narrow layouts. Verilator lint and Yosys coarse synthesis with structural checks cover the top module. No formal verification or mapped hardware timing is claimed.

Illustrative 16-bit serial adder with a fixed control sequence, three input registers and an output latch. Register size, wiring and sample data are teaching choices. No original instruction decoder or flight equipment. The screen is an interpretation of the operating principle. The instrument layout and timing are approximate. This is an original exercise. No period program has been validated.
