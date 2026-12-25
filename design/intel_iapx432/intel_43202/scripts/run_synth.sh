#!/bin/sh
# Generic Yosys synthesis of each block, with the blocks inside it. intel_43202_execute
# is only connections and control around other blocks, which count as black boxes there.
set -eu
cd "$(dirname "$0")/.."
W=work/synth
mkdir -p "$W"
echo "=== Synthesis: intel_43202 ==="
synth() {
    m=$1
    files="src/*.sv"
    boxes=
    if [ "$m" = intel_43202_execute ]; then files="src/*.sv"; boxes="blackbox *intel_43202_address* *intel_43202_context* *intel_43202_alu* *intel_43202_fpu*;"; fi
    yosys -Q -q -l "$W/$m.log" -p "read_verilog -sv $files; hierarchy -check -top $m; $boxes synth -flatten -top $m; check -assert; stat" \
        > "$W/$m.err" 2>&1 || { cat "$W/$m.err"; echo "  FAIL: $m"; return 1; }
    # Yosys only warns about these, and ties the signal to a constant.
    if grep -qi 'conflict' "$W/$m.log"; then echo "  FAIL: $m has a signal with two drivers"; return 1; fi
    if grep -q '\$_DLATCH' "$W/$m.log"; then echo "  FAIL: $m infers a latch"; return 1; fi
    echo "  PASS: $m, $(grep -E 'Number of cells' "$W/$m.log" | tail -1 | tr -s ' ')"
}
pids=
for f in src/*.sv; do
    synth "$(basename "$f" .sv)" &
    pids="$pids $!"
done
rc=0
for p in $pids; do wait "$p" || rc=1; done
exit $rc
