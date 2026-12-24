#!/usr/bin/env bash
# Generic synthesis of each finished unit. Fails on latches, loops and undriven nets.
set -eu
cd "$(dirname "$0")/.."
mkdir -p work
for top in ${TOPS:-p6_ooo p6_bpu p6_mob p6_port0 p6_port1}; do
    ${YOSYS:-yosys} -Q -p "read_slang --threads 1 --top $top -y src src/p6_pkg.sv src/$top.sv; hierarchy -check -top $top;
        proc; opt_expr; opt_clean; check -assert; select -assert-none t:\$dlatch t:\$adlatch t:\$dlatchsr;
        memory_collect; opt_clean; stat" > work/synth_$top.log 2>&1 || { tail -n 20 work/synth_$top.log; exit 1; }
    echo "PASS: synthesis of $top"
done
