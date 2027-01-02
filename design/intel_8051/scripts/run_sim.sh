#!/bin/sh
set -eu
export CCACHE_DISABLE=1
SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
DESIGN_DIR=$(dirname "$SCRIPT_DIR")
SRC="$DESIGN_DIR/src"
OUT="$DESIGN_DIR/work/sim"
mkdir -p "$OUT"

verilator --cc --exe --build -O2 -Wno-fatal -j 4 --top-module intel_8051_core \
    -Mdir "$OUT" -o runner "$SRC/intel_8051_core.sv" "$DESIGN_DIR/tb/tb_8051.cpp" \
    > "$OUT/build.log" 2>&1 || { tail -40 "$OUT/build.log"; exit 1; }
"$OUT/runner"
echo "=== Intel 8051 / 8031 / 8052 simulation PASSED ==="
