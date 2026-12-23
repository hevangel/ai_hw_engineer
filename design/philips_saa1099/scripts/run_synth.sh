#!/bin/sh
set -eu
SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
DESIGN_DIR=$(dirname "$SCRIPT_DIR")
WORK_DIR="$DESIGN_DIR/work/synth"
mkdir -p "$WORK_DIR"

echo "=== [philips_saa1099] Running Yosys synthesis ==="
yosys -p "read_verilog -sv $DESIGN_DIR/src/philips_saa1099.sv; synth -top philips_saa1099; stat" > "$WORK_DIR/synth.log" 2>&1
tail -n 25 "$WORK_DIR/synth.log"
