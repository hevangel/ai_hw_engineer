#!/bin/sh
# Yosys hierarchy check and generic synthesis for Intel 80188.
set -eu
SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
DESIGN_DIR=$(dirname "$SCRIPT_DIR")
SHARED_SRC="$DESIGN_DIR/../intel_80186/src"
SRC="$DESIGN_DIR/src"
OUT="$DESIGN_DIR/work/synth"
mkdir -p "$OUT"

yosys -l "$OUT/yosys.log" -q -p "
    read_verilog -sv -I$SHARED_SRC -I$SRC \
        $SHARED_SRC/intel_80186_pkg.sv \
        $SHARED_SRC/intel_80186_alu.sv \
        $SHARED_SRC/intel_80186_shift.sv \
        $SHARED_SRC/intel_80186_muldiv.sv \
        $SHARED_SRC/intel_80186_eu.sv \
        $SHARED_SRC/intel_80186_clkgen.sv \
        $SHARED_SRC/intel_80186_cs.sv \
        $SHARED_SRC/intel_80186_timers.sv \
        $SHARED_SRC/intel_80186_dma.sv \
        $SHARED_SRC/intel_80186_pic.sv \
        $SHARED_SRC/intel_80186_pcb.sv \
        $SRC/intel_80188_biu.sv \
        $SRC/intel_80188_chip.sv
    hierarchy -check -top intel_80188_chip
    proc; opt; memory; opt; check -assert
    stat -top intel_80188_chip
"
if grep -q '\$dlatch' "$OUT/yosys.log"; then
    echo "FAIL: inferred latch detected in intel_80188_chip" >&2
    exit 1
fi
grep -A 25 "=== intel_80188_chip ===" "$OUT/yosys.log" || true
echo "=== Intel 80188 Yosys synthesis PASSED (0 latches) ==="
