#!/bin/sh
set -eu
SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
DESIGN_DIR=$(dirname "$SCRIPT_DIR")
mkdir -p "$DESIGN_DIR/work/formal"
cd "$DESIGN_DIR/formal"
for design in intel_8080_alu intel_8080 intel_8080_native; do
    for task in bmc prove cover; do
        echo "=== Intel 8080 formal: $design $task ==="
        sby -f -d "$DESIGN_DIR/work/formal/${design}_$task" "$design.sby" "$task"
    done
done
