#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
mkdir -p work
yosys -p 'read_verilog -formal -sv src/p5_decode_length.sv src/p5_decode.sv formal/p5_word_decode_props.sv
  prep -top p5_word_decode_props -flatten
  chformal -lower
  sat -seq 8 -set-assumes -prove-asserts -verify
  sat -seq 8 -set-assumes -prove supported_packet 0 -falsify
  sat -seq 8 -set-assumes -prove rejected_packet 0 -falsify' > work/word_decode_formal.log
printf '%s\n' 'PASS word decoder formal and reachability checks'
python3 tb/test_word_shifts.py
verilator --binary --timing -Wall --top-module tb_word_shifts --Mdir work/word_shifts \
    src/p5_code_read.sv src/p5_fetch.sv src/p5_decode_length.sv src/p5_decode.sv src/p5_ea16.sv \
    src/p5_condition.sv src/p5_stack_sequence.sv src/p5_scalar.sv tb/tb_word_shifts.sv
work/word_shifts/Vtb_word_shifts
