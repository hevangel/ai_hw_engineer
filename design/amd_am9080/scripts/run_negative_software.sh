#!/bin/sh
# Negative control for the console-only software gate: the ALU parity flag is inverted in a
# copy of the RTL and the gate must report a failure (hash or console mismatch).
set -eu
SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
DESIGN_DIR=$(dirname "$SCRIPT_DIR")
WORK_DIR="$DESIGN_DIR/work/software/negative"
mkdir -p "$WORK_DIR"
sed 's/flags_o\[2\] = ~^result;/flags_o[2] = ^result;/' "$DESIGN_DIR/src/amd_am9080_alu.sv" > "$WORK_DIR/amd_am9080_alu_mutant.sv"
if cmp -s "$WORK_DIR/amd_am9080_alu_mutant.sv" "$DESIGN_DIR/src/amd_am9080_alu.sv"; then
    echo 'ERROR: mutation did not apply' >&2; exit 1
fi
if RUN_TIMEOUT=300 MAXRET=40000000 sh "$SCRIPT_DIR/run_console.sh" "$DESIGN_DIR/work/software/CPUTEST.COM" CPUTEST \
    "$WORK_DIR" "$WORK_DIR/amd_am9080_alu_mutant.sv" > "$WORK_DIR/result.log" 2>&1; then
    echo 'ERROR: software gate accepted a parity-inverted RTL' >&2; exit 1
fi
echo "Negative control PASSED: gate rejected parity-inverted RTL ($(grep -m1 FAIL "$WORK_DIR/result.log"))"
