#!/bin/sh
set -eu
SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
DESIGN_DIR=$(dirname "$SCRIPT_DIR")
WORK_DIR="$DESIGN_DIR/work/synth"
mkdir -p "$WORK_DIR"

echo "=== [yamaha_ym3812] Running Yosys synthesis ==="
yosys -p "read_verilog -sv $DESIGN_DIR/src/ym3812_tables_pkg.sv $DESIGN_DIR/src/ym3812_dac_enc.sv $DESIGN_DIR/src/yamaha_ym3812.sv; synth -top yamaha_ym3812; stat" > "$WORK_DIR/synth.log" 2>&1
tail -n 30 "$WORK_DIR/synth.log"
