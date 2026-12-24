#!/usr/bin/env bash
# Block tests. SEEDS random programs for the out-of-order engine (default 9).
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p work
opt="--binary -j 2 -O3 --timescale 1ns/1ps -Wno-fatal -Wno-lint -Wno-style --timing"
engine="src/p6_pkg.sv src/p6_rat.sv src/p6_rob.sv src/p6_rs.sv src/p6_ooo.sv"
verilator $opt --top-module tb_ooo --Mdir work/ooo $engine tb/tb_ooo.sv > work/build_ooo.log 2>&1 & a=$!
verilator $opt --top-module tb_bpu --Mdir work/bpu src/p6_pkg.sv src/p6_bpu.sv tb/tb_bpu.sv > work/build_bpu.log 2>&1 & b=$!
wait $a; wait $b
work/bpu/Vtb_bpu | grep -v '^- '
work/ooo/Vtb_ooo +mode=1 | grep -v '^- '
seq 1 "${SEEDS:-9}" | xargs -P 3 -I{} sh -c 'work/ooo/Vtb_ooo +seed={} +n=300000 > work/ooo_{}.log; r=$?; grep "PASS\|FAIL" work/ooo_{}.log; exit $r'
echo "PASS: block tests"
