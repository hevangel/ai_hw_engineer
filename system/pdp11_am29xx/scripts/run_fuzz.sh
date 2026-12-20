#!/bin/sh
# Random-program regression against SIMH: SEEDS programs of COUNT ops each.
# With a third argument "m40", 11/40 programs on the KT11-D build
# (gen_fuzz.py --m40, oracle.py --kt11); with "eis", 11/40 programs with
# EIS instructions on the build with the KE11-E (--eis); with "fis", FIS
# instructions as well on the build with the KE11-F (--fis).
set -eu
SYSTEM=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
SEEDS=${1:-40}
COUNT=${2:-2000}
case "${3:-}" in
  m40) G="--m40"; K="--kt11" ;;
  eis) G="--eis"; K="--eis" ;;
  fis) G="--fis"; K="--fis" ;;
  *) G=""; K="" ;;
esac
mkdir -p "$SYSTEM/work/fuzz"
fail=0
s=1
while [ "$s" -le "$SEEDS" ]; do
  python3 "$SYSTEM/scripts/gen_fuzz.py" $G "$s" "$COUNT" "$SYSTEM/work/fuzz/fz$s.img"
  python3 "$SYSTEM/scripts/oracle.py" "$SYSTEM/work/fuzz/fz$s.img" $K | tail -1 | grep -q PASS || {
    echo "seed $s FAIL"; fail=1; }
  s=$((s + 1))
done
[ "$fail" -eq 0 ] && echo "fuzz${G:+ ($G)}: $SEEDS seeds x $COUNT ops PASS"
exit $fail
