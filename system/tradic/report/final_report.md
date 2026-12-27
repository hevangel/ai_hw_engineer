# Bell Labs TRADIC · functional study

[Issue #516](https://github.com/hevangel/ai_engineer/issues/516) · [Reference](https://www.computerhistory.org/siliconengine/transistorized-computers-emerge/)

```sh
system/tradic/scripts/run_all.sh --capture
system/_shared/early/check_rtl.sh tradic
```

Icarus Verilog 12 stopped at order 4 after 65 steps with raw value `0x15` at location 13. Four circulations of 16 pulses and one stop leave 21 on line 13. Changing row 33 to subtraction yields 11. The regression also counts down from three with a conditional branch, checks carry across the sign bit and rejects a store into a switch constant.

[Felker’s 1954 paper, p. 46](https://bitsavers.trailing-edge.com/pdf/afips/1954-12_%2306.pdf) documents the 18 electric delay lines, 13 toggle constants and plugboard. The panel shows the active row in amber. Add 32 to the Order counter to find its maintenance location. The six sockets on each row represent stop, load, add, subtract, store and jump on nonzero. This is a new exercise. No period program has been verified.

The [browser capture](../assets/web-interface-waveform.jpg) uses the default run. The test exercises step, reset, run, tutorial navigation and deposit across desktop and narrow layouts. Verilator lint and Yosys coarse synthesis with structural checks cover the top module. No formal verification or mapped hardware timing is claimed.

Phase One storage counts and serial addition follow Felker (1954), p. 46. Plugboard codes and the sample are reconstructed for teaching. No original program, multiply/divide or aircraft equipment.
