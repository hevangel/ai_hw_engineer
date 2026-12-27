# SST-1 digital integration results

Reproduce using the [family instructions](../README.md).
The tests use separate, wait-stated 2 MiB RAM models and a second
framebuffer read port for display.

| Check | Result |
| --- | --- |
| Verilator 5.054, strict lint and PCI simulation | Passed. 195 framebuffer writes, 59 retries and 1,598 clocks |
| SBY with Z3 | FIFO and EDO controls passed induction and all six covers |
| Yosys 0.72 fef57373c with ABC | 52,640 four-input LUTs and 17,653 flip-flops. Structural checks passed |

The [PCI test](../tb/sim.cpp) checks configuration and protected init,
DAC identification, posted writes, packed and pipelined LFB operations,
a 32-word texture upload, a near triangle and 28 depth rejections. The
8 × 8 scanout test checks every visible pixel, timing and swap behavior.
See the [FBI](../fbi/report/final_report.md) and [TMU](../tmu/report/final_report.md)
results for unit-level comparisons. The FIFO proof covers control only.

The stress run filled all 64 slots, retried the 65th write, drained in
order and reset a blocked texture upload. Back-to-back PCI writes,
a masked pipeline lane and an out-of-range auxiliary probe passed.

The PCI test also recovered TMU configuration from the sum of a 4 × 4
dither block and matched four two-pass trilinear cases using 32 texture
reads. The [board bench](../tb/board.cpp) passed 614,400 VGA pixel checks,
38,244 framebuffer writes and 3,256 framebuffer and 3,281 texture refresh
cycles. It checks RAS and CAS, output enables, byte lanes and data stability,
a split texture upload, a textured pixel and competing fill traffic. The
synthesis count includes both EDO controllers and the display fetch queue.
The [formal plan](../plans/formal_plan.md) describes the safety properties.

## Software comparisons

* Original GLQuake fill, picture and fade routines with the Glide triangle
  setup function produced 87 writes. All 208 covered samples and three
  12 × 8 surfaces passed the geometry, texture and blend checks.
* A fresh DOSBox Pure capture reproduced the first 534,920 MMIO writes.
  PCI replay included all 60 startup swaps and took 48,193,185 model clocks
  through swap 68. The next nine frames contained 22,345 triangle commands.
  All 2,764,800 RGB565 comparisons matched, including 4,600 nonzero pixels.
  Counts of nonzero pixels were 312, 338, 375, 418, 466, 533, 611, 712 and 835.
  These are sparse startup frames. They do not demonstrate gameplay.
* The SHA-256 of the first 534,920 little-endian 12-byte records was
  `3e7859241787e9ab3877e8814da805786db14b4a8a50b06be5a1919e6b44f5c4`.
  Concatenating reference buffers 60 through 68 in order gave
  `b8b74eaced85c1d71a9f35bd217b1396a773016a04bfe15f24d44d6b05c43081`.
* The emulator handled reads and timing during capture. The bench enumerates
  PCI separately, enables init and posting, replays every captured write
  and fences at comparisons. Read responses from RTL did not drive the game.
  DOSBox Pure uses a MAME-derived renderer. Differences during development
  exposed blend truncation and mip rounding assumptions. The final capture
  is regression evidence against that software implementation.

## Outstanding acceptance work

* Verify configuration, strap settings, reset values,
  aliases, unsupported modes, quantization and counters against hardware.
* Extend live initialization checks into gameplay with RTL readback.
  Direct3D and full MiniGL drivers remain untested.
* PCI currently supports single data phases, retry and disconnect.
  Electrical compliance and full bus timing need verification.
* Software replay uses the transaction-level ports. EDO timing, addressing
  and pin wiring in the board simulation still require physical validation.
  The display uses an external pixel enable. DAC voltage, PLL behavior,
  analog switching, VGA loading and signal integrity are outside RTL.
* No placement, timing closure, fabricated chip or physical card test.

## Live demo initialization

The [live PCI adapter](../tb/live.cpp) ran the original DOS demo with
RTL register and LFB reads. At swap 68 it had handled 534,920 writes
and 1,635,474 reads including 2,061 LFB reads. All nine startup frames
matched the software renderer. The emulator still handles CPU timing,
PCI enumeration and the rest of the PC. The adapters initialize the BAR,
forward device-specific PCI controls and use behavioral RAM.

## PCI error injection

Address and write parity injection passed with reporting enabled and
disabled. The bench checked sticky status, byte-qualified write-one
clearing, PERR# release and SERR# assertion. Nine swaps posted behind
a stalled LFB write saturated the status field at seven and retired
with the correct front buffer. These are synchronous digital checks.
