#!/bin/sh
set -eu
HERE=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
S360="$HERE/../../design/ibm_system360"
mkdir -p "$HERE/work/synth"
echo "=== ibm_s360_model20 synthesis (Yosys) ==="
yosys -p "
    read_verilog -sv $S360/src/ibm_s360_m20_cpu.sv $HERE/src/ibm_s360_model20.sv
    hierarchy -check -top ibm_s360_model20
    synth -top ibm_s360_model20 -run begin:fine
    check
    stat
" > "$HERE/work/synth/yosys.log" 2>&1
cells=$(grep -E '^[[:space:]]+[0-9]+ cells$' "$HERE/work/synth/yosys.log" | tail -1 | tr -d ' ')
probs=$(grep -E 'Found and reported' "$HERE/work/synth/yosys.log" | tail -1)
echo "  ibm_s360_model20: $cells ($probs)"
if grep -qE 'Latch inferred' "$HERE/work/synth/yosys.log"; then
    echo "ERROR: latches inferred"
    exit 1
fi
echo "no latches inferred"
