#!/bin/sh
set -eu
SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
DESIGN_DIR=$(dirname "$SCRIPT_DIR")
WORK_DIR="$DESIGN_DIR/work/synth"
mkdir -p "$WORK_DIR"

echo "=== [roland_lapc_i] Running Yosys synthesis ==="
yosys -p "read_verilog -sv $DESIGN_DIR/src/roland_mpu401.sv $DESIGN_DIR/src/roland_la32.sv $DESIGN_DIR/src/roland_lapc_i.sv; synth -top roland_lapc_i; stat" > "$WORK_DIR/synth.log" 2>&1
tail -n 25 "$WORK_DIR/synth.log"
