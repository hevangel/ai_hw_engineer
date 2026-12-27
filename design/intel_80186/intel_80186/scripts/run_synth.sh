#!/bin/sh
# Yosys hierarchy check and generic synthesis for Intel 80186.
set -eu
SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
DESIGN_DIR=$(dirname "$SCRIPT_DIR")
SRC="$DESIGN_DIR/src"
OUT="$DESIGN_DIR/work/synth"
mkdir -p "$OUT"

yosys -l "$OUT/yosys.log" -q -p "
    read_verilog -sv -I$SRC \
        $SRC/intel_80186_pkg.sv \
        $SRC/intel_80186_alu.sv \
        $SRC/intel_80186_shift.sv \
        $SRC/intel_80186_muldiv.sv \
        $SRC/intel_80186_eu.sv \
        $SRC/intel_80186_clkgen.sv \
        $SRC/intel_80186_cs.sv \
        $SRC/intel_80186_timers.sv \
        $SRC/intel_80186_dma.sv \
        $SRC/intel_80186_pic.sv \
        $SRC/intel_80186_pcb.sv \
        $SRC/intel_80186_biu.sv \
        $SRC/intel_80186_chip.sv
    hierarchy -check -top intel_80186_chip
    proc; opt; memory; opt; check -assert
    stat -top intel_80186_chip
"
if grep -q '\$dlatch' "$OUT/yosys.log"; then
    echo "FAIL: inferred latch detected in intel_80186_chip" >&2
    exit 1
fi
grep -A 25 "=== intel_80186_chip ===" "$OUT/yosys.log" || true
echo "=== Intel 80186 Yosys synthesis PASSED (0 latches) ==="
