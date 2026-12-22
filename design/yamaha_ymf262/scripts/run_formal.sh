#!/bin/sh
set -eu
SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
DESIGN_DIR=$(dirname "$SCRIPT_DIR")
WORK_DIR="$DESIGN_DIR/work/formal"
mkdir -p "$WORK_DIR"

echo "=== [yamaha_ymf262] Running SymbiYosys formal (bmc, prove, cover) ==="
cd "$DESIGN_DIR/formal"
sby -f --prefix "$WORK_DIR/yamaha_ymf262" yamaha_ymf262.sby
