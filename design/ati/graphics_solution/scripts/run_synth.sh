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
for v in 0 1 2; do
    echo "== synthesis: ati_graphics_solution VARIANT=$v (display RAM and font ROM black-boxed)"
    yosys -q -l "$WORK/synth_$v.log" -p "
read_verilog -sv -I$S $S/ati_gs_vram.sv $S/ati_gs_font_rom.sv $S/ati_gs_crtc.sv
read_verilog -sv -I$S $S/ati_gs_pixel.sv $S/ati_graphics_solution.sv
chparam -set VARIANT $v ati_graphics_solution
blackbox ati_gs_vram ati_gs_font_rom
synth -flatten -top ati_graphics_solution
check -assert
tee -o $WORK/synth_stat_$v.txt stat
" >/dev/null
    grep -E 'cells$|Number of cells' "$WORK/synth_stat_$v.txt" | head -1
    grep -E '_DFF|_SDFF' "$WORK/synth_stat_$v.txt" | awk '{n+=$1} END{print "     " n " flip-flops"}'
    if grep -q 'Latch inferred' "$WORK/synth_$v.log"; then echo "FAIL: latch inferred"; exit 1; fi
done
echo "PASS: synthesis of all three variants (check -assert clean, no latches)"
