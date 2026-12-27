#!/bin/sh
# Yosys generic synthesis of ti_sn76489an; fails on latches or check errors.
set -eu
DESIGN=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
mkdir -p "$DESIGN/work"
${YOSYS:-yosys} -l "$DESIGN/work/synth.log" -q -p "read_verilog -sv $DESIGN/src/ti_sn76489an.sv; hierarchy -check -top ti_sn76489an; synth -top ti_sn76489an; check -assert; select -assert-none t:\$_DLATCH*; stat"
grep -E 'Number of cells' "$DESIGN/work/synth.log" | tail -1
