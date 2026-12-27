#!/bin/sh
# Generic Yosys synthesis of each block, with the blocks inside it.
set -eu
cd "$(dirname "$0")/.."
W=work/synth
mkdir -p "$W"
echo "=== Synthesis: intel_43204 ==="
SHARED="../intel_43205/src/intel_43205_bus_monitor.sv ../intel_43205/src/intel_43205_report_line.sv
    ../intel_43205/src/intel_43205_bus_switch.sv"
SHARED=$(echo $SHARED)
synth() {
    m=$1
    yosys -Q -q -l "$W/$m.log" -p "read_verilog -sv src/*.sv $SHARED; hierarchy -check -top $m; synth -flatten -top $m; check -assert; stat" \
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
