#!/bin/sh
set -eu
HERE=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
S360="$HERE/../../design/ibm_system360"
mkdir -p "$HERE/work/sim"

echo "=== ibm_s360_model195 system simulation (Verilator) ==="
verilator --binary --timing -Wall -Wno-BLKSEQ -Wno-PROCASSINIT -Wno-UNUSEDSIGNAL \
    -I"$S360/src" -I"$S360/src/periph" -j 4 --top-module tb_ibm_s360_model195 \
    --Mdir "$HERE/work/sim/obj" \
    "$S360/src/ibm_s360_alu.sv" \
    "$S360/src/ibm_s360_addr.sv" \
    "$S360/src/ibm_s360_psw.sv" \
    "$S360/src/ibm_s360_fpu.sv" \
    "$S360/src/ibm_s360_channel.sv" \
    "$S360/src/ibm_s360_cpu.sv" \
    "$S360/src/ibm_s360_cache.sv" \
    "$S360/src/periph/ibm_s360_dev_mux.sv" \
    "$S360/src/periph/ibm_s360_1052.sv" \
    "$S360/src/periph/ibm_s360_2540.sv" \
    "$S360/src/periph/ibm_s360_1403.sv" \
    "$S360/src/periph/ibm_s360_2311.sv" \
    "$S360/src/periph/ibm_s360_2400.sv" \
    "$S360/src/periph/ibm_s360_2702.sv" \
    "$S360/src/ibm_s360_sys_chassis.sv" \
    "$S360/src/ibm_s360_tomasulo_fp.sv" \
    "$HERE/src/ibm_s360_model195.sv" \
    "$HERE/tb/tb_ibm_s360_model195.sv" \
    > "$HERE/work/sim/build.log" 2>&1

(cd "$HERE" && ./work/sim/obj/Vtb_ibm_s360_model195 > work/sim/verilator.log 2>&1)
cat "$HERE/work/sim/verilator.log"
grep -q 'IBM S360 MODEL 195 SYSTEM TESTS PASSED' "$HERE/work/sim/verilator.log"
