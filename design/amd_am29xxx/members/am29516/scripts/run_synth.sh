#!/bin/sh
set -eu
SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
DESIGN_DIR=$(dirname "$SCRIPT_DIR")
mkdir -p "$DESIGN_DIR/work/synth"
# -noabc: abc mapping of the 16x16 multiplier array does not converge
# in practical time; the structural gate is check -assert on the
# generic cells (the sibling multiplier members document the same)
yosys -p "read_verilog -sv $DESIGN_DIR/src/amd_am29516.sv; hierarchy -check -top amd_am29516; synth -top amd_am29516 -noabc; check -assert; stat" \
    > "$DESIGN_DIR/work/synth/synth.log" 2>&1
tail -35 "$DESIGN_DIR/work/synth/synth.log"
