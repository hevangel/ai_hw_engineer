# SST-1 Texture Mapping Unit

The 1996 4 MiB SST-1 profile has one TMU revision 1 with 2 MiB of texture
memory. The [3dfx header](https://github.com/sezero/glide/blob/a07014523a3a927996ef3393e921175fdeb16592/glide2x/sst1/incsrc/sst.h)
defines textureMode (300), tLOD (304), tDetail (308), texture base
registers (30c–318), trexInit (31c–320) and two 12-word NCC tables
(324–380). Offsets here are hexadecimal byte offsets. Compare MAME
[texture operations](https://github.com/mamedev/mame/blob/master/src/devices/video/voodoo_render.cpp)
and [downloads and format decode](https://github.com/mamedev/mame/blob/mame0280/src/devices/video/voodoo.cpp).

Inputs are signed 16.32 S, T, W and S/T derivatives. Hold them and
the pixel phase through completion. The TMU samples the mip chain
using normalized LOD 0 coordinates in texels, either directly or
divided by W. The larger gradient length selects LOD before W scaling,
bias, dither and clamping. The maximum physical level is 8. Bilinear
taps use half-texel centers and four fractional bits. The combiner
uses zero for the absent upstream TMU. Split mip chains and LOD-fraction
factors support multiple passes with framebuffer blending.

ASSUMPTION: The memory port returns a little-endian halfword at the requested byte address on
the cycle ready accepts valid. Write addresses are modulo 2 MiB.
Uploads write a four-byte word and use the same mip bases as reads. Host operations and sampling
are serialized. Palette and NCC contents must be initialized before use.
All logic uses rising clock edges and active-low synchronous reset.

For LOD the [reference renderer](https://github.com/libretro/dosbox-pure/blob/e39497e7c2a32c67c26e6598dd14f6d58c384bfd/src/hardware/voodoo.cpp#L6015-L6030)
retains 18 fractional bits in the four derivatives, then 20 in the
squared footprint. A zero footprint selects the minimum level.
The fractional log uses linear interpolation between 128 intervals.
Rounding a normalized W to the lower endpoint before taking the log
can incorrectly promote a sample just below an integer LOD boundary.

## Perspective precision

Adopt the normalized reciprocal precision of the
[software SST-1 reference](https://github.com/libretro/dosbox-pure/blob/e39497e7c2a32c67c26e6598dd14f6d58c384bfd/src/hardware/voodoo.cpp#L1102-L1170)
as an approximation pending captures from silicon. For nonzero W keep
the leading one, nine interval bits and eight interpolation bits.
Adjacent reciprocal entries have 22 fractional bits. Interpolate, truncate
and retain at most 15 fractional bits in the denormalized reciprocal.
Use one multiplier for S and T. Negative W either negates the projection
or selects the origin when clamping is enabled. W zero samples the origin.
