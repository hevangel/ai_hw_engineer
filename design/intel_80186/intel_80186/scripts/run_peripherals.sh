#!/bin/sh
# Build and run the native 68-pin Intel 80186 peripheral & monitor ROM suite.
set -eu
export CCACHE_DISABLE=1
SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
DESIGN_DIR=$(dirname "$SCRIPT_DIR")
SRC="$DESIGN_DIR/src"
OUT="$DESIGN_DIR/work/chip_build"
ROM="$DESIGN_DIR/work/firmware/monitor_80186.bin"
mkdir -p "$OUT" "$DESIGN_DIR/work/firmware"

python3 "$DESIGN_DIR/tb/firmware/monitor_80186.py" "$ROM"

echo "== building intel_80186_chip runner =="
verilator --cc --exe --build -O2 -Wno-fatal -j 4 --top-module intel_80186_chip \
    -Mdir "$OUT" -o runner \
    "$SRC/intel_80186_pkg.sv" \
    "$SRC/intel_80186_alu.sv" \
    "$SRC/intel_80186_shift.sv" \
    "$SRC/intel_80186_muldiv.sv" \
    "$SRC/intel_80186_eu.sv" \
    "$SRC/intel_80186_clkgen.sv" \
    "$SRC/intel_80186_cs.sv" \
    "$SRC/intel_80186_timers.sv" \
    "$SRC/intel_80186_dma.sv" \
    "$SRC/intel_80186_pic.sv" \
    "$SRC/intel_80186_pcb.sv" \
    "$SRC/intel_80186_biu.sv" \
    "$SRC/intel_80186_chip.sv" \
    "$DESIGN_DIR/tb/tb_peripherals.cpp" > "$OUT/build.log" 2>&1 || { tail -40 "$OUT/build.log"; exit 1; }

echo "== running native 80186 peripheral checks =="
"$OUT/runner" --peripherals
echo "== running self-checking monitor_80186 ROM on native pins =="
"$OUT/runner" --monitor "$ROM"
echo "=== Intel 80186 peripheral & monitor ROM verification PASSED ==="
