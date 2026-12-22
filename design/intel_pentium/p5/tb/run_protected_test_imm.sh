#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
mkdir -p work
python3 tb/test_protected_test_imm.py
verilator --binary --timing -Wall --top-module tb_protected_test_imm --Mdir work/protected_test_imm \
    src/p5_code_read.sv src/p5_fetch.sv src/p5_decode_length.sv src/p5_decode.sv src/p5_ea16.sv \
    src/p5_condition.sv src/p5_stack_sequence.sv src/p5_scalar.sv tb/tb_protected_test_imm.sv
if [ "$#" -eq 0 ]; then
    set -- byte word ds_limit word_memory byte_not reserved_group
fi
for scenario do
    work/protected_test_imm/Vtb_protected_test_imm "+case=$scenario"
done
