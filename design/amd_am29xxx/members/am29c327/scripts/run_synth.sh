#!/bin/sh
set -eu
SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
DESIGN_DIR=$(dirname "$SCRIPT_DIR")
mkdir -p "$DESIGN_DIR/work/synth"
yosys -p "read_verilog -sv -I$DESIGN_DIR/src $DESIGN_DIR/src/amd_am29c327_dec.sv $DESIGN_DIR/src/amd_am29c327_fmul.sv $DESIGN_DIR/src/amd_am29c327_fadd.sv $DESIGN_DIR/src/amd_am29c327_fenc.sv $DESIGN_DIR/src/amd_am29c327_alu.sv $DESIGN_DIR/src/amd_am29c327.sv; hierarchy -check -top amd_am29c327; proc; flatten; opt; memory; opt; check -assert; stat" \
  > "$DESIGN_DIR/work/synth/synth.log" 2>&1
grep -q 'Found and reported 0 problems.' "$DESIGN_DIR/work/synth/synth.log"
tail -35 "$DESIGN_DIR/work/synth/synth.log"
