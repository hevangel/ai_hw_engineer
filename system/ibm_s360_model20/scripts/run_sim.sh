#!/bin/sh
set -eu
HERE=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
S360="$HERE/../../design/ibm_system360"
mkdir -p "$HERE/work/sim"
echo "=== ibm_s360_model20 system simulation (Verilator) ==="
verilator --binary --timing -Wall -j 4 --top-module tb_ibm_s360_model20 \
    --Mdir "$HERE/work/sim/obj" \
    "$S360/src/ibm_s360_m20_cpu.sv" "$HERE/src/ibm_s360_model20.sv" "$HERE/tb/tb_ibm_s360_model20.sv" \
    > "$HERE/work/sim/build.log" 2>&1
(cd "$HERE" && ./work/sim/obj/Vtb_ibm_s360_model20 > work/sim/verilator.log 2>&1)
cat "$HERE/work/sim/verilator.log"
grep -q 'IBM S360 MODEL 20 SYSTEM TESTS PASSED' "$HERE/work/sim/verilator.log"
