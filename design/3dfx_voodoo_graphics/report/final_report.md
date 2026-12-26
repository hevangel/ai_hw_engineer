# SST-1 digital integration results

Reproduce using the [family instructions](../README.md).
The tests use separate, wait-stated 2 MiB RAM models and a second
framebuffer read port for display.

| Check | Result |
| --- | --- |
| Verilator 5.054, strict lint and PCI simulation | Passed. 195 framebuffer writes, 59 retries and 1,598 clocks |
| SBY with Z3 | FIFO control passed induction and both covers |
| Yosys 0.72 fef57373c with ABC | 53,928 four-input LUTs and 16,668 flip-flops. Structural checks passed |

The [PCI test](../tb/sim.cpp) checks configuration and protected init,
DAC identification, posted writes, packed and pipelined LFB operations,
a 32-word texture upload, a near triangle and 28 depth rejections. The
8 × 8 scanout test checks every visible pixel, timing and swap behavior.
See the [FBI](../fbi/report/final_report.md) and [TMU](../tmu/report/final_report.md)
results for unit-level comparisons. The FIFO proof covers control only.

## Outstanding acceptance work

* Establish an exact board revision and verify configuration, reset values,
  aliases, unsupported modes, quantization and counters against hardware.
* Validate complete software initialization and representative game frames.
  Synthetic PCI tests and isolated Glide calls cover only selected paths.
* PCI currently supports single data phases, retry and disconnect. Input
  parity handling, electrical compliance and full bus timing need verification.
* RAM transactions abstract EDO arbitration, refresh, chips and pins.
  The display uses an external pixel enable. DAC voltage, PLL behavior,
  analog switching, VGA loading and signal integrity are outside RTL.
* No placement, timing closure, fabricated chip or physical card test.
