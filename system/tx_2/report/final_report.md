# MIT TX-2 · functional study

[Issue #518](https://github.com/hevangel/ai_engineer/issues/518) · [Reference](https://tx-2.github.io/) · [Program source](https://github.com/TX-2/TX-2-simulator/blob/144ee1846cff391a037816879e93c341e43185bb/assembler/examples/hello.tx2as)

```sh
system/tx_2/scripts/run_all.sh --capture
system/_shared/early/check_rtl.sh tx_2
```

Icarus Verilog 12 stopped at counter 82 after 229 steps with raw value `0xa07fff0` at location 66. The sample produces 16 lines of HELLO, WORLD and disconnects. The modified initial index produces four lines. The comparison checks the entire text and the final connection bit.

The image uses words 100–126 octal of the [simulator tape](https://github.com/TX-2/TX-2-simulator/blob/144ee1846cff391a037816879e93c341e43185bb/examples/hello.tape). Six successive frames form one 36-bit word by transposing the six data channels. The loader and trailing check word are omitted. The [character table](https://github.com/TX-2/TX-2-simulator/blob/144ee1846cff391a037816879e93c341e43185bb/base/src/charset.rs) identifies octal 56 as comma and 70 as space. The example comments reverse those two labels. The decoder supports the example alphabet only. This is modern simulator software.

The [browser capture](../assets/web-interface-waveform.jpg) uses the default run. The test exercises step, reset, run, tutorial navigation and deposit across desktop and narrow layouts. Verilator lint and Yosys coarse synthesis with structural checks cover the top module. No formal verification or mapped hardware timing is claimed.

The TX-2 simulator Hello tape payload starts at octal 100. SKX, IOS, TSD and JNX are limited to the example. No tape leader execution, full scheduler or Sketchpad. Zero stops the study. The screen is an interpretation of the operating principle. The instrument layout and timing are approximate.
