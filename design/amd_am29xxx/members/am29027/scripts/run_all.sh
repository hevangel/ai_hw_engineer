#!/bin/sh
# Am29027 verification entry point: all gates in one run.
set -eu
SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
DESIGN_DIR=$(dirname "$SCRIPT_DIR")
echo "== am29027: oracle transcription guard"
python3 "$SCRIPT_DIR/generate_oracle.py" --check-table
echo "== am29027: lint"
verilator --lint-only -Wall "$DESIGN_DIR/src/amd_am29027_pkg.sv" \
 "$DESIGN_DIR/src/amd_am29027_alu.sv" "$DESIGN_DIR/src/amd_am29027.sv" \
 --top-module amd_am29027
echo "== am29027: formal"
"$SCRIPT_DIR/run_formal.sh"
echo "== am29027: simulation"
"$SCRIPT_DIR/run_sim.sh"
echo "== am29027: synthesis"
"$SCRIPT_DIR/run_synth.sh"
echo "== am29027: all gates green"
