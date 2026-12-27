#!/bin/sh
set -eu
HERE=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
S360="$HERE/../../design/ibm_system360"

echo "=== ibm_s360_model195 RTL lint (Verilator -Wall) ==="
verilator --lint-only -Wall -I"$S360/src" -I"$S360/src/periph" --top-module ibm_s360_model195 \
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
    "$HERE/src/ibm_s360_model195.sv"
echo "lint clean"
