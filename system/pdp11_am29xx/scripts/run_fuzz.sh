#!/bin/sh
# Random-program regression against SIMH: SEEDS programs of COUNT ops each.
# With a third argument "m40", 11/40 programs on the KT11-D build
# (gen_fuzz.py --m40, oracle.py --kt11).
set -eu
SYSTEM=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
SEEDS=${1:-40}
COUNT=${2:-2000}
if [ "${3:-}" = m40 ]; then G="--m40"; K="--kt11"; else G=""; K=""; fi
mkdir -p "$SYSTEM/work/fuzz"
fail=0
s=1
while [ "$s" -le "$SEEDS" ]; do
  python3 "$SYSTEM/scripts/gen_fuzz.py" $G "$s" "$COUNT" "$SYSTEM/work/fuzz/fz$s.img"
  python3 "$SYSTEM/scripts/oracle.py" "$SYSTEM/work/fuzz/fz$s.img" $K | tail -1 | grep -q PASS || {
    echo "seed $s FAIL"; fail=1; }
  s=$((s + 1))
done
[ "$fail" -eq 0 ] && echo "fuzz${G:+ (11/40)}: $SEEDS seeds x $COUNT ops PASS"
exit $fail
