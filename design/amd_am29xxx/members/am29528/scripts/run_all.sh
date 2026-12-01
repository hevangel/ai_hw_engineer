#!/bin/sh
set -eu
SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
DESIGN_DIR=$(dirname "$SCRIPT_DIR")
BASE_DIR="$(dirname "$DESIGN_DIR")/am29526"
echo "=== am29528: transcription guard ==="
python3 "$BASE_DIR/scripts/generate_oracle.py" --cos --check-table
echo "=== am29528: lint ==="
verilator --lint-only -Wall --top-module amd_am29528 "$BASE_DIR/src/amd_am29526.sv" "$DESIGN_DIR/src/amd_am29528.sv"
echo "=== am29528: formal (bmc, prove, cover) ==="
sh "$SCRIPT_DIR/run_formal.sh"
echo "=== am29528: exhaustive simulation ==="
sh "$SCRIPT_DIR/run_sim.sh"
echo "=== am29528: synthesis ==="
sh "$SCRIPT_DIR/run_synth.sh" > /dev/null
echo "=== am29528: all gates passed ==="
