#!/bin/sh
# Yosys generic synthesis: the gate array alone, then the card top with the
# display planes and both ROMs black-boxed (an FPGA build maps them to block
# RAM). check -assert must be clean and no latch may be inferred.
set -eu
ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
WORK=${EGAW_WORK_DIR:-$ROOT/work}
S=$ROOT/src
E=$ROOT/../../ibm_ega/src
mkdir -p "$WORK"
synth() {   # NAME TOP SCRIPT-READS BLACKBOXES
    echo "== synthesis: $2"
    yosys -q -l "$WORK/synth_$1.log" -p "
$3
${4:+blackbox $4}
synth -flatten -top $2
check -assert
tee -o $WORK/synth_stat_$1.txt stat
" >/dev/null
    grep -E 'cells$|Number of cells' "$WORK/synth_stat_$1.txt" | head -1
    grep -E '_DFF|_SDFF' "$WORK/synth_stat_$1.txt" | awk '{n+=$1} END{print "     " n " flip-flops"}'
    if grep -q 'Latch inferred' "$WORK/synth_$1.log"; then echo "FAIL: latch inferred"; exit 1; fi
}
synth gate ati_egaw_gate "read_verilog -sv $S/ati_egaw_gate.sv"
# memories read in their FORMAL form (ports only, no 64 KB initialisation
# loop, which exceeds the unroll limit of the PyPI Yosys 0.72) and black-boxed
synth card ati_ega_wonder "read_verilog -sv -DFORMAL $E/ega_plane_ram.sv $E/ega_rom.sv $S/ati_egaw_rom.sv
read_verilog -sv $E/ega_io_decode.sv $E/ega_ext_regs.sv
read_verilog -sv $E/ega_sequencer.sv $E/ega_crtc.sv $E/ega_graphics_ctrl.sv $E/ega_display_fetch.sv
read_verilog -sv $E/ega_attribute_ctrl.sv $E/ibm_ega.sv
read_verilog -sv $S/ati_egaw_gate.sv $S/ati_ega_wonder.sv" "ega_plane_ram ega_rom ati_egaw_rom"
echo "PASS: synthesis (check -assert clean, no latches)"
