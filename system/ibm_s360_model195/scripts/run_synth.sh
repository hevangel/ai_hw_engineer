#!/bin/sh
set -eu
HERE=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
S360="$HERE/../../design/ibm_system360"
mkdir -p "$HERE/work/synth"

echo "=== ibm_s360_model195 synthesis (Yosys) ==="
yosys -p "
    read_verilog -sv -I$S360/src -I$S360/src/periph \
        $S360/src/ibm_s360_alu.sv \
        $S360/src/ibm_s360_addr.sv \
        $S360/src/ibm_s360_psw.sv \
        $S360/src/ibm_s360_fpu.sv \
        $S360/src/ibm_s360_channel.sv \
        $S360/src/ibm_s360_cpu.sv \
        $S360/src/ibm_s360_cache.sv \
        $S360/src/periph/ibm_s360_dev_mux.sv \
        $S360/src/periph/ibm_s360_1052.sv \
        $S360/src/periph/ibm_s360_2540.sv \
        $S360/src/periph/ibm_s360_1403.sv \
        $S360/src/periph/ibm_s360_2311.sv \
        $S360/src/periph/ibm_s360_2400.sv \
        $S360/src/periph/ibm_s360_2702.sv \
        $S360/src/ibm_s360_sys_chassis.sv $S360/src/ibm_s360_tomasulo_fp.sv \
        $HERE/src/ibm_s360_model195.sv
    hierarchy -check -top ibm_s360_model195
    synth -top ibm_s360_model195 -run begin:fine
    check
    stat
" > "$HERE/work/synth/yosys.log" 2>&1

cells=$(grep -E '^[[:space:]]+[0-9]+ cells$' "$HERE/work/synth/yosys.log" | tail -1 | tr -d ' ')
probs=$(grep -E 'Found and reported' "$HERE/work/synth/yosys.log" | tail -1)
echo "  ibm_s360_model195: $cells ($probs)"
if grep -qE 'Latch inferred' "$HERE/work/synth/yosys.log"; then
    echo "ERROR: latches inferred"
    exit 1
fi
echo "no latches inferred"
