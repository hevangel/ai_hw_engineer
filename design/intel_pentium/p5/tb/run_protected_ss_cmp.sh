#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
mkdir -p work
python3 tb/test_protected_ss_cmp.py
verilator --binary --timing -Wall --top-module tb_protected_ss_cmp --Mdir work/protected_ss_cmp \
    src/p5_code_read.sv src/p5_fetch.sv src/p5_decode_length.sv src/p5_decode.sv src/p5_ea16.sv \
    src/p5_condition.sv src/p5_stack_sequence.sv src/p5_scalar.sv tb/tb_protected_ss_cmp.sv
work/protected_ss_cmp/Vtb_protected_ss_cmp
work/protected_ss_cmp/Vtb_protected_ss_cmp +unsupported
