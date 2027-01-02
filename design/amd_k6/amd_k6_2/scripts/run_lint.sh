#!/usr/bin/env bash
# Lint of the K6-2, both kinds of Model 8, and of its units alone. Generated files must be those of their sources.
set -eu
cd "$(dirname "$0")/../../amd_k6"
. scripts/common.sh
N=../amd_k6_2
LINT="verilator --lint-only -Wall -Wno-UNUSEDSIGNAL -Wno-UNUSEDPARAM -Wno-PINCONNECTEMPTY -y src -y $N/src"
for gen in 1 2; do
    for top in k6_exec k6_core k6_chip; do $LINT -GGEN=$gen --top-module $top src/k6_pkg.sv src/$top.sv; done
    $LINT -GGEN=$gen --top-module k6_2 src/k6_pkg.sv $N/src/k6_2.sv
done
for top in k6_wmb k6_mmx2 k6_3dnow_alu k6_3dnow_mul k6_2_bsr; do $LINT --top-module $top src/k6_pkg.sv $N/src/$top.sv; done
mkdir -p $N/work
"$PYTHON" ucode/bsr.py $N/work/k6_2_bsr.sv $N/spec/bsr.txt k6_2_bsr "the K6-2, Model 8/[F:8] (DS2 table 48)"
cmp $N/work/k6_2_bsr.sv $N/src/k6_2_bsr.sv
"$PYTHON" $N/tools/tables.py $N/work/k6_3drom.sv > /dev/null
cmp $N/work/k6_3drom.sv $N/src/k6_3drom.sv
echo "PASS: lint"
