#!/bin/sh
set -eu
SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
DESIGN_DIR=$(dirname "$SCRIPT_DIR")
BASE_DIR="$(dirname "$DESIGN_DIR")/am29524"
echo "=== am29525: transcription guard ==="
python3 "$BASE_DIR/scripts/generate_oracle.py" --variant-9525 --check-table
echo "=== am29525: lint ==="
verilator --lint-only -Wall --top-module amd_am29525 "$BASE_DIR/src/amd_am29524.sv" "$DESIGN_DIR/src/amd_am29525.sv"
echo "=== am29525: formal (bmc, prove, cover) ==="
sh "$SCRIPT_DIR/run_formal.sh"
echo "=== am29525: lockstep simulation ==="
sh "$SCRIPT_DIR/run_sim.sh"
echo "=== am29525: synthesis ==="
sh "$SCRIPT_DIR/run_synth.sh" > /dev/null
echo "=== am29525: all gates passed ==="
