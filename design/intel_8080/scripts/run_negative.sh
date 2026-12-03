#!/bin/sh
# Negative control: the pre-#319 RTL (commit b508385) must FAIL the new 256-opcode replay and
# the directed bus-order tests; the current RTL must pass them.
set -eu
SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
DESIGN_DIR=$(dirname "$SCRIPT_DIR")
OLD_DIR="$DESIGN_DIR/work/negative"
mkdir -p "$OLD_DIR/old_rtl"
git -C "$DESIGN_DIR" show "${OLD_REF:-b508385}:design/intel_8080/src/intel_8080.sv" > "$OLD_DIR/old_rtl/intel_8080.sv"
rc=0
if UNITS_WORK_DIR="$OLD_DIR/units" sh "$SCRIPT_DIR/run_units.sh" "$OLD_DIR/old_rtl/intel_8080.sv" > "$OLD_DIR/units_console.log" 2>&1; then
    echo "NEGATIVE CONTROL ERROR: old RTL passed 256-opcode replay"; rc=1
else
    echo "old RTL fails units: $(grep -a -m1 "%Fatal" "$OLD_DIR/units/units.log" | cut -c1-160)"
fi
if BUS_WORK_DIR="$OLD_DIR/bus" sh "$SCRIPT_DIR/run_bus.sh" "$OLD_DIR/old_rtl/intel_8080.sv" > "$OLD_DIR/bus_console.log" 2>&1; then
    echo "NEGATIVE CONTROL ERROR: old RTL passed bus-order tests"; rc=1
fi
grep -E '^(FAIL|BUS ORDER)' "$OLD_DIR/bus_console.log" | cut -c1-120 > "$OLD_DIR/bus_summary.txt" || true
# Each required defect class must be detected by name.
for pat in 'alias (08|CB|D9|dd) ' 'XTHL SP=8000$' 'injected XTHL' 'HLT status 8Ah' 'injected CALL' 'EI;HLT wakes'; do
    if grep -Eq "^FAIL: .*${pat}" "$OLD_DIR/bus_console.log" || grep -Eq "^FAIL: .*${pat%\$}" "$OLD_DIR/bus_console.log"; then
        echo "old RTL detected: $pat"
    else
        echo "NEGATIVE CONTROL ERROR: no failure for $pat"; rc=1
    fi
done
# The native top wrapping the old core must fail the native XTHL manual-order check.
mkdir -p "$OLD_DIR/native"
verilator --binary --timing --top-module tb_native -j 4 -Wno-fatal -Wno-WIDTH -MAKEFLAGS CFG_CXXFLAGS_PCH_I=-include \
    --Mdir "$OLD_DIR/native/obj" -o native -I"$DESIGN_DIR/tb" "$DESIGN_DIR/src/intel_8080_alu.sv" \
    "$OLD_DIR/old_rtl/intel_8080.sv" "$DESIGN_DIR/src/intel_8080_native.sv" "$DESIGN_DIR/tb/tb_native.sv" \
    > "$OLD_DIR/native/build.log" 2>&1 || { tail -20 "$OLD_DIR/native/build.log"; exit 1; }
(cd "$DESIGN_DIR" && "$OLD_DIR/native/obj/native" +CSV="$DESIGN_DIR/scripts/i8080_timing.csv" > "$OLD_DIR/native/native_pred.log" 2>&1) || true
if grep -q '^FAIL: T1 predicted' "$OLD_DIR/native/native_pred.log"; then
    echo "old core on native top detected: T1 prediction differs from the core"
else
    echo "NEGATIVE CONTROL ERROR: T1 prediction check did not fail on old core"; rc=1
fi
(cd "$DESIGN_DIR" && "$OLD_DIR/native/obj/native" +CSV="$DESIGN_DIR/scripts/i8080_timing.csv" +NOPRED > "$OLD_DIR/native/native.log" 2>&1) || true
if grep -q '^FAIL: XTHL SP=8000: M4 must write H to SP+1 first' "$OLD_DIR/native/native.log"; then
    echo "old core on native top detected: native XTHL order"
else
    echo "NEGATIVE CONTROL ERROR: native XTHL order check did not fail on old core"; rc=1
fi
tail -1 "$OLD_DIR/bus_summary.txt"
if [ "$rc" -eq 0 ]; then echo "NEGATIVE CONTROL PASSED: old RTL fails new checks"; fi
exit "$rc"
