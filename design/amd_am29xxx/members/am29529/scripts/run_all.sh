#!/bin/sh
set -eu
SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
DESIGN_DIR=$(dirname "$SCRIPT_DIR")
BASE_DIR="$(dirname "$DESIGN_DIR")/am29526"
echo "=== am29529: transcription guard ==="
python3 "$BASE_DIR/scripts/generate_oracle.py" --cos --lsb --check-table
echo "=== am29529: lint ==="
verilator --lint-only -Wall --top-module amd_am29529 "$BASE_DIR/src/amd_am29526.sv" "$DESIGN_DIR/src/amd_am29529.sv"
echo "=== am29529: formal (bmc, prove, cover) ==="
sh "$SCRIPT_DIR/run_formal.sh"
echo "=== am29529: exhaustive simulation ==="
sh "$SCRIPT_DIR/run_sim.sh"
echo "=== am29529: synthesis ==="
sh "$SCRIPT_DIR/run_synth.sh" > /dev/null
echo "=== am29529: all gates passed ==="
