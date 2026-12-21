#!/bin/sh
set -eu
SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
DESIGN_DIR=$(dirname "$SCRIPT_DIR")
WORK_DIR="$DESIGN_DIR/work/formal"
mkdir -p "$WORK_DIR"

echo "=== [roland_lapc_i] Running SymbiYosys formal (bmc, prove, cover) ==="
cd "$DESIGN_DIR/formal"
sby -f --prefix "$WORK_DIR/roland_lapc_i" roland_lapc_i.sby
