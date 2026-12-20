#!/bin/sh
set -eu
SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
DESIGN_DIR=$(dirname "$SCRIPT_DIR")
# SBY resolves [files] relative to the invocation directory
cd "$DESIGN_DIR/formal"
for task in bmc prove cover; do
    sby -f amd_am29521.sby "$task" 2>&1 | tee "$task.log"
    grep -q 'PASS' "$task.log"
done
