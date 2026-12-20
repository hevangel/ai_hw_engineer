#!/bin/sh
set -eu
SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
DESIGN_DIR=$(dirname "$SCRIPT_DIR")
echo "=== am29510: transcription guard (multiply/round, accumulator, preload) ==="
python3 "$SCRIPT_DIR/generate_oracle.py" --check-table
echo "=== am29510: lint ==="
verilator --lint-only -Wall --top-module amd_am29510 "$DESIGN_DIR/src/amd_am29510.sv"
echo "=== am29510: formal (bmc, prove, cover) ==="
sh "$SCRIPT_DIR/run_formal.sh"
echo "=== am29510: lockstep simulation ==="
sh "$SCRIPT_DIR/run_sim.sh"
echo "=== am29510: synthesis ==="
sh "$SCRIPT_DIR/run_synth.sh" > /dev/null
echo "=== am29510: all gates passed ==="
