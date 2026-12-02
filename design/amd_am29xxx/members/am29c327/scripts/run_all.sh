#!/bin/sh
set -eu
SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
DESIGN_DIR=$(dirname "$SCRIPT_DIR")
mkdir -p "$DESIGN_DIR/work/lint"
echo "=== am29c327: oracle self-check ==="
python3 "$SCRIPT_DIR/generate_oracle.py" --check-table
echo "=== am29c327: lint ==="
verilator --lint-only -Wall --top-module amd_am29c327 \
  -I"$DESIGN_DIR/src" \
  "$DESIGN_DIR/src/amd_am29c327_dec.sv" \
  "$DESIGN_DIR/src/amd_am29c327_fmul.sv" \
  "$DESIGN_DIR/src/amd_am29c327_fadd.sv" \
  "$DESIGN_DIR/src/amd_am29c327_fenc.sv" \
  "$DESIGN_DIR/src/amd_am29c327_alu.sv" \
  "$DESIGN_DIR/src/amd_am29c327.sv" | tee "$DESIGN_DIR/work/lint/rtl.log"
echo "=== am29c327: formal (bmc, prove, cover) ==="
sh "$SCRIPT_DIR/run_formal.sh"
echo "=== am29c327: differential ALU + lockstep chip simulation ==="
sh "$SCRIPT_DIR/run_sim.sh"
echo "=== am29c327: synthesis ==="
sh "$DESIGN_DIR/scripts/run_synth.sh"
echo '=== Am29C327 complete verification PASSED ==='
