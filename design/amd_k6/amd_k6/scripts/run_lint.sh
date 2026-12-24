#!/usr/bin/env bash
set -eu
cd "$(dirname "$0")/.."
. scripts/common.sh
for top in k6_predecode k6_decode k6_exec k6_core k6_biu k6_pins; do
    verilator --lint-only -Wall -Wno-UNUSEDSIGNAL -Wno-UNUSEDPARAM -Wno-PINCONNECTEMPTY \
        -y src --top-module $top src/k6_pkg.sv src/$top.sv
done
echo "PASS: lint"
