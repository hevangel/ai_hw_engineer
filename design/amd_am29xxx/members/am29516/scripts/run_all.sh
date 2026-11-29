#!/bin/sh
set -eu
SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
DESIGN_DIR=$(dirname "$SCRIPT_DIR")
echo "=== am29516: transcription guard (multiply modes, FA/RND, ports) ==="
python3 "$SCRIPT_DIR/generate_oracle.py" --check-table
echo "=== am29516: lint ==="
verilator --lint-only -Wall --top-module amd_am29516 "$DESIGN_DIR/src/amd_am29516.sv"
echo "=== am29516: formal (bmc, prove, cover) ==="
sh "$SCRIPT_DIR/run_formal.sh"
echo "=== am29516: lockstep simulation ==="
sh "$SCRIPT_DIR/run_sim.sh"
echo "=== am29516: synthesis ==="
sh "$SCRIPT_DIR/run_synth.sh" > /dev/null
echo "=== am29516: all gates passed ==="
