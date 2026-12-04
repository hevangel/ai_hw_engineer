#!/bin/sh
set -eu
SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
DESIGN_DIR=$(dirname "$SCRIPT_DIR")
WORK_DIR="$DESIGN_DIR/work/coverage"
export WORK_DIR
sh "$SCRIPT_DIR/run_sim.sh" --coverage
verilator_coverage --write "$WORK_DIR/coverage.dat" \
    "$WORK_DIR/rev0/coverage.dat" "$WORK_DIR/rev1/coverage.dat"
verilator_coverage --annotate "$WORK_DIR/annotated" "$WORK_DIR/coverage.dat"
