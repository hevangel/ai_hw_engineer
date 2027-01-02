# Ferranti Atlas · functional study

[Issue #522](https://github.com/hevangel/ai_engineer/issues/522) · [Reference](https://www.curation.cs.manchester.ac.uk/atlas/)

```sh
system/ferranti_atlas/scripts/run_all.sh --capture
system/_shared/early/check_rtl.sh ferranti_atlas
```

Icarus Verilog 12 stopped at order 8 after 1,050 steps with raw value `0xf` at location 12. The [Chilton program](https://www.chilton-computing.org.uk/acl/technology/atlas/p007.htm) stops at order 5 with B3 zero and B6 equal to 15 after 531 steps. The default panel inserts a store to word 522, a load into B3 and a store to word 12. That version stops at order 8 after two page transfers. A third test evicts and reloads both code and data across five transfers.

The B-lines are registers. The program uses B3 as a countdown, B6 as a running sum and B127 to repeat orders 2–4. The display shows decimal values. The maintenance editor takes hex words. The branch target follows the archive’s printed order numbers.

The [browser capture](../assets/web-interface-waveform.jpg) uses the default run. The test exercises step, reset, run, tutorial navigation and deposit across desktop and narrow layouts. Verilator lint and Yosys coarse synthesis with structural checks cover the top module. No formal verification or mapped hardware timing is claimed.

B-line subset with two core frames, four drum pages and alternating replacement. Control transfers use listing word numbers. Stop is direct. Floating point, supervisor and general extracodes remain unimplemented.
