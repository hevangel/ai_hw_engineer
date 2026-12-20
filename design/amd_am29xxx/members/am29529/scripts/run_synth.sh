#!/bin/sh
set -eu
SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
DESIGN_DIR=$(dirname "$SCRIPT_DIR")
BASE_DIR="$(dirname "$DESIGN_DIR")/am29526"
mkdir -p "$DESIGN_DIR/work/synth"
yosys -p "read_verilog -sv $BASE_DIR/src/amd_am29526.sv $DESIGN_DIR/src/amd_am29529.sv; hierarchy -check -top amd_am29529; synth -top amd_am29529 -noabc; check -assert; stat" \
    > "$DESIGN_DIR/work/synth/synth.log" 2>&1
tail -35 "$DESIGN_DIR/work/synth/synth.log"
