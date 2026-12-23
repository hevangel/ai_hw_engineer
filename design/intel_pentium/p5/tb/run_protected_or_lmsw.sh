#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
mkdir -p work
python3 tb/test_protected_or_lmsw.py
verilator --binary --timing -Wall --top-module tb_protected_or_lmsw --Mdir work/protected_or_lmsw \
    src/p5_code_read.sv src/p5_fetch.sv src/p5_decode_length.sv src/p5_decode.sv src/p5_ea16.sv \
    src/p5_condition.sv src/p5_stack_sequence.sv src/p5_scalar.sv \
    tb/tb_protected_memory_push.sv tb/tb_protected_or_lmsw.sv
for scenario in chain push_limit memory_lmsw privilege; do
    work/protected_or_lmsw/Vtb_protected_or_lmsw "+case=or_lmsw_$scenario"
done
