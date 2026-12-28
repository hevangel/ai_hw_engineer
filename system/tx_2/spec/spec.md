# MIT TX-2 · 1958

[Issue 518](https://github.com/hevangel/ai_engineer/issues/518) · [Starting reference](https://tx-2.github.io/)

36-bit words, four quarters and independent I/O sequences. Lincoln Laboratory explored how a computer could respond to several devices at once. The later Sketchpad system used this machine for interactive drawings. Here the writer has its own sequence of orders.

## Assumption ledger

The TX-2 simulator Hello tape payload starts at octal 100. SKX, IOS, TSD and JNX are limited to the example. No tape leader execution, full scheduler or Sketchpad. Zero stops the study.

The target year follows the issue. No microprocessor or firmware ROM is assumed. Synchronous active-low reset starts the controller. The testbench zeroes storage and deposits the hexadecimal image from host/panel.json over the shared maintenance bus. One step advances one logical operation or transport tick. The display bus reports state after a step. No original electrical timing or complete software compatibility is claimed.

## Store and program

[Issue #518](https://github.com/hevangel/ai_engineer/issues/518) · [Reference](https://tx-2.github.io/) · [Program source](https://github.com/TX-2/TX-2-simulator/blob/144ee1846cff391a037816879e93c341e43185bb/assembler/examples/hello.tx2as)

The RTL allocates 32,768 locations of 36 bits. The [image](../host/panel.json) uses decimal locations and hexadecimal contents. Execution starts at 64. The regression probes location 66. The 16-bit maintenance address and 96-bit observation ports are simulation interfaces.

The image uses words 100–126 octal of the [simulator tape](https://github.com/TX-2/TX-2-simulator/blob/144ee1846cff391a037816879e93c341e43185bb/examples/hello.tape). Six successive frames form one 36-bit word by transposing the six data channels. The loader and trailing check word are omitted. The [character table](https://github.com/TX-2/TX-2-simulator/blob/144ee1846cff391a037816879e93c341e43185bb/base/src/charset.rs) identifies octal 56 as comma and 70 as space. The example comments reverse those two labels. The decoder supports the example alphabet only. This is modern simulator software.
