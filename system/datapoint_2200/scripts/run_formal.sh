#!/bin/sh
# SymbiYosys proofs and covers. JOBS tasks run at a time.
set -eu
SYSTEM=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
[ -f /opt/eda/env.sh ] && . /opt/eda/env.sh
OUT="$SYSTEM/work/formal"
mkdir -p "$OUT"
cd "$SYSTEM/formal"
for sby in ${*:-*.sby}; do
    for task in $(sed -n '/^\[tasks\]/,/^$/p' "$sby" | sed '1d;/^$/d'); do echo "$sby $task"; done
done | xargs -P "${JOBS:-4}" -L 1 sh -c '
    n=${0%.sby}_$1
    if sby -f -d "'"$OUT"'/$n" "$0" "$1" >"'"$OUT"'/$n.log" 2>&1
    then echo "PASS $n"; else echo "FAIL $n (work/formal/$n.log)"; exit 1; fi'
echo "Formal: all tasks pass"
