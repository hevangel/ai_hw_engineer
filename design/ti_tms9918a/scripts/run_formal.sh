#!/bin/sh
# SymbiYosys bmc, prove and cover for ti_tms9918a. Set SBY to override the tool.
set -eu
DESIGN=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
mkdir -p "$DESIGN/work"
cp "$DESIGN/formal/ti_tms9918a.sby" "$DESIGN/formal/ti_tms9918a_props.sv" "$DESIGN/work/"
sed 's|^../src/ti_tms9918a.sv$|ti_tms9918a.sv|' "$DESIGN/work/ti_tms9918a.sby" > "$DESIGN/work/run.sby"
cp "$DESIGN/src/ti_tms9918a.sv" "$DESIGN/work/"
cd "$DESIGN/work"
for task in bmc prove cover; do
    ${SBY:-sby} -f run.sby $task > "sby_$task.log" 2>&1 || { tail -30 "sby_$task.log"; exit 1; }
    echo "formal $task: PASS"
done
