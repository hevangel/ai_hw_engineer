#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
yosys -p 'read_verilog -formal -sv src/p5_code_read.sv formal/p5_code_read_props.sv
  prep -top p5_code_read_props -flatten
  chformal -lower
  sat -seq 10 -set-assumes -prove-asserts -verify'
