#!/bin/sh
# Yosys generic synthesis of the XC2064 model (top xc2064 and the CLB/IOB primitives).
set -eu
SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
DESIGN_DIR=$(dirname "$SCRIPT_DIR")
WORK="$DESIGN_DIR/work/synth"
YOSYS=${YOSYS:-yosys}
mkdir -p "$WORK"
S="$DESIGN_DIR/src"
SRCS="$S/xc2064_pkg.sv $S/xc2064_cfg_map.sv $S/xc2064_clb.sv $S/xc2064_iob.sv $S/xc2064_config.sv $S/xc2064_blocks.sv \
$S/xc2064_route.sv $S/xc2064.sv"
for top in ${TOPS:-xc2064_clb xc2064_iob xc2064_config xc2064_blocks xc2064_route xc2064}; do
    echo "=== Yosys synthesis: $top ==="
    # The complete chip is kept hierarchical: flattening it exceeds the 4 GB address space of
    # the WebAssembly (YoWASP) build of Yosys.
    if [ "$top" = xc2064 ]; then FLAT=; else FLAT=-flatten; fi
    # shellcheck disable=SC2086
    $YOSYS -q -l "$WORK/$top.log" -p "read_verilog -sv $SRCS; hierarchy -check -top $top; \
        synth $FLAT -top $top; check -assert -noinit; tee -o $WORK/$top.stat stat; \
        write_json $WORK/$top.json"
    grep -q 'End of script' "$WORK/$top.log"
    grep -E 'Number of cells|cells$' "$WORK/$top.stat" | head -1
done
echo "=== synthesis PASSED ==="
