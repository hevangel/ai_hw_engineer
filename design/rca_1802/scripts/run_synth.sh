#!/bin/sh
set -e
DIR=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
mkdir -p "$DIR/work/synth"
yosys -q -l "$DIR/work/synth/rca_1802.log" -p "
    read_verilog -sv $DIR/src/rca_1802.sv
    synth -top rca_1802
    check -assert
    stat
    select -assert-none t:\$dlatch
"
grep -A 25 "Printing statistics" "$DIR/work/synth/rca_1802.log" || tail -n 30 "$DIR/work/synth/rca_1802.log"
echo "=== RCA 1802 Yosys synthesis PASSED (0 latches) ==="
