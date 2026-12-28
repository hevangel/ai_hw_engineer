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
# Control of the x87 pipeline. The packages need the slang frontend; without
# it this part is skipped here and run_synth.sh fails. One task at a time:
# each needs about 5 GB and 5 minutes.
if yosys -p 'help read_slang' 2>&1 | grep -q 'read_slang \['; then
    mkdir -p work/formal
    for t in prove cover; do sby -f -d "work/formal/fpu_$t" formal/p5_fpu_pipe.sby "$t"; done
else echo "run_formal.sh: no read_slang, SKIPPED formal/p5_fpu_pipe.sby" >&2; fi
