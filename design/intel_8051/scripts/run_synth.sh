#!/bin/sh
set -eu
SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
DESIGN_DIR=$(dirname "$SCRIPT_DIR")
SRC="$DESIGN_DIR/src"
OUT="$DESIGN_DIR/work/synth"
mkdir -p "$OUT"

yosys -l "$OUT/yosys.log" -q -p "
    read_verilog -sv -I$SRC $SRC/intel_8051_core.sv
    hierarchy -check -top intel_8051_core
    proc; opt; memory; opt; check -assert
    stat -top intel_8051_core
"
if grep -q '\$dlatch' "$OUT/yosys.log"; then
    echo "FAIL: inferred latch detected in intel_8051_core" >&2
    exit 1
fi
grep -A 20 "=== intel_8051_core ===" "$OUT/yosys.log" || true
echo "=== Intel 8051 Yosys synthesis PASSED (0 latches) ==="
