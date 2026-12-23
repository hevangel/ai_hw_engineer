#!/bin/sh
# Yosys generic synthesis of ti_tms9918a; fails on latches or check errors.
set -eu
DESIGN=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
mkdir -p "$DESIGN/work"
${YOSYS:-yosys} -l "$DESIGN/work/synth.log" -q -p "read_verilog -sv $DESIGN/src/ti_tms9918a.sv; hierarchy -check -top ti_tms9918a; synth -top ti_tms9918a; check -assert; select -assert-none t:\$_DLATCH*; stat"
grep -E 'Number of cells' "$DESIGN/work/synth.log" | tail -1
