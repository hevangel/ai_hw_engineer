#!/bin/sh
# Generic synthesis; fails on inferred latches and check errors. YOSYS may
# name the command.
set -e
cd "$(dirname "$0")/.."
. scripts/sources.sh
mkdir -p work
${YOSYS:-yosys} -p "read_verilog -sv $SRC; synth -top intel_82423tx -flatten; check -assert; stat" \
    > work/synth.log 2>&1 || { echo "synthesis FAILED: work/synth.log" >&2; exit 1; }
! grep -q 'Latch inferred' work/synth.log || { echo "latch inferred" >&2; exit 1; }
grep -E "Number of cells|[0-9]+ cells" work/synth.log | tail -1
echo "synthesis: PASS"
