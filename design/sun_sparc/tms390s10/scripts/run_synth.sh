#!/bin/sh
# Yosys 0.33 synthesis check for TI TMS390S10 (microSPARC / Tsunami)
set -eu

SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
DESIGN_DIR=$(dirname "$SCRIPT_DIR")

echo "=== Yosys synthesis check ==="
yosys -p "
    read_verilog -sv -DSYNTHESIS -I$DESIGN_DIR/src \
        $DESIGN_DIR/src/tms390s10_regfile.sv \
        $DESIGN_DIR/src/tms390s10_alu.sv \
        $DESIGN_DIR/src/tms390s10_muldiv.sv \
        $DESIGN_DIR/src/tms390s10_core.sv;
    hierarchy -check -top tms390s10_core;
    proc; opt; fsm; opt; memory; opt;
    check -assert;
    stat
"
echo "Yosys synthesis check PASSED"
