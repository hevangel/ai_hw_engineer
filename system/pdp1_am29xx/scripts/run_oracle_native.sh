#!/bin/sh
# Native SIMH oracle comparison (no container). PDP1_BIN points at a SIMH pdp1 binary.
# Usage: PDP1_BIN=/path/to/pdp1 sh scripts/run_oracle_native.sh name...
set -eu
SYSTEM=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
export ORACLE_ROOT=$SYSTEM
: "${PDP1_BIN:?set PDP1_BIN to a SIMH pdp1 binary}"
for t in "$@"; do
  python3 "$SYSTEM/scripts/pdp1asm.py" "${TESTDIR:-$SYSTEM/tests}/$t.pdp1" --hex "$SYSTEM/work/$t.hex" \
      --listing "$SYSTEM/work/$t.lst" > /dev/null
  "$SYSTEM/work/obj/Vpdp1_am29xx" --batch --image "$SYSTEM/work/$t.hex" \
      --trace "$SYSTEM/work/$t.trace" --max-micro 200000 > "$SYSTEM/work/$t.state"
done
sh "$SYSTEM/scripts/oracle_simh.sh" "$@"
python3 "$SYSTEM/scripts/oracle_compare.py" "$@"
