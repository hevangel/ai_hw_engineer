#!/bin/sh
# Generic Yosys synthesis of each block, with the blocks inside it.
set -eu
cd "$(dirname "$0")/.."
W=work/synth
mkdir -p "$W"
echo "=== Synthesis: intel_43205 ==="
for f in src/*.sv; do
    m=$(basename "$f" .sv)
    yosys -Q -q -l "$W/$m.log" -p "read_verilog -sv src/*.sv; hierarchy -check -top $m; synth -flatten -top $m; check -assert; stat"
    if grep -qi "latch" "$W/$m.log" && grep -q '\$_DLATCH' "$W/$m.log"; then
        echo "  FAIL: $m infers a latch"; exit 1
    fi
    echo "  PASS: $m, $(grep -E 'Number of cells' "$W/$m.log" | tail -1 | tr -s ' ')"
done
