#!/bin/sh
# Generic synthesis; fails on inferred latches. YOSYS may name the command.
set -e
HERE=$(cd "$(dirname "$0")/.." && pwd)
W=$HERE/work
mkdir -p "$W"
${YOSYS:-yosys} -p "read_verilog -sv $HERE/src/*.sv; synth -top intel_82378ib_core -flatten; stat" \
    > "$W/synth.log" 2>&1 || { echo "synthesis FAILED: $W/synth.log" >&2; exit 1; }
! grep -q 'Latch inferred' "$W/synth.log" || { echo "latch inferred" >&2; exit 1; }
grep -E "Number of cells|[0-9]+ cells" "$W/synth.log" | tail -1
echo "synthesis: PASS"
