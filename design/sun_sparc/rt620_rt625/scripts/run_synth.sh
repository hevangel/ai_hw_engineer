#!/bin/sh
# Yosys 0.33 synthesis check for TI RT620/RT625 (Ross hyperSPARC (RT620/RT625))
set -eu

SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
DESIGN_DIR=$(dirname "$SCRIPT_DIR")

echo "=== Yosys synthesis check ==="
yosys -p "
    read_verilog -sv -DSYNTHESIS -I$DESIGN_DIR/src \
        $DESIGN_DIR/src/rt620_rt625_regfile.sv \
        $DESIGN_DIR/src/rt620_rt625_alu.sv \
        $DESIGN_DIR/src/rt620_rt625_muldiv.sv \
        $DESIGN_DIR/src/rt620_rt625_core.sv;
    hierarchy -check -top rt620_rt625_core;
    proc; opt; fsm; opt; memory; opt;
    check -assert;
    stat
"
echo "Yosys synthesis check PASSED"
