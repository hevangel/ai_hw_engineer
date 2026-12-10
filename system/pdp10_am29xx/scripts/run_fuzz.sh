#!/bin/sh
# Random-program regression against SIMH: SEEDS programs of COUNT ops each.
set -eu
SYSTEM=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
SEEDS=${1:-40}
COUNT=${2:-2000}
mkdir -p "$SYSTEM/work/fuzz"
fail=0
s=1
while [ "$s" -le "$SEEDS" ]; do
  python3 "$SYSTEM/scripts/gen_fuzz.py" "$s" "$COUNT" "$SYSTEM/work/fuzz/fz$s.img"
  python3 "$SYSTEM/scripts/oracle.py" "$SYSTEM/work/fuzz/fz$s.img" | tail -1 | grep -q PASS || {
    echo "seed $s FAIL"; fail=1; }
  s=$((s + 1))
done
[ "$fail" -eq 0 ] && echo "fuzz: $SEEDS seeds x $COUNT ops PASS"
exit $fail
