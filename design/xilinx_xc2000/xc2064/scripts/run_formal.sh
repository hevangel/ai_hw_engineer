#!/bin/sh
# SymbiYosys runs for the XC2064 model. Usage: scripts/run_formal.sh [task ...]
# Default tasks: clb_func clb_store clb_cover cfg_prove cfg_cover (see formal/xc2064.sby).
# Needs an SMT solver that accepts current SMT-LIB2; Z3 4.8.12 (Ubuntu 24.04) ran out of
# memory on these models, Z3 5.4.1 (pip install z3-solver) proves them in about a minute.
set -eu
SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
DESIGN_DIR=$(dirname "$SCRIPT_DIR")
SBY=${SBY:-sby}
TASKS=${*:-"clb_func clb_store clb_cover cfg_prove cfg_cover"}
mkdir -p "$DESIGN_DIR/work/formal"
cd "$DESIGN_DIR/formal"
for task in $TASKS; do
    echo "=== XC2064 formal: $task ==="
    $SBY -f -d "$DESIGN_DIR/work/formal/$task" xc2064.sby "$task" > "$DESIGN_DIR/work/formal/$task.log" 2>&1 || {
        tail -20 "$DESIGN_DIR/work/formal/$task.log"; exit 1; }
    grep -E 'summary: (successful|engine)|Reached cover|DONE' "$DESIGN_DIR/work/formal/$task.log" | sed 's/^SBY [0-9:]* //'
done
echo "=== formal PASSED ==="
