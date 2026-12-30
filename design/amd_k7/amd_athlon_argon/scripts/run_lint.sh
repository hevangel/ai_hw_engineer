#!/usr/bin/env bash
set -eu
cd "$(dirname "$0")/.."
for top in k7_predecode k7_decode k7_int k7_mem; do
    verilator --lint-only -Wall -Wno-UNUSEDSIGNAL -Wno-UNUSEDPARAM -Wno-PINCONNECTEMPTY -y src --top-module $top \
        src/k7_pkg.sv src/$top.sv
done
echo "PASS: lint"
