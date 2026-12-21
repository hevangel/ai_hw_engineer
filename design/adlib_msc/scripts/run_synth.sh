#!/bin/sh
set -eu
SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
DESIGN_DIR=$(dirname "$SCRIPT_DIR")
YM_DIR="$DESIGN_DIR/../yamaha_ym3812"
WORK_DIR="$DESIGN_DIR/work/synth"
mkdir -p "$WORK_DIR"

echo "=== [adlib_msc] Running Yosys synthesis ==="
yosys -p "read_verilog -sv $YM_DIR/src/ym3812_tables_pkg.sv $YM_DIR/src/ym3812_dac_enc.sv $YM_DIR/src/yamaha_ym3812.sv $DESIGN_DIR/src/adlib_msc.sv; synth -top adlib_msc; stat" > "$WORK_DIR/synth.log" 2>&1
tail -n 30 "$WORK_DIR/synth.log"
