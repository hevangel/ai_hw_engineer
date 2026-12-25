#!/bin/sh
# Run every SymbiYosys file and task in parallel.
set -eu
cd "$(dirname "$0")/../formal"
W=../work/formal
mkdir -p "$W"
echo "=== Formal: intel_43202 ==="
pids=""
for f in *.sby; do
    for t in $(sed -n "/^\[tasks\]/,/^$/p" "$f" | grep -v "^\[" | cut -d" " -f1); do
        n=$(basename "$f" .sby)_$t
        sby -f -d "$W/$n" "$f" "$t" > "$W/$n.log" 2>&1 &
        pids="$pids $n:$!"
    done
done
rc=0
for p in $pids; do
    if wait "${p#*:}"; then echo "  PASS: ${p%%:*}"
    else echo "  FAIL: ${p%%:*}"; tail -20 "$W/${p%%:*}.log"; rc=1; fi
done
exit $rc
