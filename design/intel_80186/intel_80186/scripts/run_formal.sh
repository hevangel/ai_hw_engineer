#!/bin/sh
set -eu
SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
DESIGN_DIR=$(dirname "$SCRIPT_DIR")
FORMAL_DIR=$DESIGN_DIR/formal
WORK_DIR=$DESIGN_DIR/work/formal
mkdir -p "$WORK_DIR"
cd "$FORMAL_DIR"
for cfg in "$FORMAL_DIR"/*.sby; do
  name=$(basename "$cfg" .sby)
  echo "=== SBY: $name ==="
  sby -f --prefix "$WORK_DIR/$name" "$cfg"
done
echo "=== All Intel 80186 formal proofs PASSED ==="
