#!/bin/sh
# Yosys synthesis of the whole machine to generic cells. The main memory and
# the refresh memory stay memory cells ($mem_v2): their 1405s are storage chips.
set -eu
SYSTEM=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
[ -f /opt/eda/env.sh ] && . /opt/eda/env.sh
OUT="$SYSTEM/work/synth"
mkdir -p "$OUT"
yosys -Q -q -l "$OUT/datapoint_2200.log" -p "
    read_verilog -sv -DSYNTHESIS -I$SYSTEM/src $(echo "$SYSTEM"/src/*.sv);
    hierarchy -check -top datapoint_2200_top;
    proc; opt; check -assert; memory -nomap; opt; techmap; opt; abc -g simple; opt_clean;
    check -assert; tee -o $OUT/stat.txt stat"
if grep -n 'latch' "$OUT/stat.txt"; then echo "Latches inferred"; exit 1; fi
sed -n '/design hierarchy/,$p' "$OUT/stat.txt"
echo "Synthesis: OK"
