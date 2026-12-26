# TMU verification

Run `./scripts/run_all.sh` from the TMU directory. Verilator 5.054
passed strict lint and 565 samples with held request and result cycles.
The C++ bench exercises 14 formats, 256 bilinear weight combinations
across a wrap seam, negative coordinates, clamping, signed perspective
division, all nine mip levels, all aspect ratios, split chains, bank wrap
and a byte-swizzled texture upload. SBY with Z3 proved mask shape, alignment
and selected base cases, and reached the bank-wrap cover. Yosys 0.72
mapped 19,219 generic four-input LUTs, with a warning for register expansion
of the base array. No device timing or physical memory clock is implied.

ASSUMPTION: Logarithms interpolate between 128 intervals. The two perspective lanes
use 56 iterative shifts and division truncates toward zero. Zero W samples
the origin. Bilinear interpolation truncates once after weighted accumulation.
One TMU uses split levels and software-controlled multiple passes. Bit 30
does not synthesize another TMU. Detail, palette and NCC behavior still
need comparison to captures from a physical revision 1 TMU.
