#!/usr/bin/env bash
# Generic synthesis of the decoder and the integer core. Needs a Yosys with read_slang.
set -eu
cd "$(dirname "$0")/.."
. scripts/common.sh
mkdir -p work
for top in k6_predecode k6_decode k6_exec; do
    "$YOSYS" -Q -p "read_slang --threads 1 --top $top -y src src/k6_pkg.sv src/$top.sv;
        hierarchy -check -top $top; proc; opt_expr; opt_clean; check -assert;
        select -assert-none t:\$dlatch t:\$adlatch t:\$dlatchsr; stat" > work/synth_$top.log 2>&1 || {
        tail -n 30 work/synth_$top.log
        exit 1
    }
    echo "PASS: synthesis of $top"
done
