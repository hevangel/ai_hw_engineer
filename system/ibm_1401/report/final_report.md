# IBM 1401 · functional study

[Issue #519](https://github.com/hevangel/ai_engineer/issues/519) · [Reference](https://ibm1401.computerhistory.org/) · [Program source](https://ibm-1401.info/80-80Lister.html)

```sh
system/ibm_1401/scripts/run_all.sh --capture
system/_shared/early/check_rtl.sh ibm_1401
```

Icarus Verilog 12 stopped at counter 361 after 1,127 steps with raw value `0x53` at location 1. The one-card program emits ALPHA, BETA and TOTAL records in order. Replacing the first character with C changes only the first printed line. Chromium also loads NORTH, SOUTH and WEST through the reader and compares the complete output.

The listing comes from the 2009 correspondence preserved on the IBM 1401 restoration site. It is a later program for the original machine. Only column one starts with a word mark. The program sets its own marks, copies the loop to 333–373 and clears storage in chained operations. It reads into 1–80 and writes from 201–332. The model reserves three input buffers starting at 100, 1100 and 2100. Input preserves marks and LCA copies them. The seven-bit storage format is mark plus six-bit [BCD](https://github.com/simh/simh/blob/5e8db0018aaae10be045bb7165a212cdc85d9ceb/I1401/i1401_dat.h). The printer trims trailing spaces.

The [browser capture](../assets/web-interface-waveform.jpg) uses the default run. The test exercises step, reset, run, tutorial navigation and deposit across desktop and narrow layouts. Verilator lint and Yosys coarse synthesis with structural checks cover the top module. No formal verification or mapped hardware timing is claimed.

Van Snyder’s one-card lister. SW, LCA, chained CS, read and write with branch. Fixed widths for the listed instruction forms. The host supplies the first card with its initial word mark. An empty hopper stops instead of waiting. No general decimal arithmetic. The screen is an interpretation of the operating principle. The instrument layout and timing are approximate.
