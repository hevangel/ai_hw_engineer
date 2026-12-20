#!/bin/sh
# Original-software gate: lockstep runs of real DOS software on Bochs (386)
# against the RTL. Builds the disks, runs each scenario and collects the
# SUMMARY lines in work/software/results.txt.
#   run_software.sh [scenario ...]
# Scenario names: <disk>-<variant>[-skip], e.g. dos-sx, jemm-core-skip.
# Disks: dos, himem, jemm, dpmi, jemmdpmi, fpu, debug, mf (sw/disks/build_disk.sh).
# Every model runs with an 80387 attached (tb/i386_sys.sv).
# Variants: core (transaction port), dx, sx (pin-level bus units).
# "-skip" starts the trace shortly before the scenario's first
# protected-mode code (TRACE_SKIP below), with a full state and memory
# image, instead of at reset. JOBS=n runs n scenarios at a time.
# SW_RESUME=1 keeps the scenarios whose log already holds a SUMMARY.
set -eu
SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
DESIGN_DIR=$(dirname "$SCRIPT_DIR")
OUT=${SW_OUT:-$DESIGN_DIR/work/software}
IMG=$DESIGN_DIR/work/software
# TRACE_ROOT: directory holding trace_<variant>/tb_trace (default work/);
# COV_DIR: write each scenario's coverage (coverage build) to COV_DIR/<scenario>.dat.
TRACE_ROOT=${TRACE_ROOT:-$DESIGN_DIR/work}
mkdir -p "$OUT"
LIST=${*:-dpmi-core-skip jemmdpmi-core-skip fpu-core-skip fpu-dx-skip fpu-sx-skip dos-dx dos-sx dos-core jemm-core-skip jemm-dx-skip jemm-sx-skip debug-core-skip debug-dx-skip debug-sx-skip mf-core-skip mf-dx-skip mf-sx-skip cov-core cov-dx cov-sx arc-core arc-dx arc-sx}
for v in core dx sx; do
  case " $LIST " in *-$v*) [ -x "$TRACE_ROOT/trace_$v/tb_trace" ] || I386_TRACE_BUILD_DIR=$TRACE_ROOT/trace_$v sh "$SCRIPT_DIR/build_trace.sh" $v ;; esac
done
JOBS=${JOBS:-1}
run_one() {
  sc=$1
  # Coverage runs resume: a scenario whose coverage file exists is done.
  [ -n "${COV_DIR:-}" ] && [ -s "$COV_DIR/$sc.dat" ] && return 0
  # SW_RESUME=1: a scenario whose log already has its SUMMARY is done.
  [ -n "${SW_RESUME:-}" ] && grep -q "^SUMMARY" "$OUT/$sc.log" 2>/dev/null && return 0
  disk=${sc%%-*}; rest=${sc#*-}; v=${rest%%-*}
  img=$IMG/$disk.img
  skip=
  case $sc in
    *-skip)
      case $disk in
        jemm) skip=19893700 ;; dpmi) skip=27000000 ;; jemmdpmi) skip=31000000 ;;
        fpu) skip=24800000 ;; debug) skip=25000000 ;; *) skip=15000000 ;;
      esac
      [ "$v" = sx ] && skip=15000000
      [ "$disk" = mf ] && skip=23000000 ;;
  esac
  # mf: exception 16 with the 387's ERROR# wired to the 386, against Bochs
  # at CPU level 4 with CR0.NE = 1 (sw/bochs/build_bochs.sh, CPU_LEVEL=4);
  # CR0 bits 5, 29 and 30 exist only on the 486 and are not compared.
  extra=
  if [ "$disk" = mf ]; then
    export BOCHS=${BOCHS486:-/opt/bochs486/bin/bochs} BOCHS_BIOS=${BOCHS486_BIOS:-/opt/bochs486/share/bochs}
    extra="--error-pin --ignore 34:60000020"
  fi
  # The DPMI scenarios run ~320M instructions (CWSDPMI retries its swap
  # file on the floppy); they are traced for MAX_DPMI instructions.
  n=${MAX_STEPS:-400000000}
  case $disk in dpmi|jemmdpmi) n=${MAX_DPMI:-100000000} ;; esac
  TB=$TRACE_ROOT/trace_$v/tb_trace COV_FILE=${COV_DIR:+$COV_DIR/$sc.dat} VARIANT=$v TRACE_SKIP=$skip sh "$SCRIPT_DIR/run_lockstep.sh" "$img" $n --max-report 40 $extra > "$OUT/$sc.log" 2>&1 || true
}
for sc in $LIST; do
  disk=${sc%%-*}
  [ -f "$IMG/$disk.img" ] || sh "$DESIGN_DIR/sw/disks/build_disk.sh" "$disk" "$IMG/$disk.img" > /dev/null
done
n=0
for sc in $LIST; do
  echo "=== $sc ==="
  run_one "$sc" &
  n=$((n + 1))
  if [ "$n" -ge "$JOBS" ]; then wait; n=0; fi
done
wait
: > "$OUT/results.txt"
for sc in $LIST; do
  { echo "$sc:"; grep -a "SUMMARY\|PAGING\|NPX\|BUS\|READS\|class\|shutdown port\|EVENTS\|FPU transc" "$OUT/$sc.log"; } | tee -a "$OUT/results.txt"
done
