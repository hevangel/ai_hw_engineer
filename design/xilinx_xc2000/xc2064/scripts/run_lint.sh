#!/bin/sh
# Verilator -Wall lint of the synthesizable XC2064 sources.
set -eu
SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
S=$(dirname "$SCRIPT_DIR")/src
echo "=== Verilator lint ==="
${VERILATOR:-verilator} --lint-only -Wall "$S/xc2064_pkg.sv" "$S/xc2064_cfg_map.sv" "$S/xc2064_clb.sv" \
    "$S/xc2064_iob.sv" "$S/xc2064_config.sv" "$S/xc2064_blocks.sv" --top-module xc2064_blocks
echo "=== Verilator lint: full chip ==="
${VERILATOR:-verilator} --lint-only -Wall "$S/xc2064_pkg.sv" "$S/xc2064_cfg_map.sv" "$S/xc2064_clb.sv" \
    "$S/xc2064_iob.sv" "$S/xc2064_config.sv" "$S/xc2064_blocks.sv" "$S/xc2064_route.sv" "$S/xc2064.sv" \
    --top-module xc2064
echo "=== Verilator lint: full chip, timing simulation variant ==="
${VERILATOR:-verilator} --lint-only --timing --timescale-override 1ns/1ps -Wall -DXC2064_TIMING \
    "$S/xc2064_pkg.sv" "$S/xc2064_cfg_map.sv" "$S/xc2064_clb.sv" "$S/xc2064_iob.sv" "$S/xc2064_config.sv" \
    "$S/xc2064_blocks.sv" "$S/xc2064_route.sv" "$S/xc2064.sv" --top-module xc2064
echo "=== lint PASSED ==="
