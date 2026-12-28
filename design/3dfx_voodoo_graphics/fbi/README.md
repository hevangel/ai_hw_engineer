# 3dfx SST-1 Frame Buffer Interface

The [1996 Voodoo Graphics](https://fabiensanglard.net/3dfx_sst1/) split
rasterization and texture processing across two ASICs. The FBI controlled
the framebuffer and combined pixels with texture results from the TMU.
The [card](../) connects its texture interface to the TMU. Tie off the texture input for flat draws. [LFB writes](src/sst1_lfb.sv) can bypass the pixel pipeline or use its tests.

[Simulate the RTL](scripts/run_sim.sh) or inspect the [register contract](spec/spec.md).
The [top module](src/sst1_fbi.sv) accepts one decoded 32-bit write at a
time. Set wr_targets to zero for broadcast setup or select FBI and TMU with bits 0 and 1. The [walker](src/sst1_walker.sv) advances the [interpolators](src/sst1_iter.sv).
The [pixel path](src/sst1_pixel.sv) produces masked color and auxiliary
writes after depth, chroma, alpha, fog, blending and dither. To clear a 640 × 480 surface
to red, present these hexadecimal byte addresses and data in order.

| Address | Data | Effect |
| --- | --- | --- |
| 110 | 00000201 | Enable RGB writes and clipping |
| 118 | 00000280 | Set the X interval to [0, 640) |
| 11c | 000001e0 | Set the Y interval to [0, 480) |
| 148 | ffff0000 | Select red |
| 124 | 00000001 | Start fast fill |

For a triangle, write 2 to 104, then the six signed 12.4 coordinates
at 008 through 01c, then trigger 080. Hold each write until wr_ready.
Provide dst_rgb, dst_aux and the selected texture result, then assert
pixel_ready. Commit only the planes enabled by rgb_we and aux_we.

## Reproduce

From this directory with Verilator, make, a C++ compiler, Yosys, SBY and
Z3 on PATH, run `./scripts/run_all.sh`. Output goes to ignored `work/`.
The basic run is offline. For the extra Glide test use Python 3, a C
compiler and an unmodified [Glide checkout](https://github.com/sezero/glide/tree/a07014523a3a927996ef3393e921175fdeb16592/glide2x/sst1)
at that revision.

```sh
GLIDE_SST1=/absolute/path/to/glide/glide2x/sst1 ./scripts/run_all.sh
```

The [trace generator](tb/glide_clear.py) checks the digests of
`incsrc/sst.h` and `glide/src/gglide.c` before compiling the clip and
clear routines with a register logger. No vendor code is checked in.

## Further reading

* [Card and companion chip](../README.md) and [issue #505](https://github.com/hevangel/ai_hw_engineer/issues/505)
* [Implementation plan](plans/implementation_plan.md), [test plan](plans/testplan.md) and [formal plan](plans/formal_plan.md)
* [Sources and assumptions](spec/spec.md) and [verification report](report/final_report.md)
