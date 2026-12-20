#!/bin/sh
set -eu
SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
DESIGN_DIR=$(dirname "$SCRIPT_DIR")
echo "=== am29521: transcription guard (instruction control, register select) ==="
python3 "$SCRIPT_DIR/generate_oracle.py" --variant-9521 --check-table
echo "=== am29521: lint ==="
verilator --lint-only -Wall --top-module amd_am29521 "$DESIGN_DIR/src/amd_am29521.sv"
echo "=== am29521: formal (bmc, prove, cover) ==="
sh "$SCRIPT_DIR/run_formal.sh"
echo "=== am29521: lockstep simulation ==="
sh "$SCRIPT_DIR/run_sim.sh"
echo "=== am29521: synthesis ==="
sh "$SCRIPT_DIR/run_synth.sh" > /dev/null
echo "=== am29521: all gates passed ==="
