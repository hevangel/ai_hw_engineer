# SST-1 digital integration results

The [Diamond Monster 3D Rev A profile](../spec/spec.md) models one FBI,
one TMU and 2 MiB of EDO RAM per chip. It uses the 3dfx 0.5 µm software
IDs, FBI 2 and TMU 1. The photographed package markings and vendor
revision table are separate evidence. A PCI dump from that board is
still needed to confirm the pairing and straps.

The [family README](../README.md) gives the offline suite, pinned software
inputs and commands. The [board top](../src/sst1_board.sv) exposes PCI and
EDO signals. The software tests run at the [PCI top](../src/sst1_pci.sv)
with two wait-stated RAM models and a separate scanout read port.

## Digital verification

| Test | Observed result |
| --- | --- |
| [FBI](../fbi/report/final_report.md) | 1,014 draws, 342,260 samples matched the independent bench, 11,508 stalled cycles and 8,192 dither cases |
| [TMU](../tmu/report/final_report.md) | 1,078 samples passed, including 14 formats, 256 filter weights and all 512 reciprocal intervals |
| Verilator 5.054 | Strict lint passed. The 8 × 8 PCI frame took 1,598 clocks, 195 framebuffer writes and 59 retries |
| SBY and Z3 | Induction passed for the walker, mip address properties, FIFO and EDO controls. All ten covers reached |
| [Pin simulation](../tb/board.cpp) | 614,400 VGA pixels checked over two scans, 38,243 framebuffer writes and 3,257 framebuffer and 3,281 texture refresh cycles |
| Yosys 0.72 fef57373c and ABC | 62,762 four-input LUTs and 17,862 flip-flops. Structural checks passed before and after mapping and after JSON reload |

The generic [synthesis flow](../scripts/run_synth.sh) exports all 19 modules
under `sst1_board` in `work/sst1_board.json`. Counting instances in that
hierarchy, including both EDO controllers, gave the same 80,624 primitive
cells as Yosys. All six distinct warnings concerned arrays expanded to
registers in the FBI interpolator and TMU base registers. The external
memory devices are outside these counts.

The [PCI bench](../tb/pci_host.h) checks configuration, protected
initialization, DAC identification, packed and pipelined LFB writes,
a 32-word texture upload and depth rejection of all 28 covered samples
of the farther triangle. It checks independent depth and texture W planes,
all 36 LFB format and channel-order combinations, triple buffering,
every RGB565 channel code through a programmed gamma table, blanking,
scan addresses and both swap modes.

The stress test filled all 64 slots, retried the 65th write, drained in order
and reset a blocked texture upload. Nine posted swaps saturated the status
field at seven and retired with the correct front buffer. The bench checked
back-to-back writes, masked lanes, out-of-range auxiliary accesses and
address and write parity injection. Tests covered reporting enables, sticky
status, byte-qualified clearing, PERR# release and SERR# assertion.

The bench recovered TMU configuration from a 4 × 4 dither block. Four
two-pass trilinear cases required 32 texture reads. At the board pins,
the bench checked RAS, CAS, output enables, byte lanes and data stability
during texture upload, rendering, refresh and display. PCI reads returned
both halves of a 64-bit EDO word after masked writes and a textured pixel
after rendering. Read parity matched in all three transactions.
The [formal checks](../plans/formal_plan.md)
cover selected control and addressing properties. They do not prove
all pixel arithmetic, timing or progress under arbitrary stalls.

## Software comparisons

* **Glide 2** — Original SST-1 clip and clear functions produced six writes
  and 84 red pixels in a clipped 16 × 12 surface.
* **GLQuake** — Original fill, picture and fade routines with a small GL
  adapter, synthetic assets and Glide triangle setup produced 87 writes.
  All 208 covered samples and three 12 × 8 surfaces passed.
* **Tomb Raider 3dfx demo, captured writes** — The emulator handled reads
  and timing. The PCI bench initialized the BAR, replayed 534,920 writes
  from reset through swap 68 and fenced at comparisons. Replay took
  48,193,185 model clocks.
  The first 60 swaps initialize the display. Swaps 60–68 contained 22,345
  triangle commands and 4,600 nonzero pixels. All 2,764,800 RGB565 pixels
  matched the unadjusted DOSBox Pure renderer.
* **Tomb Raider 3dfx demo, live** — The [adapter](../tb/live.cpp) supplied
  register and LFB reads from the RTL, forwarded device-specific PCI
  controls and mirrored writes to both renderers. Through swap 68 there
  were 534,920 writes, 7,177,455 reads including 2,061 LFB reads and
  50,621,072 model clocks. All nine frames matched. The emulator hosted
  the CPU and the rest of the PC. The harness supplied the BAR and memory
  enable. The frames are sparse startup graphics.

### Title screen and clipping discrepancy

The [title test](../scripts/run_title.sh) isolates the clear and first
dense title frame. It initializes the board, sets fbiInit3 to 77d0c02f hex
and replays all 138,787 writes after swap 135 through swap 137, including
the texture and palette uploads. A run from reset through the intervening
intro is outside this test. Independent captures showed differences in the
skipped intro. The script compares every replayed write byte for byte.

[The pinned DOSBox Pure renderer](https://github.com/libretro/dosbox-pure/blob/e39497e7c2a32c67c26e6598dd14f6d58c384bfd/src/hardware/voodoo.cpp#L5110-L5166)
clamps the last X to the clip limit minus one before a loop with an
exclusive end. The original reference differs from RTL at exactly 480
pixels, all at X = 639. The RTL uses the exclusive limit itself, consistent
with [Glide clip setup](https://github.com/sezero/glide/blob/a07014523a3a927996ef3393e921175fdeb16592/glide2x/sst1/glide/src/gglide.c#L740-L803)
and [MAME's renderer](https://github.com/mamedev/mame/blob/master/src/devices/video/voodoo_render.cpp#L2255-L2271).
The second reference changes only the X stop rule. The test requires
that the two references differ at every pixel of that column and nowhere
else. No pixels are masked in the RTL comparison.

Against the second reference, both the blank swap 136 and the title swap
137 matched completely. The latter had 307,148 nonzero pixels, 105 triangle
commands and 1,232,340 texture reads. The two swaps took 9,230,494 clocks.
The [reciprocal precision](../tmu/spec/spec.md) affects a filter boundary
at (336, 279). Both the clipping and arithmetic choices await silicon checks.

### Capture fingerprints

SHA-256 covers little-endian address, data and mask triplets (12 bytes per
write), or raw 640 × 480 little-endian RGB565 buffers in swap order.

| Input | SHA-256 |
| --- | --- |
| Startup writes, first 534,920 | `3e7859241787e9ab3877e8814da805786db14b4a8a50b06be5a1919e6b44f5c4` |
| Swaps 60–68 | `b8b74eaced85c1d71a9f35bd217b1396a773016a04bfe15f24d44d6b05c43081` |
| Title writes, 138,787 | `90f4e35cf3c0a18ae45cf22f88558e7186bb40af3d16e70e3b148e67f157e7e8` |
| Swap 137, ordinary | `0eec1870ac4e091d4b8f5d9ed98f7ef6654409f3f634e724965f7a6c83da6fef` |
| Swap 137, exclusive stop | `69c81a617bd560139c96a2c6beadc62aea0dd937967ce15a81c36f2c3ee7a633` |

## Remaining limits for issue #505

* Hardware captures are needed for reset words, aliases, unsupported modes,
  counter semantics, quantization and the observed reference discrepancy.
  The [FBI contract](../fbi/spec/spec.md) records exclusions including
  antialias mode and simultaneous depth and alpha planes.
* Full Glide conformance, Direct3D, a complete MiniGL stack and sustained
  gameplay have not been demonstrated. DOSBox Pure uses a MAME-derived
  renderer. Matching software does not establish silicon identity.
* PCI implements single data phases with retry and disconnect. The
  shared clock, logical EDO row mapping, refresh and strobe timing require
  validation against the physical interfaces.
* The external pixel enable, RGB, sync and pass-through controls end at
  the [digital boundary](../spec/spec.md). PLL lock, DAC voltages,
  switch timing, VGA loading and signal integrity are outside the RTL.
  No placement, timing closure, fabricated chip or physical card test.
