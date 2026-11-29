#!/bin/sh
set -eu
SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
DESIGN_DIR=$(dirname "$SCRIPT_DIR")
WORK_DIR="$DESIGN_DIR/work/formal"
mkdir -p "$WORK_DIR"
cd "$DESIGN_DIR/formal"
for task in bmc prove cover; do
  sby -f -d "$WORK_DIR/$task" amd_am29c334.sby "$task" 2>&1 | tee "$WORK_DIR/${task}.log"
  grep -q 'DONE (PASS' "$WORK_DIR/${task}.log"
done
