#!/bin/sh
# One instruction at a time against the SingleStepTests/z80 corpus: state, MEMPTR,
# Q latch, memory, and the order, address and data of every bus transfer.
#
# Usage: Z80_CORPUS=/path/to/z80/v1 sh design/zilog_z80/scripts/run_corpus.sh
# JOBS sets the number of parallel shards (default 4).
set -eu

SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
DESIGN_DIR=$(dirname "$SCRIPT_DIR")
WORK_DIR="$DESIGN_DIR/work/corpus"
OBJ_DIR="$WORK_DIR/obj_dir"
VERILATOR=${VERILATOR:-verilator}
JOBS=${JOBS:-4}
: "${Z80_CORPUS:?Set Z80_CORPUS to the v1 directory of SingleStepTests/z80 (see references/README.md)}"

mkdir -p "$WORK_DIR"
"$VERILATOR" --cc --exe --build -j 0 -O3 --public-flat-rw --top-module zilog_z80 \
    --Mdir "$OBJ_DIR" -I"$DESIGN_DIR/src" -CFLAGS "-O2 -std=c++17 ${CORPUS_CFLAGS--DHAS_Q}" \
    "$DESIGN_DIR/src/zilog_z80_alu.sv" "$DESIGN_DIR/src/zilog_z80.sv" \
    "$DESIGN_DIR/tb/corpus_harness.cpp" -o corpus_harness > "$WORK_DIR/build.log" 2>&1 ||
    { tail -n 30 "$WORK_DIR/build.log" >&2; exit 1; }

shard=0
pids=
while [ "$shard" -lt "$JOBS" ]; do
    "$OBJ_DIR/corpus_harness" "$Z80_CORPUS" "$shard" "$JOBS" > "$WORK_DIR/shard$shard.log" 2>&1 &
    pids="$pids $!"
    shard=$((shard + 1))
done
result=0
for pid in $pids; do wait "$pid" || result=1; done
cat "$WORK_DIR"/shard*.log
[ "$result" -eq 0 ] && echo "PASS: SingleStepTests/z80 corpus" || echo "FAIL: SingleStepTests/z80 corpus"
exit "$result"
