#!/bin/sh
set -eu
SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
DESIGN_DIR=$(dirname "$SCRIPT_DIR")
echo "=== am29337: transcription guard (Tables 1/2, EN, cascade vs model) ==="
python3 "$SCRIPT_DIR/generate_oracle.py" --check-table
echo "=== am29337: lint ==="
verilator --lint-only -Wall --top-module amd_am29337 "$DESIGN_DIR/src/amd_am29337.sv"
echo "=== am29337: formal (bmc, prove, cover) ==="
sh "$SCRIPT_DIR/run_formal.sh"
echo "=== am29337: lockstep simulation ==="
sh "$SCRIPT_DIR/run_sim.sh"
echo "=== am29337: synthesis ==="
sh "$SCRIPT_DIR/run_synth.sh" > /dev/null
echo "=== am29337: all gates passed ==="
