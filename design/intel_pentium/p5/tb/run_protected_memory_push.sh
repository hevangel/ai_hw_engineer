#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
mkdir -p work
python3 tb/test_protected_memory_push.py
verilator --binary --timing -Wall --top-module tb_protected_memory_push --Mdir work/protected_memory_push \
    src/p5_code_read.sv src/p5_fetch.sv src/p5_decode_length.sv src/p5_decode.sv src/p5_ea16.sv \
    src/p5_condition.sv src/p5_stack_sequence.sv src/p5_scalar.sv tb/tb_protected_memory_push.sv
for scenario in helper wrap es_limit stack_limit load_limit call_limit ret_limit unsupported; do
    work/protected_memory_push/Vtb_protected_memory_push "+case=$scenario"
done
