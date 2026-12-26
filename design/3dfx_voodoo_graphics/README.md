# 3dfx Voodoo Graphics (SST-1)

The original [1996 SST-1](https://fabiensanglard.net/3dfx_sst1/) brought
hardware-accelerated texture filtering and depth-buffered rendering to PC
games through a dedicated PCI card. It used separate framebuffer and
texture chips alongside an existing VGA adapter.

[Issue #505](https://github.com/hevangel/ai_hw_engineer/issues/505) tracks
the card. The initial target is the 4 MiB configuration with 2 MiB per chip.

| Chip | Scope |
| --- | --- |
| [Frame Buffer Interface (FBI)](fbi/) | Interpolated triangles, depth and alpha, blending, fog and dithering |
| [Texture Mapping Unit (TMU)](tmu/) | Perspective division, mip chains, point and bilinear texture sampling |

The board revision, memory interfaces, PCI, video output, analog pass-through
and full game compatibility remain open. See the [FBI report](fbi/report/final_report.md)
for the verification boundary.
