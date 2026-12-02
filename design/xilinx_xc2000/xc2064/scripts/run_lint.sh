#!/bin/sh
# Verilator -Wall lint of the synthesizable XC2064 sources.
set -eu
SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
S=$(dirname "$SCRIPT_DIR")/src
echo "=== Verilator lint ==="
${VERILATOR:-verilator} --lint-only -Wall "$S/xc2064_pkg.sv" "$S/xc2064_cfg_map.sv" "$S/xc2064_clb.sv" \
    "$S/xc2064_iob.sv" "$S/xc2064_config.sv" "$S/xc2064_blocks.sv" --top-module xc2064_blocks
echo "=== lint PASSED ==="
