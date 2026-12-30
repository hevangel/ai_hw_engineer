#!/bin/sh
# Run every SymbiYosys file and task, as many at a time as there are processors.
set -eu
cd "$(dirname "$0")/../formal"
W=../work/formal
mkdir -p "$W"
export W
echo "=== Formal: intel_43202 ==="
for f in *.sby; do
    for t in $(sed -n "/^\[tasks\]/,/^$/p" "$f" | grep -v "^\[" | cut -d" " -f1); do echo "$f $t"; done
done | xargs -P "$(nproc)" -n 2 sh -c '
    n=$(basename "$0" .sby)_$1
    if sby -f -d "$W/$n" "$0" "$1" > "$W/$n.log" 2>&1; then echo "  PASS: $n"
    else echo "  FAIL: $n"; tail -20 "$W/$n.log"; exit 1; fi'
