#!/bin/sh
set -eu
SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
DESIGN_DIR=$(dirname "$SCRIPT_DIR")
echo "=== am29325: transcription guard (worked examples vs model) ==="
python3 "$SCRIPT_DIR/generate_oracle.py" --check-table
echo "=== am29325: lint ==="
verilator --lint-only -Wall --top-module amd_am29325 "$DESIGN_DIR/src/amd_am29325.sv"
echo "=== am29325: formal (bmc, prove, cover) ==="
sh "$SCRIPT_DIR/run_formal.sh"
echo "=== am29325: lockstep simulation ==="
sh "$SCRIPT_DIR/run_sim.sh"
echo "=== am29325: synthesis ==="
sh "$SCRIPT_DIR/run_synth.sh" > /dev/null
echo "=== am29325: all gates passed ==="
