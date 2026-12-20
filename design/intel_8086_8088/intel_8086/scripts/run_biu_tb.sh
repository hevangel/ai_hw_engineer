#!/bin/sh
# BIU-level randomized requester test with an independent pin scoreboard (issue 320).
# Issue 322 and PR 324 review: the requester models EU offers that appear late, are withdrawn, changed or dropped, INTA pairs, HOLD and RQ/GT arbitration around chained requests.
# Usage: run_biu_tb.sh <8086|8088> [seeds] ; SRC_DIR overrides the BIU source dir,
# JOBS sets the parallel sweep width, CYCLES the clocks per run.
set -eu
CHIP=${1:-8086}
SEEDS=${2:-16}
SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
ROOT=$(CDPATH= cd -- "$SCRIPT_DIR/../.." && pwd)
SRC_DIR=${SRC_DIR:-$ROOT/intel_$CHIP/src}
TB="$ROOT/intel_8086/tb/tb_biu.cpp"
WORK=${WORK:-$ROOT/intel_$CHIP/work/biu_tb}
JOBS=${JOBS:-8}
CYCLES=${CYCLES:-200000}
EXTRA_CFLAGS=${EXTRA_CFLAGS:-}
mkdir -p "$WORK"
verilator --cc --exe --build -j 4 --assert -Wall -Wno-fatal -CFLAGS "-DCHIP$CHIP $EXTRA_CFLAGS" \
    --top-module "intel_${CHIP}_biu" --Mdir "$WORK" "$SRC_DIR/intel_${CHIP}_biu.sv" "$TB" \
    > "$WORK/build.log" 2>&1 || { tail -30 "$WORK/build.log"; exit 1; }
BIN="$WORK/Vintel_${CHIP}_biu"
{
    s=1
    while [ "$s" -le "$SEEDS" ]; do
        for mode in "" "--max"; do
            echo "--seed $s --cycles $CYCLES $mode"
            echo "--seed $s --cycles $CYCLES $mode --wait 0 --gap 0 --flush 0 --hold 0 --data 0 --ctl 0 --expect-full"
            echo "--seed $s --cycles $CYCLES $mode --wait 60 --data 60 --flush 5 --hold 4"
            echo "--seed $s --cycles $CYCLES $mode --wait 5 --data 80 --flush 0 --gap 0"
            echo "--seed $s --cycles $CYCLES $mode --wait 20 --data 90 --flush 1 --gap 0 --ctl 10 --chain 90"
            echo "--seed $s --cycles $CYCLES $mode --wait 10 --data 90 --flush 1 --gap 0 --ctl 3 --chain 100 --offer 100 --wd 0 --hold 12 --rq 12"
            echo "--seed $s --cycles $CYCLES $mode --wait 15 --data 90 --flush 1 --gap 0 --ctl 20 --chain 100 --offer 40 --wd 25 --drop 40 --hold 6 --rq 6"
        done
        s=$((s + 1))
    done
} > "$WORK/runs.txt"
xargs -P "$JOBS" -L1 sh -c '"$0" "$@" > "$0.out.$$" 2>&1 || { echo "FAILED: $*"; cat "$0.out.$$"; rm -f "$0.out.$$"; exit 255; }; rm -f "$0.out.$$"' "$BIN" < "$WORK/runs.txt" > "$WORK/fail.log" 2>&1 || true
if [ -s "$WORK/fail.log" ]; then cat "$WORK/fail.log"; exit 1; fi
# Re-run one representative per profile to print counters.
for args in "--seed 1" "--seed 1 --max" "--seed 1 --wait 0 --gap 0 --flush 0 --hold 0 --data 0 --ctl 0" \
            "--seed 1 --max --wait 0 --gap 0 --flush 0 --hold 0 --data 0 --ctl 0"; do
    "$BIN" --cycles "$CYCLES" $args
done
echo "PASS: Intel $CHIP BIU randomized requester sweep: $(wc -l < "$WORK/runs.txt") runs, no scoreboard mismatch"
