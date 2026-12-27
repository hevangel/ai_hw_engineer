#!/bin/sh
# Build, then the instruction tests (four seeds) and device tests in parallel.
set -eu
SYSTEM=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
sh "$SYSTEM/scripts/build.sh"
OUT="$SYSTEM/work/sim"
mkdir -p "$OUT"
pids=""
for seed in 1 2 3 4; do
    python3 "$SYSTEM/tests/test_instructions.py" --programs "${PROGRAMS:-150}" --seed "$seed" >"$OUT/instructions$seed.log" 2>&1 &
    pids="$pids $!"
done
rc=0
for pid in $pids; do wait "$pid" || rc=1; done
cat "$OUT"/instructions?.log
python3 "$SYSTEM/tests/test_devices.py" || rc=1
[ $rc = 0 ] && echo "Simulation: OK" || { echo "Simulation: FAILED"; exit 1; }
