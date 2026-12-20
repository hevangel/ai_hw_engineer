#!/bin/sh
set -eu
SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
DESIGN_DIR=$(dirname "$SCRIPT_DIR")
mkdir -p "$DESIGN_DIR/work/lint"
echo "=== am29c334: oracle self-check ==="
python3 "$SCRIPT_DIR/generate_oracle.py" --check-table
echo "=== am29c334: lint ==="
verilator --lint-only -Wall --top-module amd_am29c334 "$DESIGN_DIR/src/amd_am29c334.sv" | tee "$DESIGN_DIR/work/lint/rtl.log"
echo "=== am29c334: formal (bmc, prove, cover) ==="
sh "$SCRIPT_DIR/run_formal.sh"
echo "=== am29c334: lockstep simulation ==="
sh "$SCRIPT_DIR/run_sim.sh"
echo "=== am29c334: synthesis ==="
sh "$SCRIPT_DIR/run_synth.sh"
echo '=== Am29C334 complete verification PASSED ==='
