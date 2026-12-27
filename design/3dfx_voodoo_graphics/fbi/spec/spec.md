# SST-1 Frame Buffer Interface (FBI)

The target is the 1996 Voodoo Graphics 4 MiB configuration with one FBI
(2 MiB) and one TMU (2 MiB). This block sits after register address decode
and before framebuffer memory. It emits logical front, back and auxiliary writes.
See the [Rev A board reference](../../spec/spec.md) for package markings and the assumed software stepping.

## Reference contracts

* 3dfx [Glide 2 SST-1 sst.h](https://github.com/sezero/glide/blob/a07014523a3a927996ef3393e921175fdeb16592/glide2x/sst1/incsrc/sst.h#L610-L703),
  non-SST96 layout with four-byte words. See also SST_XY_FRACBITS,
  SST_RGBSEL_C1, SST_CC_PASS, SST_ENRECTCLIP and SST_RGBWRMASK.
* [Glide gglide.c](https://github.com/sezero/glide/blob/a07014523a3a927996ef3393e921175fdeb16592/glide2x/sst1/glide/src/gglide.c#L426-L499)
  for grBufferClear's color write, trigger and restoration. Lines 740–803
  give the clip field order and grClipWindow sequence.
* MAME [voodoo_render.cpp](https://github.com/mamedev/mame/blob/master/src/devices/video/voodoo_render.cpp)
  for enqueue_fastfill, rasterizer_fastfill, half-open clipping and
  dither_helper::init_static's undithered 5/6/5 conversion.
* [Fabien Sanglard on SST-1](https://fabiensanglard.net/3dfx_sst1/)
  for the introduction year, 4 MiB split and board architecture.

## Register writes

Offsets are bytes in the normal FBI register bank. A write transfers one
32-bit word. Program the clip window and mode before drawing.

| Hex | Name | Supported behavior |
| --- | --- | --- |
| 008, 00c, 010, 014, 018, 01c | Ax, Ay, Bx, By, Cx, Cy | Low 16 bits, signed 12.4 |
| 020–07c | Start and X/Y planes | See below |
| 080, 100 | triangleCMD, FtriangleCMD | Start rasterization with current state |
| 088–0fc | Floating setup bank | Convert to the common fixed-point representation |
| 104 | fbzColorPath | Iterated, texture or constant sources, combine and adjust |
| 108, 10c | fogMode, alphaMode | Fog, alpha comparison and blending |
| 110 | fbzMode | Tests, masks, depth, dither, Y inversion and buffer select |
| 118, 11c | clipLeftRight, clipBottomTop | Bits 25:16 minimum, 9:0 exclusive limit for X, Y respectively |
| 120, 124 | nopCMD, fastfillCMD | Reset counters with bit 0, or clear the clip |
| 12c, 130, 134 | fogColor, zaColor, chromaKey | Fog color, depth/bias and clear alpha, key |
| 140, 144, 148 | stipple, c0, c1 | Rotating or 8×4 mask, two ARGB colors |
| 14c–15c | Statistics | 24-bit in, chroma fail, Z fail, alpha fail, out counts |
| 160–1dc | Fog table | 32 words, two blend/delta pairs per word. Initialize before use |

## Model assumptions and limits

* ASSUMPTION: One synchronous clock, active-low synchronous reset. Transfer
  while rst_n, valid and ready are high. Hold each write until accepted.
  The FBI blocks writes while busy. Read mode, clip and counters
  combinationally at wr_addr. No clock parity with the original device.
* ASSUMPTION: Reject unknown offsets, reserved buffer selections, the
  unsupported alpha antialias mode and simultaneous depth and alpha planes.
  Reserved bits may be ignored. Both write masks clear suppress a draw.
* ASSUMPTION: Use upper-left origin and top-left coverage at pixel centers.
  Derive winding from ABC, ignore command sign and reject zero area.
  Scan the intersection of the triangle bounds and clip in row-major order.
  Unclipped triangles currently use [0,1023) on both axes.
* ASSUMPTION: Use signed 16.32 internal S/T/W, wrap at destination width,
  truncate floats toward zero, and apply subpixel correction per draw
  without changing the stored start values. Exceptional inputs and exact
  silicon rounding are unqualified. Separate W start values and gradients feed
  depth/fog and texture projection. The decoded wr_targets mask uses
  bit 0 for FBI and bit 1 for the TMU. Zero broadcasts. S and T only
  respond to the TMU. See [per-chip W writes](https://github.com/libretro/dosbox-pure/blob/e39497e7c2a32c67c26e6598dd14f6d58c384bfd/src/hardware/voodoo.cpp#L6912-L6948)
  and the [vendor chip selectors](https://github.com/sezero/glide/blob/a07014523a3a927996ef3393e921175fdeb16592/glide2x/sst1/incsrc/sst.h#L1078-L1083).
* ASSUMPTION: The counters count covered candidates and accepted writes
  at this interface. Fill contributes to output only. Physical timing of
  counter updates and rejected/clipped samples may differ from the ASIC.

## Extended rendering contract

The non-SST96 register structure in sst.h and MAME's
[register decoders](https://github.com/mamedev/mame/blob/mame0280/src/devices/video/voodoo_regs.h),
[command setup](https://github.com/mamedev/mame/blob/mame0280/src/devices/video/voodoo.cpp)
and [pixel reference](https://github.com/mamedev/mame/blob/master/src/devices/video/voodoo_render.cpp)
define the extension. Each parameter bank at 020, 040 and 060 holds
R,G,B,Z,A,S,T,W in order. Banks are start, d/dx and d/dy. RGBA uses
signed 12.12, Z uses 20.12, S and T use 14.18 and W uses 2.30.
Adding 080 to each vertex, parameter or triangle address selects the
IEEE single precision form. Origin is floor(A), adjusted to sample
centers when fbzColorPath bit 26 is set.

A covered pixel requests the destination RGB565 and 16-bit auxiliary
word and, when texturing is enabled, an ARGB texel. Supply operands before
asserting pixel_ready. On that edge commit only the enabled planes.
Use the 3dfx color combine fields, depth/alpha comparison bit sets
(less, equal, greater), write masks, source and destination factors,
fog table, stipple pattern and RGB565 dither. Fast fill bypasses fragment
tests and uses c1 and zaColor. Register byte offsets are hexadecimal.

The blend stage follows the [DOSBox Pure SST-1 software renderer](https://github.com/libretro/dosbox-pure/blob/e39497e7c2a32c67c26e6598dd14f6d58c384bfd/src/hardware/voodoo.cpp#L1564-L1690).
Expand the destination by left shift, restore the dither correction if
enabled and truncate each scaled contribution before adding. Newer MAME
uses an expanded RGB table and combined scaling. This is an assumption
pending silicon comparison.
