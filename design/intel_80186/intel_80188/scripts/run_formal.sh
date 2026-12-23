#!/bin/sh
set -eu
SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
DESIGN_DIR=$(dirname "$SCRIPT_DIR")
WORK_DIR=$DESIGN_DIR/work/formal
mkdir -p "$WORK_DIR"
cd "$DESIGN_DIR/formal"
echo "=== SBY: intel_80188_biu ==="
sby -f --prefix "$WORK_DIR/intel_80188_biu" "$DESIGN_DIR/formal/intel_80188_biu.sby"
echo "=== All Intel 80188 formal proofs PASSED ==="
