#!/bin/sh
# Run the SymbiYosys tasks of formal/zilog_z80.sby, in parallel.
#
# Usage: sh design/zilog_z80/scripts/run_formal.sh [bmc] [cover] [prove]
set -eu

DESIGN_DIR=$(dirname "$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)")
WORK_DIR="$DESIGN_DIR/work/formal"
mkdir -p "$WORK_DIR"
[ "$#" -gt 0 ] || set -- bmc cover prove

cd "$DESIGN_DIR/formal"
pids=
for task in "$@"; do
    sby -f -d "$WORK_DIR/$task" zilog_z80.sby "$task" > "$WORK_DIR/$task.log" 2>&1 &
    pids="$pids $!"
done
result=0
for pid in $pids; do wait "$pid" || result=1; done
for task in "$@"; do echo "$task: $(tail -n 1 "$WORK_DIR/$task.log")"; done
[ "$result" -eq 0 ] && echo "PASS: formal $*" || echo "FAIL: formal $*"
exit "$result"
