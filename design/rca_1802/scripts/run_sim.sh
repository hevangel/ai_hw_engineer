#!/bin/sh
set -e
DIR=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
mkdir -p "$DIR/work/sim"
CCACHE_DISABLE=1 verilator --cc --exe --build -j 0 \
    -Wno-fatal \
    --Mdir "$DIR/work/sim" \
    "$DIR/src/rca_1802.sv" \
    "$DIR/tb/tb_rca_1802.cpp" \
    -o tb_rca_1802
"$DIR/work/sim/tb_rca_1802"
echo "=== RCA 1802 simulation PASSED ==="
