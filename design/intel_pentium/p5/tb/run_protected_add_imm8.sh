#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
mkdir -p work
python3 tb/test_protected_add_imm8.py
verilator --binary --timing -Wall --top-module tb_protected_add_imm8 --Mdir work/protected_add_imm8 \
    src/p5_code_read.sv src/p5_fetch.sv src/p5_decode_length.sv src/p5_decode.sv src/p5_ea16.sv \
    src/p5_condition.sv src/p5_stack_sequence.sv src/p5_scalar.sv tb/tb_protected_add_imm8.sv
for scenario in below equal above arithmetic register_sub decrement dec_ds_limit dec_ss_limit ds_limit ss_limit adc_memory imm16_memory; do
    work/protected_add_imm8/Vtb_protected_add_imm8 "+case=$scenario"
done
