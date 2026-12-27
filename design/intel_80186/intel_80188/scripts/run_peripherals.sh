#!/bin/sh
# Build and run the native 68-pin Intel 80188 peripheral & monitor ROM suite.
# Reuses shared EU/peripheral RTL and the shared native C++ bench with -DCHIP_80188.
set -eu
export CCACHE_DISABLE=1
SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
DESIGN_DIR=$(dirname "$SCRIPT_DIR")
SHARED_DIR="$DESIGN_DIR/../intel_80186"
SHARED_SRC="$SHARED_DIR/src"
SRC="$DESIGN_DIR/src"
OUT="$DESIGN_DIR/work/chip_build"
ROM="$DESIGN_DIR/work/firmware/monitor_80186.bin"
mkdir -p "$OUT" "$DESIGN_DIR/work/firmware"

python3 "$SHARED_DIR/tb/firmware/monitor_80186.py" "$ROM"

echo "== building intel_80188_chip runner =="
verilator --cc --exe --build -O2 -Wno-fatal -j 4 --top-module intel_80188_chip \
    -CFLAGS "-DCHIP_80188 -I$SHARED_DIR/tb" \
    -Mdir "$OUT" -o runner \
    "$SHARED_SRC/intel_80186_pkg.sv" \
    "$SHARED_SRC/intel_80186_alu.sv" \
    "$SHARED_SRC/intel_80186_shift.sv" \
    "$SHARED_SRC/intel_80186_muldiv.sv" \
    "$SHARED_SRC/intel_80186_eu.sv" \
    "$SHARED_SRC/intel_80186_clkgen.sv" \
    "$SHARED_SRC/intel_80186_cs.sv" \
    "$SHARED_SRC/intel_80186_timers.sv" \
    "$SHARED_SRC/intel_80186_dma.sv" \
    "$SHARED_SRC/intel_80186_pic.sv" \
    "$SHARED_SRC/intel_80186_pcb.sv" \
    "$SRC/intel_80188_biu.sv" \
    "$SRC/intel_80188_chip.sv" \
    "$SHARED_DIR/tb/tb_peripherals.cpp" > "$OUT/build.log" 2>&1 || { tail -40 "$OUT/build.log"; exit 1; }

echo "== running native 80188 peripheral checks =="
"$OUT/runner" --peripherals
echo "== running self-checking monitor_80186 ROM on native 80188 pins =="
"$OUT/runner" --monitor "$ROM"
echo "=== Intel 80188 peripheral & monitor ROM verification PASSED ==="
