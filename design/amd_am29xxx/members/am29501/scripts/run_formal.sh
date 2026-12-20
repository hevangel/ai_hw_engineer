#!/bin/sh
set -eu
SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
DESIGN_DIR=$(dirname "$SCRIPT_DIR")
WORK_DIR="$DESIGN_DIR/work/formal"
mkdir -p "$WORK_DIR"
# SBY resolves [files] relative to the invocation directory
cd "$DESIGN_DIR/formal"
sby -f amd_am29501a.sby bmc 2>&1 | tee bmc.log
sby -f amd_am29501a.sby cover 2>&1 | tee cover.log
grep -q 'PASS' bmc.log
grep -q 'PASS' cover.log
