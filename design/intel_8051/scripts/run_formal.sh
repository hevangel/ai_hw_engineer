#!/bin/sh
set -eu
SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
DESIGN_DIR=$(dirname "$SCRIPT_DIR")
mkdir -p "$DESIGN_DIR/work/formal"
cd "$DESIGN_DIR/formal"
sby --prefix "$DESIGN_DIR/work/formal/intel_8051" -f intel_8051.sby
echo "=== Intel 8051 formal proofs PASSED ==="
