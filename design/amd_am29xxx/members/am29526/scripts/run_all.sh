#!/bin/sh
set -eu
SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
DESIGN_DIR=$(dirname "$SCRIPT_DIR")
echo "=== am29526: transcription guard ==="
python3 "$SCRIPT_DIR/generate_oracle.py" --check-table
echo "=== am29526: lint ==="
verilator --lint-only -Wall --top-module amd_am29526 "$DESIGN_DIR/src/amd_am29526.sv"
echo "=== am29526: formal (bmc, prove, cover) ==="
sh "$SCRIPT_DIR/run_formal.sh"
echo "=== am29526: exhaustive simulation ==="
sh "$SCRIPT_DIR/run_sim.sh"
echo "=== am29526: synthesis ==="
sh "$SCRIPT_DIR/run_synth.sh" > /dev/null
echo "=== am29526: all gates passed ==="
