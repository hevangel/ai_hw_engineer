#!/bin/sh
set -eu
SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
DESIGN_DIR=$(dirname "$SCRIPT_DIR")
mkdir -p "$DESIGN_DIR/work/synth"
for rev in 0 1; do
    log="$DESIGN_DIR/work/synth/rev$rev.log"
    yosys -Q -p "read_verilog -sv \"$DESIGN_DIR/src/amd_am9513.sv\"; hierarchy -check -top amd_am9513 -chparam REV_A $rev; synth -top amd_am9513 -noabc; abc -lut 4; check -assert; stat" > "$log" 2>&1 ||
        { tail -60 "$log" >&2; exit 1; }
    tail -25 "$log"
    echo "PASS: REV_A=$rev generic 4-input LUT mapping"
done
