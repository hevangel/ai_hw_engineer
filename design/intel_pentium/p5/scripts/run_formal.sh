#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
yosys -p 'read_verilog -formal -sv src/p5_code_read.sv formal/p5_code_read_props.sv
  prep -top p5_code_read_props -flatten
  chformal -lower
  sat -seq 10 -set-assumes -prove-asserts -verify'
yosys -p 'read_verilog -formal -sv src/p5_decode_length.sv src/p5_decode.sv formal/p5_decode_props.sv
  prep -top p5_decode_props -flatten
  chformal -lower
  sat -seq 10 -set-assumes -prove-asserts -verify'
yosys -p 'read_verilog -formal -sv src/p5_stack_sequence.sv formal/p5_int_props.sv
  prep -top p5_int_props -flatten
  chformal -lower
  sat -seq 10 -set-assumes -prove-asserts -verify'
yosys -p 'read_verilog -formal -sv src/p5_stack_sequence.sv formal/p5_far_call_props.sv
  prep -top p5_far_call_props -flatten
  chformal -lower
  sat -seq 10 -set-assumes -prove-asserts -verify'
