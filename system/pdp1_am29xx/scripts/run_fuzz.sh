#!/bin/sh
# Differential fuzz of the Am29xx PDP-1 against SIMH.
# Usage: PDP1_BIN=/path/to/simh/pdp1 sh scripts/run_fuzz.sh [COUNT] [SEED]
# Generates COUNT random programs (gen_fuzz.py), runs RTL and SIMH on each and
# compares PC/AC/IO/OV at every instruction boundary.
set -eu
SYSTEM=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
COUNT=${1:-200}
SEED=${2:-1}
D=$SYSTEM/work/fuzz_$SEED
rm -rf "$D"
python3 "$SYSTEM/scripts/gen_fuzz.py" "$D" "$COUNT" "$SEED"
names=$(cd "$D" && ls *.pdp1 | sed 's/\.pdp1$//')
TESTDIR=$D sh "$SYSTEM/scripts/run_oracle_native.sh" $names > "$D/summary.txt" 2>&1 || true
pass=$(grep -c "instructions match" "$D/summary.txt" || true)
echo "fuzz seed $SEED: $pass/$COUNT programs match SIMH"
grep -v "instructions match\|oracle runs complete" "$D/summary.txt" | head -20
[ "$pass" -eq "$COUNT" ]
