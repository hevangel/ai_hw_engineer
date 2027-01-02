#!/usr/bin/env bash
set -eu
cd "$(dirname "$0")/.."
. scripts/common.sh
mkdir -p work
python3 ucode/uasm.py --check               # k7_urom.sv is what the assembler makes of k7.uc
python3 scripts/gen_recip.py --check              # and k7_fest.sv, with the proof of its error
for top in k7_predecode k7_core k7_mem k7_biu k7_fpu; do
    verilator --lint-only -Wall -Wno-UNUSEDSIGNAL -Wno-UNUSEDPARAM -Wno-PINCONNECTEMPTY -y src --top-module $top \
        src/k7_pkg.sv src/$top.sv
    # The front end of the synthesis is stricter: no use in front of the declaration
    "$YOSYS" -Q -p "read_slang --threads 1 --top $top -y src src/k7_pkg.sv src/$top.sv" > work/lint_$top.log 2>&1 || { grep -A1 "ERROR" work/lint_$top.log; exit 1; }
done
echo "PASS: lint"
