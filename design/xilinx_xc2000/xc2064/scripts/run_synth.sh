#!/bin/sh
# Yosys generic synthesis of the XC2064 model (top xc2064 and the CLB/IOB primitives).
set -eu
SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
DESIGN_DIR=$(dirname "$SCRIPT_DIR")
WORK="$DESIGN_DIR/work/synth"
YOSYS=${YOSYS:-yosys}
mkdir -p "$WORK"
S="$DESIGN_DIR/src"
SRCS="$S/xc2064_pkg.sv $S/xc2064_cfg_map.sv $S/xc2064_clb.sv $S/xc2064_iob.sv $S/xc2064_config.sv $S/xc2064_blocks.sv"
for top in xc2064_clb xc2064_iob xc2064_config xc2064_blocks; do
    echo "=== Yosys synthesis: $top ==="
    # shellcheck disable=SC2086
    $YOSYS -q -l "$WORK/$top.log" -p "read_verilog -sv $SRCS; hierarchy -check -top $top; \
        synth -flatten -top $top; check -assert -noinit; tee -o $WORK/$top.stat stat; \
        write_json $WORK/$top.json"
    grep -q 'End of script' "$WORK/$top.log"
    grep -E 'Number of cells|cells$' "$WORK/$top.stat" | head -1
done
echo "=== synthesis PASSED ==="
