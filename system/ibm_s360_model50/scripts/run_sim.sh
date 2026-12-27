#!/bin/sh
# Build and run the self-checking IBM System/360 Model 50 system testbench.
set -eu
HERE=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
S360="$HERE/../../design/ibm_system360/src"
mkdir -p "$HERE/work/sim"

echo "=== ibm_s360_model50 system simulation (Verilator) ==="
verilator --binary --timing -Wall -I"$S360" -Wno-BLKSEQ -Wno-PROCASSINIT -Wno-UNUSEDSIGNAL \
    -j 4 --top-module tb_ibm_s360_model50 \
    --Mdir "$HERE/work/sim/obj" \
    "$S360/ibm_s360_alu.sv" \
    "$S360/ibm_s360_addr.sv" \
    "$S360/ibm_s360_psw.sv" \
    "$S360/ibm_s360_fpu.sv" \
    "$S360/ibm_s360_channel.sv" \
    "$S360/ibm_s360_cpu.sv" \
    "$S360/periph/ibm_s360_dev_mux.sv" \
    "$S360/periph/ibm_s360_1052.sv" \
    "$S360/periph/ibm_s360_2540.sv" \
    "$S360/periph/ibm_s360_1403.sv" \
    "$S360/periph/ibm_s360_2311.sv" \
    "$S360/periph/ibm_s360_2400.sv" \
    "$HERE/src/ibm_s360_model50.sv" \
    "$HERE/tb/tb_ibm_s360_model50.sv" \
    > "$HERE/work/sim/build.log" 2>&1

(cd "$HERE" && ./work/sim/obj/Vtb_ibm_s360_model50 > work/sim/verilator.log 2>&1)
cat "$HERE/work/sim/verilator.log"
grep -q 'IBM S360 MODEL 50 SYSTEM TESTS PASSED' "$HERE/work/sim/verilator.log"
echo "=== ibm_s360_model50 system simulation passed ==="
