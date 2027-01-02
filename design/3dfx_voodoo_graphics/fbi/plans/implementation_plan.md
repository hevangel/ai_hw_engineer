# Implementation plan

[Card issue #505](https://github.com/hevangel/ai_hw_engineer/issues/505)
tracks the full board. Start with the FBI under design/3dfx_voodoo_graphics/fbi.

1. Implement the decoded register port, clipped fill and RGB565 write stream.
2. Share one determinant datapath across orientation and three edge setup
   cycles. Increment edge values with additions while the raster walks.
3. Check the walker formally, compare pixels with a scanline oracle, replay
   a Glide clear and synthesize the result.
4. Before extending compatibility, identify an exact board revision and
   check triangle sign, ties and register aliases against primary evidence.
   Then add interpolants, depth, memory and swap, TMU, PCI and scanout.
   Full Glide and period game runs remain board-level gates.

## Whole-card continuation

Use 3dfx SST-1 0.5 µm FBI revision 2 and TMU revision 1 from
[sst.h, lines 745–754](https://github.com/sezero/glide/blob/a07014523a3a927996ef3393e921175fdeb16592/glide2x/sst1/incsrc/sst.h#L745-L754).
Track the following work in #505.

1. Convert float writes and interpolate RGBA, Z, S, T and W at pixel
   centers. Extend the pixel path to read destination data and independently
   authorize color and auxiliary writes. Test every depth function, stalls,
   fog, stipple, dithering, chroma, alpha and blending.
2. Integrate the companion TMU and texture download aperture. Compare
   filtered samples and mip addressing with independent calculations.
3. Connect the two memory banks, swap, LFB, scanout and host apertures.
   Verify reads and writes end to end with backpressure and reset.
4. Validate explicit board and digital/analog boundaries, replay authentic
   driver and game workloads and report unsupported behavior separately.
