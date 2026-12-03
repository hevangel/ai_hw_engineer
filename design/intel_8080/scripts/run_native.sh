#!/bin/sh
# Native-bus timing regression: table regeneration check, machine-cycle/T-state sweep of all
# 256 encodings, directed READY/HOLD/HALT/INT/RESET tests, and negative controls.
set -eu
SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
DESIGN_DIR=$(dirname "$SCRIPT_DIR")
WORK_DIR=${NATIVE_WORK_DIR:-$DESIGN_DIR/work/native}
mkdir -p "$WORK_DIR"
CSV="$DESIGN_DIR/scripts/i8080_timing.csv"

build() { # $1 = dir, $2 = native rtl
    mkdir -p "$1"
    verilator --binary --timing --top-module tb_native -j 4 -Wno-fatal -Wno-WIDTH -MAKEFLAGS CFG_CXXFLAGS_PCH_I=-include \
        --Mdir "$1/obj" -o native -I"$DESIGN_DIR/tb" \
        "$DESIGN_DIR/src/intel_8080_alu.sv" "$DESIGN_DIR/src/intel_8080.sv" "$2" \
        "$DESIGN_DIR/tb/tb_native.sv" > "$1/build.log" 2>&1 || { tail -30 "$1/build.log"; exit 1; }
}
run() { # $1 = dir, $2 = csv, $3 = optional log path
    (cd "$DESIGN_DIR" && "$1/obj/native" +CSV="$2" > "${3:-$1/native.log}" 2>&1) || true
}

# The committed CSV must be exactly what the manual-derived generator produces.
python3 "$SCRIPT_DIR/gen_timing.py" "$WORK_DIR/regen.csv"
cmp -s "$WORK_DIR/regen.csv" "$CSV" || { echo "FAIL: scripts/i8080_timing.csv is stale (run gen_timing.py)"; exit 1; }

build "$WORK_DIR/main" "$DESIGN_DIR/src/intel_8080_native.sv"
run "$WORK_DIR/main" "$CSV"
grep -E '^FAIL' "$WORK_DIR/main/native.log" | head -20 || true
grep -E '^NATIVE TIMING' "$WORK_DIR/main/native.log"
grep -q '^NATIVE TIMING PASSED' "$WORK_DIR/main/native.log"

if [ "${NATIVE_NEGATIVE:-1}" = 1 ]; then
    # Negative control 1: a wrong table entry (CALL 17 -> 16 states) must be rejected.
    sed 's/^CD,"CALL addr",CD,-,M1:MEMR:MEMR:STACKW:STACKW,5:3:3:3:3,17,M1:MEMR:MEMR:STACKW:STACKW,5:3:3:3:3,17/CD,"CALL addr",CD,-,M1:MEMR:MEMR:STACKW:STACKW,5:3:3:3:2,16,M1:MEMR:MEMR:STACKW:STACKW,5:3:3:3:2,16/' "$CSV" > "$WORK_DIR/bad.csv"
    cmp -s "$WORK_DIR/bad.csv" "$CSV" && { echo "FAIL: negative control CSV unchanged"; exit 1; }
    run "$WORK_DIR/main" "$WORK_DIR/bad.csv" "$WORK_DIR/wrong_table.log"
    grep -q '^NATIVE TIMING FAILED' "$WORK_DIR/wrong_table.log" || { echo "FAIL: wrong table accepted"; exit 1; }
    # Negative control 2: a wrong sequencer (PUSH loses its T5) must be rejected.
    sed "s/c\[2:0\]==3'd5 || c\[2:0\]==3'd7/c[2:0]==3'd7/" "$DESIGN_DIR/src/intel_8080_native.sv" > "$WORK_DIR/native_bad.sv"
    sed -i "s/(c\[7:6\]==2'b11 \&\& (c\[2:0\]==3'd0 || c\[2:0\]==3'd4 || c\[2:0\]==3'd5 || c\[2:0\]==3'd7))/(c[7:6]==2'b11 \&\& (c[2:0]==3'd0 || c[2:0]==3'd4 || c[2:0]==3'd7))/" "$WORK_DIR/native_bad.sv"
    cmp -s "$WORK_DIR/native_bad.sv" "$DESIGN_DIR/src/intel_8080_native.sv" && { echo "FAIL: negative control RTL unchanged"; exit 1; }
    build "$WORK_DIR/neg" "$WORK_DIR/native_bad.sv"
    run "$WORK_DIR/neg" "$CSV"
    grep -q '^NATIVE TIMING FAILED' "$WORK_DIR/neg/native.log" || { echo "FAIL: wrong sequencer accepted"; exit 1; }
    echo "NATIVE negative controls rejected (wrong table, wrong sequencer)"
fi
