#!/bin/sh
set -eu
SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
DESIGN_DIR=$(dirname "$SCRIPT_DIR")
YM2_DIR="$DESIGN_DIR/../yamaha_ym3812"
WORK_DIR="$DESIGN_DIR/work/synth"
mkdir -p "$WORK_DIR"

echo "=== [yamaha_ymf262] Running Yosys synthesis ==="
yosys -p "read_verilog -sv $YM2_DIR/src/ym3812_tables_pkg.sv $YM2_DIR/src/ym3812_dac_enc.sv $DESIGN_DIR/src/yamaha_ymf262.sv; synth -top yamaha_ymf262; stat" > "$WORK_DIR/synth.log" 2>&1
tail -n 25 "$WORK_DIR/synth.log"
