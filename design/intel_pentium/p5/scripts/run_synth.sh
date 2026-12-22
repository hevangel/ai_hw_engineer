#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
yosys -p 'read_verilog -sv src/p5_code_read.sv
  synth -noabc -top p5_code_read
  check -assert
  stat'
# Keep the two data and tag arrays as memories.
yosys -p 'read_verilog -sv src/p5_code_read.sv src/p5_fetch.sv
  synth -top p5_fetch -run :fine
  check -assert
  stat'
yosys -p 'read_verilog -sv src/p5_code_read.sv src/p5_fetch.sv src/p5_decode_length.sv src/p5_decode.sv src/p5_ea16.sv src/p5_condition.sv src/p5_stack_sequence.sv src/p5_scalar.sv
  synth -top p5_scalar -run :fine
  check -assert
  stat'
# Processor: generic synthesis to the fine stage, as for p5_scalar. The
# x87 unit is a separate step (run_synth_fpu below).
. scripts/core_sources.sh
yosys -p "read_verilog -sv $P5_CPU_SRC
  synth -top p5_cpu -run :fine
  check -assert
  stat"
