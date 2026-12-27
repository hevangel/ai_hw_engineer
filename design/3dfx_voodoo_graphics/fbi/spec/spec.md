# SST-1 Frame Buffer Interface (FBI) • first drawing subset

The target is the 1996 Voodoo Graphics 4 MiB configuration with one FBI
(2 MiB) and one TMU (2 MiB). This block sits after register address decode
and before framebuffer memory. Its output is a logical front-buffer write.
No particular PCB revision or silicon stepping has been verified.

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
| 080 | triangleCMD | Draw using the three fixed-point vertices and c1 |
| 104 | fbzColorPath | Only 2 (C1, RGB pass) supports triangles |
| 110 | fbzMode | Bit 0 rectangular clip, bit 9 RGB write enable. Other bits must be clear for drawing |
| 118, 11c | clipLeftRight, clipBottomTop | Bits 25:16 minimum, 9:0 exclusive limit for X, Y respectively |
| 124 | fastfillCMD | Clear the clip rectangle with c1 regardless of color path |
| 130 | zaColor | Accept restoration from color-only clears. No auxiliary storage |
| 148 | c1 | ARGB8888, take bits 23:19, 15:10, 7:3 for RGB565 |

## Model assumptions and limits

* ASSUMPTION: One synchronous clock, active-low synchronous reset. Reset
  clears state and cancels pending writes. Transfer only on rising edges
  with rst_n, valid and ready high. The host holds each write until accepted.
  The FBI blocks all writes while busy. A pixel stays valid and unchanged
  until accepted. No register reads, FIFO, PCI signaling or cycle parity.
* ASSUMPTION: Unknown offsets and draw commands with unsupported modes
  assert wr_error on acceptance and have no effect. Require clipping for
  triangles. A supported draw with RGB writes masked or an empty window
  finishes immediately. The programmed clip rectangle defines the surface.
* ASSUMPTION: Use upper-left origin, Y increasing downwards. Sample at
  (x + 0.5, y + 0.5), include top and left edges, exclude bottom and right.
  Derive winding from ABC, ignore command payload and reject zero area.
  Vertex sorting, command sign and subpixel ties need silicon comparison.
* ASSUMPTION: Scan the entire clip in row-major order, one candidate per
  cycle after setup, pausing only on stalled covered samples. Physical
  DRAM layout, refresh, swap, DAC and analog VGA switching are outside
  this interface. No texture, interpolation, Z, blending or dithering.
