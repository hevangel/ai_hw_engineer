#!/bin/sh
# Generic synthesis; fails on inferred latches and on check errors (loops,
# undriven or multiply driven nets). -nofsm: Yosys 0.72 fails an internal
# assertion in FSM re-encoding on this design. YOSYS may name the command.
set -e
. "$(dirname "$0")/sources.sh"
W=$HERE/work
mkdir -p "$W"
${YOSYS:-yosys} -p "read_verilog -sv $(echo $SRC); synth -top intel_82424tx -flatten -nofsm; check -assert; stat" \
    > "$W/synth.log" 2>&1 || { echo "synthesis FAILED: $W/synth.log" >&2; exit 1; }
! grep -q 'Latch inferred' "$W/synth.log" || { echo "latch inferred" >&2; exit 1; }
grep -E "Number of cells|[0-9]+ cells" "$W/synth.log" | tail -1
echo "synthesis: PASS"
