#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
mkdir -p work
python3 tb/test_protected_lea.py
verilator --binary --timing -Wall --top-module tb_protected_lea --Mdir work/protected_lea \
    src/p5_code_read.sv src/p5_fetch.sv src/p5_decode_length.sv src/p5_decode.sv src/p5_ea16.sv \
    src/p5_condition.sv src/p5_stack_sequence.sv src/p5_scalar.sv tb/tb_protected_lea.sv
if [ "$#" -eq 0 ]; then
    set -- arguments addressing invalid real
fi
for scenario do
    work/protected_lea/Vtb_protected_lea "+case=$scenario"
done
