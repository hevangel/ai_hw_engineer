#!/bin/sh
set -eu
SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
DESIGN_DIR=$(dirname "$SCRIPT_DIR")
mkdir -p "$DESIGN_DIR/work/formal"
cd "$DESIGN_DIR/formal"

sby --prefix "$DESIGN_DIR/work/formal/intel_8085" -f intel_8085.sby
sby --prefix "$DESIGN_DIR/work/formal/intel_8085_chip" -f intel_8085_chip.sby
echo "=== All Intel 8085 formal proofs PASSED ==="
