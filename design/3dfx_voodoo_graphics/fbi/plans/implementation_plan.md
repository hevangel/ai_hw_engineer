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
