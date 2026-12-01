#!/bin/sh
# Code coverage of the 386 RTL (Verilator line and toggle coverage).
#   run_coverage.sh [scenario ...]
# Builds coverage variants of the capture-replay bench and the lockstep
# trace benches (core, dx, sx) under work/cov, runs the full physical-capture
# replay (the vectors prepared by run_vectors.sh) and the lockstep software
# scenarios (default: all of run_software.sh), merges the results and writes
#   work/cov/merged.dat      merged coverage database
#   work/cov/annotated/      sources annotated with hit counts (verilator_coverage)
#   work/cov/summary.txt     per-source-file and per-metric totals
# COV_TYPES (default "--coverage-line --coverage-toggle") selects the metrics
# of the capture replay; COV_SW_TYPES (default "--coverage-line") those of the
# lockstep benches, where toggle coverage makes the runs several times slower.
# COV_MAX_STEPS (default 10000000) caps the instructions traced per scenario.
# JOBS=n runs n lockstep scenarios at a time.
# The run resumes: the replay and each scenario are skipped when their
# coverage file already exists (an interrupted run loses only the parts in
# flight). COV_FRESH=1 discards earlier results first.
set -eu
SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
DESIGN_DIR=$(dirname "$SCRIPT_DIR")
C=$DESIGN_DIR/work/cov
[ "${COV_FRESH:-0}" = 1 ] && rm -rf "$C/dat" "$C/sw"
mkdir -p "$C/dat" "$C/sw"
export I386_VFLAGS="${COV_TYPES:---coverage-line --coverage-toggle}"
VEC=$DESIGN_DIR/work/vectors/vectors.bin
[ -f "$VEC" ] || { echo "FAIL: run scripts/run_vectors.sh first (no $VEC)"; exit 1; }
I386_BUILD_DIR=$C/verilator sh "$SCRIPT_DIR/build_replay.sh"
export I386_VFLAGS="${COV_SW_TYPES:---coverage-line}"
for v in core dx sx; do I386_TRACE_BUILD_DIR=$C/trace_$v sh "$SCRIPT_DIR/build_trace.sh" $v; done
echo "=== Capture replay (coverage) ==="
if [ -s "$C/dat/sst.dat" ]; then echo "(kept from an earlier run)"; else
  COV_FILE=$C/dat/sst.dat "$C/verilator/replay" "$VEC" 0 > "$C/sst.log" || true
fi
tail -1 "$C/sst.log"
echo "=== Lockstep scenarios (coverage) ==="
M=${COV_MAX_STEPS:-10000000}
MAX_STEPS=$M MAX_DPMI=$M TRACE_ROOT=$C SW_OUT=$C/sw COV_DIR=$C/dat sh "$SCRIPT_DIR/run_software.sh" "$@" > "$C/sw.out" 2>&1 || true
grep -h SUMMARY "$C"/sw/*.log | sed 's/undefined-flag-resyncs=[0-9]* //' || true
echo "=== Merge ==="
verilator_coverage --write "$C/merged.dat" "$C"/dat/*.dat
rm -rf "$C/annotated"
verilator_coverage --annotate "$C/annotated" --annotate-min 1 "$C/merged.dat" > /dev/null
python3 "$SCRIPT_DIR/cov_summary.py" "$C/merged.dat" > "$C/summary.txt"
cat "$C/summary.txt"
