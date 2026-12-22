#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
mkdir -p work
python3 tb/test_protected_word_rmw.py
verilator --binary --timing -Wall --top-module tb_protected_word_rmw --Mdir work/protected_word_rmw \
    src/p5_code_read.sv src/p5_fetch.sv src/p5_decode_length.sv src/p5_decode.sv src/p5_ea16.sv \
    src/p5_condition.sv src/p5_stack_sequence.sv src/p5_scalar.sv tb/tb_protected_word_rmw.sv
for scenario in arithmetic ds_add ds_sub ss_add ss_sub byte_sub register_add; do
    work/protected_word_rmw/Vtb_protected_word_rmw "+case=$scenario"
done
