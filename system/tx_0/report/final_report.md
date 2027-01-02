# MIT TX-0 · functional study

[Issue #517](https://github.com/hevangel/ai_engineer/issues/517) · [Reference](https://opensimh.org/simdocs/tx0_doc.html) · [Program source](https://bitsavers.trailing-edge.com/pdf/mit/tx-0/6M-4789-1_TX0_funcDescr.pdf#page=20)

```sh
system/tx_0/scripts/run_all.sh --capture
system/_shared/early/check_rtl.sh tx_0
```

Icarus Verilog 12 stopped at counter 6 after 164 steps with raw value `0x61` at location 12. The MIT input routine loads seven orders into empty locations 0–6. The test compares every order and all 24 plotted points. Doubling the increment produces 12 points. Corrupting the tape sum at 89 causes an early stop at octal 177772 without plotting. Chromium also aims the pen and checks the RTL hit flag.

MIT memorandum 6M-4789-1, printed pp. 18–19, gives the input routine at octal 177741–177777. Execution enters at 177744. Location 177756 changes as the routine stores successive words. The prepared R3C input at decimal 80–90 contains a block header, seven new plotting orders, a check word and a direct transfer. The plot itself is an original test. Locations 126–127 hold the simulated pen position and enable. Detection uses a six-unit tolerance per axis. The tape timing and physical phosphor are omitted.

The [browser capture](../assets/web-interface-waveform.jpg) uses the default run. The test exercises step, reset, run, tutorial navigation and deposit across desktop and narrow layouts. Verilator lint and Yosys coarse synthesis with structural checks cover the top module. No formal verification or mapped hardware timing is claimed.

1956 STO, ADD, TRN, OPR subset with 64K words. R3C consumes prepared 18-bit groups. DIS drives the scope. Pen detection is approximate and separate from the historical input routine. Other I/O and operate combinations are incomplete. The screen is an interpretation of the operating principle. The instrument layout and timing are approximate.
