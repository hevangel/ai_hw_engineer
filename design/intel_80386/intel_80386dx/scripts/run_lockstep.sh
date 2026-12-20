#!/bin/sh
# Run Bochs (386, rtltrace) and the RTL lockstep bench on one disk image.
#   run_lockstep.sh <disk.img> <max-instructions> [bench args...]
# Environment: VARIANT=core|dx|sx (default core), BOCHS (bochs binary built by
# sw/bochs/build_bochs.sh), BOCHS_BIOS (Bochs bios/ directory), TRACE_SAVE
# (optional .zst path: also keep a compressed copy of the trace), TRACE_SKIP
# (instructions to run before tracing starts; the trace then begins with the
# full state and memory image).
set -eu
SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
DESIGN_DIR=$(dirname "$SCRIPT_DIR")
img=$1; n=$2; shift 2
V=${VARIANT:-core}
BOCHS=${BOCHS:-/opt/bochs386/bin/bochs}
export BOCHS_BIOS=${BOCHS_BIOS:-/opt/bochs386/share/bochs}
export BOCHS_MEGS=16
[ "$V" = sx ] && BOCHS_MEGS=15
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
mkfifo "$work/trace"
export DISK=$img BOCHS_LOG=$work/bochs.log RTLTRACE=$work/trace RTLTRACE_COUNT=$n
[ -n "${TRACE_SKIP:-}" ] && export RTLTRACE_SKIP=$TRACE_SKIP
if [ -n "${TRACE_SAVE:-}" ]; then export RTLTRACE="|tee $work/trace | zstd -q -3 -o $TRACE_SAVE"; rm "$work/trace"; mkfifo "$work/trace"; fi
"$BOCHS" -q -f "$DESIGN_DIR/sw/bochs/bochsrc.txt" > "$work/bochs.out" 2>&1 &
set +e
"${TB:-$DESIGN_DIR/work/trace_$V/tb_trace}" "$work/trace" "$@"
rc=$?
set -e
wait || true
grep -h "rtltrace:" "$work/bochs.out" || true
exit $rc
