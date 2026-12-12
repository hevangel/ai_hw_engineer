#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
yosys -p 'read_verilog -sv src/p5_code_read.sv
  synth -noabc -top p5_code_read
  check -assert
  stat'
