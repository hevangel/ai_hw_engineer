#!/bin/sh
set -eu
export CCACHE_DISABLE=1
SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
FAM_DIR=$(dirname "$SCRIPT_DIR")
DESIGN_ROOT=$(dirname "$FAM_DIR")
OUT="$FAM_DIR/work/sim"
mkdir -p "$OUT/m30" "$OUT/m31"

verilator --cc -O2 -Wno-fatal -j 4 --top-module intel_82230 -Mdir "$OUT/m30" \
    "$DESIGN_ROOT/intel_8259/src/intel_8259.sv" \
    "$FAM_DIR/intel_82230/src/intel_82230.sv" > "$OUT/b30.log" 2>&1
make -C "$OUT/m30" -f Vintel_82230.mk -j 4 > "$OUT/m30.log" 2>&1

verilator --cc -O2 -Wno-fatal -j 4 --top-module intel_82231 -Mdir "$OUT/m31" \
    "$DESIGN_ROOT/intel_8253_8254/src/intel_8253_8254.sv" \
    "$DESIGN_ROOT/intel_8237/src/intel_8237.sv" \
    "$FAM_DIR/intel_82231/src/intel_82231.sv" > "$OUT/b31.log" 2>&1
make -C "$OUT/m31" -f Vintel_82231.mk -j 4 > "$OUT/m31.log" 2>&1

g++ -O2 -I"$OUT/m30" -I"$OUT/m31" -I/opt/verilator/share/verilator/include \
    -I/opt/verilator/share/verilator/include/vltstd \
    "$FAM_DIR/tb/tb_at_chipset.cpp" \
    "$OUT/m30/Vintel_82230__ALL.a" "$OUT/m31/Vintel_82231__ALL.a" \
    /opt/verilator/share/verilator/include/verilated.cpp \
    /opt/verilator/share/verilator/include/verilated_threads.cpp \
    -o "$OUT/runner"
"$OUT/runner"
echo "=== Intel 82230 + 82231 integration simulation PASSED ==="
