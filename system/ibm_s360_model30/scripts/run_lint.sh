#!/bin/sh
# Strict Verilator -Wall lint of IBM System/360 Model 30 system RTL & testbench.
set -eu
HERE=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
S360="$HERE/../../design/ibm_system360/src"

SRCS="
$S360/ibm_s360_alu.sv
$S360/ibm_s360_addr.sv
$S360/ibm_s360_psw.sv
$S360/ibm_s360_fpu.sv
$S360/ibm_s360_channel.sv
$S360/ibm_s360_cpu.sv
$S360/periph/ibm_s360_dev_mux.sv
$S360/periph/ibm_s360_1052.sv
$S360/periph/ibm_s360_2540.sv
$S360/periph/ibm_s360_1403.sv
$S360/periph/ibm_s360_2311.sv
$S360/periph/ibm_s360_2400.sv
$HERE/src/ibm_s360_model30.sv
"

echo "=== ibm_s360_model30 RTL lint (Verilator -Wall) ==="
# shellcheck disable=SC2086
verilator --lint-only -Wall -I"$S360" --top-module ibm_s360_model30 $SRCS

echo "=== ibm_s360_model30 testbench lint ==="
# shellcheck disable=SC2086
verilator --lint-only -Wall -I"$S360" -Wno-BLKSEQ -Wno-PROCASSINIT -Wno-UNUSEDSIGNAL \
    --timing --top-module tb_ibm_s360_model30 $SRCS "$HERE/tb/tb_ibm_s360_model30.sv"

echo "lint clean"
