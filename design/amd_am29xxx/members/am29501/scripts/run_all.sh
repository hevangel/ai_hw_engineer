#!/bin/sh
set -eu
SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
DESIGN_DIR=$(dirname "$SCRIPT_DIR")
echo "=== am29501: transcription guard (worked examples vs model) ==="
python3 "$SCRIPT_DIR/generate_oracle.py" --check-table
echo "=== am29501: lint ==="
verilator --lint-only -Wall --top-module amd_am29501a "$DESIGN_DIR/src/amd_am29501a.sv"
echo "=== am29501: formal (bmc, cover) ==="
sh "$SCRIPT_DIR/run_formal.sh"
echo "=== am29501: lockstep simulation ==="
sh "$SCRIPT_DIR/run_sim.sh"
echo "=== am29501: synthesis ==="
sh "$SCRIPT_DIR/run_synth.sh" > /dev/null
echo "=== am29501: all gates passed ==="
