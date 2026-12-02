#!/bin/sh
set -eu
SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
DESIGN_DIR=$(dirname "$SCRIPT_DIR")
WORK_DIR="$DESIGN_DIR/work/formal"
mkdir -p "$WORK_DIR"
# SBY resolves [files] relative to invocation directory; keep outputs in work/formal
cd "$DESIGN_DIR/formal"
sby -f -d "$WORK_DIR/amd_am29332_bmc" amd_am29332.sby bmc 2>&1 | tee "$WORK_DIR/bmc.log"
sby -f -d "$WORK_DIR/amd_am29332_prove" amd_am29332.sby prove 2>&1 | tee "$WORK_DIR/prove.log"
sby -f -d "$WORK_DIR/amd_am29332_cover" amd_am29332.sby cover 2>&1 | tee "$WORK_DIR/cover.log"
grep -q 'PASS' "$WORK_DIR/bmc.log"
grep -q 'PASS' "$WORK_DIR/prove.log"
grep -q 'PASS' "$WORK_DIR/cover.log"
