#!/bin/sh
set -eu
SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
DESIGN_DIR=$(dirname "$SCRIPT_DIR")
echo "=== am29520: transcription guard (instruction control, register select) ==="
python3 "$SCRIPT_DIR/generate_oracle.py" --check-table
echo "=== am29520: lint ==="
verilator --lint-only -Wall --top-module amd_am29520 "$DESIGN_DIR/src/amd_am29520.sv"
echo "=== am29520: formal (bmc, prove, cover) ==="
sh "$SCRIPT_DIR/run_formal.sh"
echo "=== am29520: lockstep simulation ==="
sh "$SCRIPT_DIR/run_sim.sh"
echo "=== am29520: synthesis ==="
sh "$SCRIPT_DIR/run_synth.sh" > /dev/null
echo "=== am29520: all gates passed ==="
