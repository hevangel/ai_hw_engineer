#!/bin/sh
# SymbiYosys bmc, prove and cover for ti_sn76489an. Set SBY to override the tool.
set -eu
DESIGN=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
mkdir -p "$DESIGN/work"
cp "$DESIGN/formal/ti_sn76489an.sby" "$DESIGN/formal/ti_sn76489an_props.sv" "$DESIGN/work/"
sed 's|^../src/ti_sn76489an.sv$|ti_sn76489an.sv|' "$DESIGN/work/ti_sn76489an.sby" > "$DESIGN/work/run.sby"
cp "$DESIGN/src/ti_sn76489an.sv" "$DESIGN/work/"
cd "$DESIGN/work"
for task in bmc prove cover; do
    ${SBY:-sby} -f run.sby $task > "sby_$task.log" 2>&1 || { tail -30 "sby_$task.log"; exit 1; }
    echo "formal $task: PASS"
done
