#!/bin/sh
set -eu
SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
DESIGN_DIR=$(dirname "$SCRIPT_DIR")
BASE_DIR="$(dirname "$DESIGN_DIR")/am29524"
mkdir -p "$DESIGN_DIR/work/synth"
yosys -p "read_verilog -sv $BASE_DIR/src/amd_am29524.sv $DESIGN_DIR/src/amd_am29525.sv; hierarchy -check -top amd_am29525; synth -top amd_am29525; check -assert; stat" \
    > "$DESIGN_DIR/work/synth/synth.log" 2>&1
tail -35 "$DESIGN_DIR/work/synth/synth.log"
