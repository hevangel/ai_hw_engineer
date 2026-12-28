# SST-1 FBI rendering verification report

Scope covers the decoded, single-command RGB565 subset in the
[specification](../spec/spec.md). Reproduce from the FBI directory with
`GLIDE_SST1=/absolute/path/to/glide/glide2x/sst1 ./scripts/run_all.sh`.
The [README](../README.md) links the pinned sources.

| Check | Observed result |
| --- | --- |
| Verilator 5.054 lint | Passed with --lint-only -Wall |
| SBY, Yosys 0.72 (fef57373c), Z3 5.5.0 | Walker safety passed by k-induction. All three covers reached at step 3 |
| Verilator simulation, seed 0x3df1 | 1,014 draws, 342,260 accepted samples, 11,508 stalled cycles. Every sample matched |
| Glide 2 SST-1 isolated routines | Six writes from grClipWindow and grBufferClear. The 16 × 12 test surface clipped [2,25) × [3,9) to [2,16) × [3,9), yielding 84 red pixels |
| Yosys generic synthesis and ABC mapping | 23,152 four-input LUTs and 3,853 flip-flops. Both structural checks reported zero problems |

Directed checks also passed all 8,192 gray-level and matrix-phase
combinations, all eight Z and alpha functions at three orderings each,
floating-point conversion, signed gradients, subpixel adjustment, fog,
W depth, chroma, stipple, counters, color blending and texture input.
Yosys expanded the five small attribute arrays into registers.

The [C++ check](../tb/sim.cpp) generates exact rational scanline spans
independently of the incremental edge datapath. It includes 500 randomized
triangles in both orders, a shared diagonal, extreme signed coordinates,
long rows and columns, a VGA-sized fill, stalls, resets and rejected modes.
The [walker proof](../formal/sst1_walker_props.sv) covers control only.
No formal claim is made for the multiplier or triangle coverage.

The Glide run uses the original SST-1 clip normalization, clip window and
buffer clear functions, an ARGB identity swizzle and a mock context. The
harness redirects GR_SET to a trace and replays those writes on the RTL.
The input color path, host bus and mode are controlled by the harness.
The card test also uses independently addressed FBI and TMU W starts
and gradients. Two neighboring samples produce green and blue while the
auxiliary plane records 1000 and 0800 hex. The integration tests below
include game code. Full Glide conformance and physical testing remain open.

The initial default ABC optimization was stopped after it stalled in this
environment. The reproducible flow runs generic synthesis followed by ABC
strash and if for four-input LUTs. Counts are generic, with no device
placement or timing claim. The walker scans the clipped triangle bounding box.
The [integration report](../../report/final_report.md) tracks PCI, memory, texture integration and remaining work for
[the card](https://github.com/hevangel/ai_hw_engineer/issues/505).
