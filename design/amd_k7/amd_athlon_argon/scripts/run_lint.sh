#!/usr/bin/env bash
set -eu
cd "$(dirname "$0")/.."
python3 ucode/uasm.py --check               # k7_urom.sv is what the assembler makes of k7.uc
for top in k7_predecode k7_core k7_mem k7_biu; do
    verilator --lint-only -Wall -Wno-UNUSEDSIGNAL -Wno-UNUSEDPARAM -Wno-PINCONNECTEMPTY -y src --top-module $top \
        src/k7_pkg.sv src/$top.sv
done
echo "PASS: lint"
