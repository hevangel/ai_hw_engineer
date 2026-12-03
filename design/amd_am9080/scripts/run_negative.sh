#!/bin/sh
# Negative control: the pre-fix RTL (commit b851715) must FAIL the directed bus-order tests
# for both confirmed escaped defects (XTHL write order and HALT 8Ah status); current RTL passes.
set -eu
SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
DESIGN_DIR=$(dirname "$SCRIPT_DIR")
OLD_DIR="$DESIGN_DIR/work/negative"
mkdir -p "$OLD_DIR/old_rtl"
git -c safe.directory='*' -C "$DESIGN_DIR" show "${OLD_REF:-b851715}:design/amd_am9080/src/amd_am9080.sv" > "$OLD_DIR/old_rtl/amd_am9080.sv"
rc=0
if BUS_WORK_DIR="$OLD_DIR/bus" sh "$SCRIPT_DIR/run_bus.sh" "$OLD_DIR/old_rtl/amd_am9080.sv" > "$OLD_DIR/bus_console.log" 2>&1; then
    echo "NEGATIVE CONTROL ERROR: old RTL passed bus-order tests"; rc=1
fi
grep -E '^(FAIL|BUS ORDER)' "$OLD_DIR/bus_console.log" | cut -c1-120 > "$OLD_DIR/bus_summary.txt" || true
# Each confirmed escaped defect class must be detected by name.
for pat in 'XTHL SP=8000' 'XTHL SP=FFFF wrap' 'HLT status 8Ah' 'EI;HLT wakes'; do
    if grep -Eq "^FAIL: .*${pat}" "$OLD_DIR/bus_console.log"; then
        echo "old RTL detected: $pat"
    else
        echo "NEGATIVE CONTROL ERROR: no failure for $pat"; rc=1
    fi
done
tail -1 "$OLD_DIR/bus_summary.txt"
if [ "$rc" -eq 0 ]; then echo "NEGATIVE CONTROL PASSED: old RTL fails new checks"; fi
exit "$rc"
