# TMU verification

Run `./scripts/run_all.sh` from the TMU directory. Verilator 5.054
passed strict lint and 1,078 samples with held request and result cycles.
The C++ bench exercises 14 formats, 256 bilinear weight combinations
across a wrap seam, negative coordinates, clamping, signed perspective
division, all nine mip levels, all aspect ratios, split chains, bank wrap
and a byte-swizzled texture upload. SBY with Z3 proved mask shape, alignment
and selected base cases, and reached the bank-wrap cover. Yosys 0.72
mapped 28,563 generic four-input LUTs and 7,352 flip-flops. The base array
was expanded to registers. No device timing or physical memory clock is implied.

The perspective check compares all 512 reciprocal intervals against
integer weighted sums in C++. One directed case has S = 26a145e2,
T = 0cc236a2 and W = 0029986a hex. The approximate projection crosses
237.75, changing a four-bit filter weight relative to exact division.
This case came from the [title screen comparison](../../report/final_report.md).

The [precision assumptions](../spec/spec.md) include a 128-interval
logarithm and a shared reciprocal. Coordinate setup takes four cycles
for affine sampling and six for perspective. Zero W in perspective mode
samples the origin. Bilinear interpolation truncates once after weighted accumulation.
One TMU uses split levels and software-controlled multiple passes. Bit 30
does not synthesize another TMU. Detail, palette and NCC behavior still
need comparison to captures from a physical revision 1 TMU.
