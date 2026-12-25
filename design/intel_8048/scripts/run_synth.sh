#!/bin/sh
set -eu
SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
DESIGN_DIR=$(dirname "$SCRIPT_DIR")
SRC="$DESIGN_DIR/src"
OUT="$DESIGN_DIR/work/synth"
mkdir -p "$OUT"

yosys -l "$OUT/yosys.log" -q -p "
    read_verilog -sv -I$SRC $SRC/intel_8048_core.sv
    chparam -set EXT_ROM 1 intel_8048_core
    hierarchy -check -top intel_8048_core
    proc; opt; memory; opt; check -assert
    stat -top intel_8048_core
"
if grep -q '\$dlatch' "$OUT/yosys.log"; then
    echo "FAIL: inferred latch detected in intel_8048_core" >&2
    exit 1
fi
grep -A 20 "=== intel_8048_core ===" "$OUT/yosys.log" || true
echo "=== Intel 8048 Yosys synthesis PASSED (0 latches) ==="
