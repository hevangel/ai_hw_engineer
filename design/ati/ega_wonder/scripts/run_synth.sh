#!/bin/sh
# Yosys generic synthesis of ati_egaw_gate: check -assert clean, no latches.
set -eu
ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
WORK=${EGAW_WORK_DIR:-$ROOT/work}
mkdir -p "$WORK"
echo "== synthesis: ati_egaw_gate"
yosys -q -l "$WORK/synth.log" -p "
read_verilog -sv $ROOT/src/ati_egaw_gate.sv
synth -flatten -top ati_egaw_gate
check -assert
tee -o $WORK/synth_stat.txt stat
" >/dev/null
grep -E 'cells$|Number of cells' "$WORK/synth_stat.txt" | head -1
grep -E '_DFF|_SDFF' "$WORK/synth_stat.txt" | awk '{n+=$1} END{print "     " n " flip-flops"}'
if grep -q 'Latch inferred' "$WORK/synth.log"; then echo "FAIL: latch inferred"; exit 1; fi
echo "PASS: synthesis (check -assert clean, no latches)"
