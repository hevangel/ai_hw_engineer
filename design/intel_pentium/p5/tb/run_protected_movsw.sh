#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
mkdir -p work
verilator --binary --timing -Wall --top-module tb_protected_movsw --Mdir work/protected_movsw \
    src/p5_code_read.sv src/p5_fetch.sv src/p5_decode_length.sv src/p5_decode.sv src/p5_ea16.sv \
    src/p5_condition.sv src/p5_stack_sequence.sv src/p5_scalar.sv tb/tb_protected_movsw.sv
for scenario in doom data_dpl ss_dpl backward last_word flat_es ds_limit es_limit ds_ffff es_ffff movsb repne operand_prefix address_prefix segment_prefix; do
    work/protected_movsw/Vtb_protected_movsw "+case=$scenario"
done
