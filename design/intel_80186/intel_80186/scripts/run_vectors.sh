#!/bin/sh
# Independent-oracle EU regression: physical 8086 + 80286 captures and the
# directed 80186 delta suite, with zero Verilator public backdoors.
set -eu
export CCACHE_DISABLE=1
SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
DESIGN_DIR=$(dirname "$SCRIPT_DIR")
SRC="$DESIGN_DIR/src"
OUT="$DESIGN_DIR/work/vectors_build"
mkdir -p "$OUT"

if [ ! -s "$DESIGN_DIR/work/vectors_8086.bin" ] || [ ! -s "$DESIGN_DIR/work/vectors_80286.bin" ]; then
    echo "== preparing pinned physical-chip vectors =="
    python3 "$SCRIPT_DIR/prepare_vectors.py"
fi

echo "== building the EU runner =="
verilator --cc --exe --build -O2 -Wno-fatal -j 4 --top-module intel_80186_eu \
    -Mdir "$OUT" -o runner \
    "$SRC/intel_80186_pkg.sv" "$SRC/intel_80186_alu.sv" "$SRC/intel_80186_shift.sv" \
    "$SRC/intel_80186_muldiv.sv" "$SRC/intel_80186_eu.sv" \
    "$DESIGN_DIR/tb/tb_vectors.cpp" > "$OUT/build.log" 2>&1 || { tail -40 "$OUT/build.log"; exit 1; }

echo "== SingleStepTests/8086 physical captures =="
"$OUT/runner" --vectors "$DESIGN_DIR/work/vectors_8086.bin"
echo "== SingleStepTests/80286 real-mode captures (80186 additions) =="
"$OUT/runner" --vectors "$DESIGN_DIR/work/vectors_80286.bin"
echo "== directed 80186 delta suite =="
"$OUT/runner" --delta
echo "=== Intel 80186 EU independent-oracle regression PASSED ==="
