#!/bin/sh
# Console-only differential run of one CP/M .COM program: oracle and RTL run to the warm-boot
# exit without per-instruction traces. Compares console bytes, retirement counts and rolling
# state checkpoint hashes (every 2**20 retirements).
# usage: run_console.sh PROGRAM.COM NAME WORK_DIR [ALU.sv CORE.sv]
# env: NATIVE=1 runs the program on the pin-level top intel_8080_native (tb_software -DNATIVE);
#      RUN_TIMEOUT (seconds, default 7200) bounds each simulator run; MAXRET bounds RTL retirements.
set -eu
SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
DESIGN_DIR=$(dirname "$SCRIPT_DIR")
PROGRAM=$1; NAME=$2; WORK_DIR=$3
ALU=${4:-$DESIGN_DIR/src/intel_8080_alu.sv}
CORE=${5:-$DESIGN_DIR/src/intel_8080.sv}
TIMEOUT=${RUN_TIMEOUT:-7200}
mkdir -p "$WORK_DIR"
NATIVE_SRC=""; NATIVE_DEF=""
if [ "${NATIVE:-0}" = 1 ]; then
    NATIVE_SRC="$DESIGN_DIR/src/intel_8080_native.sv"; NATIVE_DEF="+define+NATIVE"
fi
if [ ! -x "$WORK_DIR/oracle_trace" ] || [ "$SCRIPT_DIR/oracle_trace.c" -nt "$WORK_DIR/oracle_trace" ]; then
    gcc -std=c99 -O3 "$SCRIPT_DIR/oracle_trace.c" \
        "$DESIGN_DIR/../amd_am9080/references/superzazu/i8080.c" -o "$WORK_DIR/oracle_trace"
fi
verilator --binary --timing --top-module tb_software -O3 -j 8 \
    -MAKEFLAGS CFG_CXXFLAGS_PCH_I=-include -CFLAGS -O3 \
    --Mdir "$WORK_DIR/obj" -o i8080_console -I"$DESIGN_DIR/tb" $NATIVE_DEF "$ALU" "$CORE" $NATIVE_SRC "$DESIGN_DIR/tb/tb_software.sv" \
    > "$WORK_DIR/build.log" 2>&1 || { tail -20 "$WORK_DIR/build.log"; exit 1; }
PREFIX="$WORK_DIR/$NAME"
start=$(date +%s)
timeout "$TIMEOUT" "$WORK_DIR/oracle_trace" "$PROGRAM" "$PREFIX" --console-only > "$WORK_DIR/$NAME.oracle.log" 2>&1 \
    || { echo "FAIL: $NAME oracle failed or timed out"; tail -3 "$WORK_DIR/$NAME.oracle.log"; exit 1; }
mid=$(date +%s)
timeout "$TIMEOUT" "$WORK_DIR/obj/i8080_console" "+PREFIX=$PREFIX" +CONSOLE_ONLY ${MAXRET:+"+MAXRET=$MAXRET"} \
    > "$WORK_DIR/$NAME.log" 2>&1 \
    || { echo "FAIL: $NAME RTL failed or timed out"; tail -3 "$WORK_DIR/$NAME.log"; exit 1; }
end=$(date +%s)
grep -q 'TEST PASSED:' "$WORK_DIR/$NAME.log" || { echo "FAIL: $NAME RTL did not finish"; exit 1; }
cmp -s "$PREFIX.console" "$PREFIX.rtl-console" || { echo "FAIL: $NAME console differs between oracle and RTL"; exit 1; }
if ! cmp -s "$PREFIX.hash" "$PREFIX.rtl-hash"; then
    echo "FAIL: $NAME checkpoint hashes differ; first difference:"
    diff "$PREFIX.hash" "$PREFIX.rtl-hash" | head -3
    exit 1
fi
echo "$NAME: $(tail -1 "$PREFIX.hash"); oracle $((mid-start)) s, RTL $((end-mid)) s; console and $(($(wc -l < "$PREFIX.hash")-1)) checkpoints identical"
