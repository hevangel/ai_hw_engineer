# IBM 7090 · functional study

[Issue #520](https://github.com/hevangel/ai_engineer/issues/520) · [Reference](https://opensimh.org/simdocs/i7090_doc.html) · [Program source](https://bitsavers.trailing-edge.com/pdf/ibm/7090/22-6528-4_7090Manual.pdf#page=111)

```sh
system/ibm_7090/scripts/run_all.sh --capture
system/_shared/early/check_rtl.sh ibm_7090
```

Icarus Verilog 12 stopped at counter 105 after 604 steps with raw value `0xb05e` at location 1000. The loop reads addresses 700 through 999, storing 45,150 at 1000. The shorter case reads 997 through 999, storing 897 in ten steps. The oracle uses integer sums and checks the final fetch sequence.

IBM 7090 Data Processing System reference manual A22-6528-4, March 1962, p. 111, Figure 94. The five SHARE orders at decimal 100–104 are AXT 300,1 then CLM, ACL 1000,1, TIX 102,1,1 and SLW 1000. The supplied inputs 1–300 and stop at 105 are additions for the test. The 36-bit logical adder folds its carry into bit zero. Only the first 128 locations appear in the editor. The panel reads word 1000 separately.

The [browser capture](../assets/web-interface-waveform.jpg) uses the default run. The test exercises step, reset, run, tutorial navigation and deposit across desktop and narrow layouts. Verilator lint and Yosys coarse synthesis with structural checks cover the top module. No formal verification or mapped hardware timing is claimed.

Figure 94 with prepared positive inputs and an added HTR stop. AXT, CLM, ACL, TIX and SLW. The 36-bit logical sum wraps the end carry. No extra accumulator sign or overflow positions, floating point, channels or IBSYS. The screen is an interpretation of the operating principle. The instrument layout and timing are approximate.
