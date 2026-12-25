#!/bin/sh
set -eu
SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
FAM_DIR=$(dirname "$SCRIPT_DIR")
DESIGN_ROOT=$(dirname "$FAM_DIR")
OUT30="$FAM_DIR/intel_82230/work/synth"
OUT31="$FAM_DIR/intel_82231/work/synth"
mkdir -p "$OUT30" "$OUT31"

yosys -l "$OUT30/yosys.log" -q -p "
    read_verilog -sv $DESIGN_ROOT/intel_8259/src/intel_8259.sv $FAM_DIR/intel_82230/src/intel_82230.sv
    hierarchy -check -top intel_82230
    proc; opt; memory; opt; check -assert
    stat -top intel_82230
"
if grep -q '\$dlatch' "$OUT30/yosys.log"; then echo "FAIL: latch in intel_82230" >&2; exit 1; fi
grep -A 15 "=== intel_82230 ===" "$OUT30/yosys.log" || true

yosys -l "$OUT31/yosys.log" -q -p "
    read_verilog -sv $DESIGN_ROOT/intel_8253_8254/src/intel_8253_8254.sv $DESIGN_ROOT/intel_8237/src/intel_8237.sv $FAM_DIR/intel_82231/src/intel_82231.sv
    hierarchy -check -top intel_82231
    proc; opt; memory; opt; check -assert
    stat -top intel_82231
"
if grep -q '\$dlatch' "$OUT31/yosys.log"; then echo "FAIL: latch in intel_82231" >&2; exit 1; fi
grep -A 15 "=== intel_82231 ===" "$OUT31/yosys.log" || true
echo "=== Intel 82230 / 82231 Yosys synthesis PASSED (0 latches) ==="
