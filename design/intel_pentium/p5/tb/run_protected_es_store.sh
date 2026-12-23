#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
mkdir -p work
verilator --binary --timing -Wall --top-module tb_protected_es_store --Mdir work/protected_es_store \
    src/p5_code_read.sv src/p5_fetch.sv src/p5_decode_length.sv src/p5_decode.sv src/p5_ea16.sv \
    src/p5_condition.sv src/p5_stack_sequence.sv src/p5_scalar.sv tb/tb_protected_es_store.sv
for scenario in doom byte_direct byte_disp8 word_nodisp word_disp8 word_direct word_disp16 \
    last_byte last_word byte_past word_past word_end flat_es byte_ext word_ext byte_reg word_reg \
    real_byte real_word; do
    work/protected_es_store/Vtb_protected_es_store "+case=$scenario"
done
