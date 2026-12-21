#!/bin/sh
# Yosys generic synthesis of the ATI Graphics Solution. The 64 KB display
# RAM and the 8 KB font ROM are black boxes (an FPGA build maps them to
# block RAM). Everything else is synthesized: check -assert must be clean
# and no latch may be inferred. Runs inside hevangel/ai-hw-engineer.
set -eu
ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
WORK=${GS_WORK_DIR:-$ROOT/work}
S=$ROOT/src
mkdir -p "$WORK"
echo "== synthesis: ati_graphics_solution (display RAM and font ROM black-boxed)"
yosys -q -l "$WORK/synth.log" -p "
read_verilog -sv -I$S $S/ati_gs_vram.sv $S/ati_gs_font_rom.sv $S/ati_gs_crtc.sv
read_verilog -sv -I$S $S/ati_gs_pixel.sv $S/ati_graphics_solution.sv
blackbox ati_gs_vram ati_gs_font_rom
synth -flatten -top ati_graphics_solution
check -assert
tee -o $WORK/synth_stat.txt stat
" >/dev/null
grep -E 'cells$|Number of cells|DFF|dff|ati_gs_vram|ati_gs_font_rom' "$WORK/synth_stat.txt" | head -20
if grep -q 'Latch inferred' "$WORK/synth.log"; then echo "FAIL: latch inferred"; exit 1; fi
echo "PASS: synthesis (check -assert clean, no latches)"
