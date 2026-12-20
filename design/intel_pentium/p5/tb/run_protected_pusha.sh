#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
mkdir -p work
python3 tb/test_protected_pusha.py
verilator --binary --timing -Wall --top-module tb_protected_pusha --Mdir work/protected_pusha \
    src/p5_code_read.sv src/p5_fetch.sv src/p5_decode_length.sv src/p5_decode.sv src/p5_ea16.sv \
    src/p5_condition.sv src/p5_stack_sequence.sv src/p5_scalar.sv tb/tb_protected_pusha.sv
if [ "$#" -eq 0 ]; then
    set -- handler push_wrap pop_wrap real
fi
for scenario do
    work/protected_pusha/Vtb_protected_pusha "+case=$scenario"
done
