#!/bin/sh
# Yosys synthesis check for Fujitsu MB86900 SPARC V7 Integer Unit
set -eu

SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
DESIGN_DIR=$(dirname "$SCRIPT_DIR")

echo "=== Yosys synthesis check ==="
yosys -p "
    read_verilog -sv -I$DESIGN_DIR/src \
        $DESIGN_DIR/src/mb86900_alu.sv \
        $DESIGN_DIR/src/mb86900_core.sv;
    hierarchy -check -top mb86900_core;
    proc;
    check -assert;
    stat
"
echo "Yosys synthesis check PASSED"
